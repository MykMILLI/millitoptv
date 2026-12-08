// Mavae in the person's own Drive, from the TV.
//
// The Drive credential lives on the MILLITOP server, never on the TV. This file
// only asks the server (as the open profile) to find, read, play or save, and
// shows what came back. She never deletes or replaces anything in Drive.
//
// Playlists saved from the TV hold only an opaque reference to each item
// (millitop:<type>/<source>/<id>), never a stream address, because provider
// stream addresses can contain passwords.

import 'package:millitop_tv/widgets/net_image.dart';
import 'package:flutter/material.dart';

import '../../screens/live_tv_media_screen.dart' show DriveStreamPlayerScreen;
import '../../screens/overnight_window_guard.dart' show overnightNavigatorKey;
import '../../services/device_connection.dart';
import '../../services/global_playlists.dart';
import 'ai_models.dart';

typedef MavaeDriveSender =
    Future<Map<String, dynamic>> Function(
      Map<String, dynamic> body,
      String connectionKey,
    );
typedef MavaeDrivePlayer =
    Future<void> Function(int profileId, String title, String url, String kind);
typedef MavaeDrivePlaylists = Future<List<HubPlaylist>> Function(int profileId);

class MavaeDrive {
  MavaeDrive({
    required this.profileId,
    MavaeDriveSender? send,
    MavaeDrivePlayer? player,
    MavaeDrivePlaylists? playlists,
  }) : _send = send ?? _deviceSend,
       _player = player ?? _openPlayer,
       _playlists = playlists ?? _loadPlaylists;

  final int profileId;
  final MavaeDriveSender _send;
  final MavaeDrivePlayer _player;
  final MavaeDrivePlaylists _playlists;
  final Set<AiActionProposal> _consumed = {};

  /// Tools the planner may choose that act straight away (finding, reading,
  /// playing). Saving anything to Drive is a preview the person confirms.
  static const runTools = {
    'drive_link',
    'drive_search',
    'drive_about',
    'drive_play',
  };
  static const previewTools = {'preview_drive_note', 'preview_drive_playlist'};
  static const _kinds = [
    'any',
    'video',
    'audio',
    'image',
    'text',
    'document',
    'folder',
  ];

  static bool isRun(String tool) => runTools.contains(tool);
  static bool isPreview(String tool) => previewTools.contains(tool);

  /// True when the person is clearly talking about their Drive, so local
  /// "play a channel" or "search the catalog" shortcuts must not take it.
  static bool mentionsDrive(String lowered) => RegExp(
    r'\bmy drive\b|\b(from|in|on|to|into) (the )?drive\b|\bdrive (file|folder|note|playlist)s?\b|\blink (my )?drive\b',
  ).hasMatch(lowered);

  static bool _text(Object? value, int max) =>
      value is String && value.trim().isNotEmpty && value.length <= max;

  /// Same shapes the server planner allows, checked again here.
  static bool validate(String tool, Map<String, dynamic> args) {
    bool exact(Set<String> keys) =>
        args.length == keys.length && args.keys.every(keys.contains);
    switch (tool) {
      case 'drive_link':
        return args.isEmpty;
      case 'drive_search':
        return exact({'query', 'kind'}) &&
            _text(args['query'], 200) &&
            _kinds.contains(args['kind']);
      case 'drive_about':
        return exact({'query', 'question'}) &&
            _text(args['query'], 200) &&
            _text(args['question'], 400);
      case 'drive_play':
        return exact({'query'}) && _text(args['query'], 200);
      case 'preview_drive_note':
        return exact({'title', 'body'}) &&
            _text(args['title'], 120) &&
            _text(args['body'], 4000);
      case 'preview_drive_playlist':
        return exact({'playlistName'}) && _text(args['playlistName'], 120);
    }
    return false;
  }

  static String _serverTool(String tool) =>
      'drive.${tool.replaceFirst('preview_', '').replaceFirst('drive_', '')}';

  Future<Map<String, dynamic>> _call(
    String serverTool,
    Map<String, dynamic> args,
    String key,
  ) => _send({
    'profileId': profileId,
    'tool': serverTool,
    'arguments': args,
  }, key);

  static const _unreachable =
      "I couldn't reach your Drive just now. Try again in a moment.";

  /// Finding, reading, playing and linking.
  Future<AiReply> run(
    String tool,
    Map<String, dynamic> args,
    String key,
  ) async {
    if (!isRun(tool) || !validate(tool, args)) {
      return const AiReply(text: "I can't do that in Drive.");
    }
    try {
      final data = await _call(_serverTool(tool), args, key);
      var text = data['text'] is String ? (data['text'] as String) : '';
      final actions = data['actions'] is List
          ? (data['actions'] as List)
          : const [];
      for (final action in actions) {
        if (action is! Map) continue;
        final url = action['url'];
        if (url is! String) continue;
        final uri = Uri.tryParse(url);
        // Only an https link from Drive itself is ever opened or shown.
        if (uri == null || uri.scheme != 'https' || uri.host.isEmpty) continue;
        if (action['type'] == 'play_drive') {
          final title = action['title'] is String
              ? (action['title'] as String)
              : 'Drive';
          final kind = action['kind'] is String
              ? (action['kind'] as String)
              : 'video';
          await _player(profileId, title, url, kind);
        } else if (action['type'] == 'open_link') {
          text = '$text\n$url';
        }
      }
      return AiReply(text: text.isEmpty ? _unreachable : text);
    } catch (_) {
      return const AiReply(text: _unreachable);
    }
  }

  /// Saving a note or a playlist: shown first, saved only when confirmed.
  Future<AiReply> preview(
    String tool,
    Map<String, dynamic> args,
    String key,
    String stateKey,
  ) async {
    if (!isPreview(tool) || !validate(tool, args)) {
      return const AiReply(text: "I can't do that in Drive.");
    }
    String summary;
    if (tool == 'preview_drive_note') {
      summary =
          'Save a note called "${(args['title'] as String).trim()}" in your Drive under Notes. It never replaces an existing file.';
    } else {
      final found = await _findPlaylist(args['playlistName'] as String);
      if (found == null) {
        return AiReply(
          text: 'I couldn\'t find a playlist called "${args['playlistName']}".',
        );
      }
      if (found.items.isEmpty) {
        return AiReply(text: '"${found.name}" has nothing in it yet.');
      }
      summary =
          'Save the playlist "${found.name}" (${found.items.length} items) in your Drive under Playlists. It never replaces an existing file.';
    }
    return AiReply(
      text: 'Review the requested action below. Nothing has changed yet.',
      proposal: AiActionProposal(
        tool: tool,
        arguments: args,
        summary: summary,
        connectionKey: key,
        stateKey: stateKey,
      ),
    );
  }

  Future<HubPlaylist?> _findPlaylist(String name) async {
    final wanted = name.trim().toLowerCase();
    final all = await _playlists(profileId);
    for (final p in all) {
      if (!p.deleted && p.name.trim().toLowerCase() == wanted) return p;
    }
    return null;
  }

  static String _enc(String value) => Uri.encodeComponent(value);

  /// The reference stored in Drive for a TV item: no address, no credentials.
  static String itemRef(HubItem item) =>
      'millitop:${item.type.name}/${_enc(item.sourceId)}/${_enc(item.id)}';

  Future<String> executeConfirmed(AiActionProposal proposal) async {
    if (_consumed.contains(proposal) ||
        DateTime.now().difference(proposal.createdAt) >
            const Duration(minutes: 5) ||
        DeviceConnection.instance.connectionKey != proposal.connectionKey) {
      throw StateError('That offer expired or was already used. Ask again.');
    }
    if (!isPreview(proposal.tool) ||
        !validate(proposal.tool, proposal.arguments)) {
      throw StateError('Unsupported action.');
    }
    _consumed.add(proposal);
    final args = proposal.arguments;
    Map<String, dynamic> body;
    if (proposal.tool == 'preview_drive_note') {
      body = {'title': (args['title'] as String).trim(), 'body': args['body']};
    } else {
      final found = await _findPlaylist(args['playlistName'] as String);
      if (found == null || found.items.isEmpty) {
        throw StateError('That playlist changed. Ask again.');
      }
      body = {
        'name': found.name,
        'items': [
          for (final item in found.items.take(500))
            {'title': item.title, 'ref': itemRef(item)},
        ],
      };
    }
    final data = await _call(
      _serverTool(proposal.tool),
      body,
      proposal.connectionKey,
    );
    final text = data['text'];
    return text is String && text.isNotEmpty
        ? text
        : 'Saved to your Drive.';
  }

  static Future<Map<String, dynamic>> _deviceSend(
    Map<String, dynamic> body,
    String key,
  ) => DeviceConnection.instance.postDevice(
    '/api/device/mavae/drive',
    body,
    expectedConnection: key,
  );

  static Future<List<HubPlaylist>> _loadPlaylists(int profileId) async =>
      (await GlobalPlaylistStore().load(profileId)).playlists.values.toList();

  /// Opens the file full screen. Pictures show as pictures; everything else
  /// goes to the normal media player.
  static Future<void> _openPlayer(
    int profileId,
    String title,
    String url,
    String kind,
  ) async {
    final navigator = overnightNavigatorKey.currentState;
    if (navigator == null) return;
    if (kind == 'image') {
      await navigator.push<void>(
        MaterialPageRoute(
          builder: (_) => Scaffold(
            backgroundColor: Colors.black,
            appBar: AppBar(title: Text(title)),
            body: Center(
              child: InteractiveViewer(child: NetImage(url)),
            ),
          ),
        ),
      );
      return;
    }
    await navigator.push<void>(
      MaterialPageRoute(
        builder: (_) => DriveStreamPlayerScreen(
          profileId: profileId,
          title: title,
          streamUrl: url,
        ),
      ),
    );
  }
}
