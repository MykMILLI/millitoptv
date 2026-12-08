import 'package:millitop_tv/widgets/net_image.dart';
import 'dart:async';
import 'package:millitop_tv/services/io_compat.dart';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';
import 'ai_controller.dart';
import 'ai_models.dart';
import 'mavae_agent_service.dart';
import '../../screens/music_screen.dart';
import '../../screens/live_tv_screen.dart';
import '../../screens/customer_account_panel.dart';
import '../../screens/account_updates_panel.dart';
import '../../screens/app_settings_screen.dart';
import '../../services/music_service.dart';
import 'mavae_catalog_service.dart';
import 'mavae_voice.dart';
import '../../screens/live_tv_media_screen.dart';
import '../../screens/app_store_screen.dart';
import '../../screens/global_search_screen.dart';
import '../../screens/message_inbox.dart';
import '../../screens/playlists_screen.dart';
import '../../screens/podcasts_screen.dart';
import '../../screens/youtube_screen.dart';
import '../../screens/mavae_stories_screen.dart';
import 'mavae_manual.dart';
import 'mavae_access.dart';
import '../../services/mavae_music_curator.dart';
import '../../widgets/mavae_mark.dart';
import '../../widgets/home_hub_button.dart';
import '../../services/device_connection.dart';

class MavaeHost extends StatefulWidget {
  const MavaeHost({super.key, required this.profileId, required this.child});
  final int profileId;
  final Widget child;
  @override
  State<MavaeHost> createState() => _MavaeHostState();
}

class _MavaeHostState extends State<MavaeHost> {
  late final MavaeAgentService _agent = MavaeAgentService(
    profileId: widget.profileId,
  );
  late final MavaeCatalogService _catalog = _agent.catalog;
  late final AiController _controller = AiController(
    service: _agent,
    profileId: widget.profileId.toString(),
  );
  bool _open = false;

  @override
  void initState() {
    super.initState();
    MavaeAccess.register(_show);
  }

  Future<void> _show() async {
    if (_open) return;
    _open = true;
    final previousFocus = FocusManager.instance.primaryFocus;
    var expanded = false;
    try {
      final selected = await showDialog<AiMediaMatch>(
        context: context,
        useRootNavigator: false,
        builder: (dialogContext) => StatefulBuilder(
          builder: (context, update) {
            final size = MediaQuery.sizeOf(context);
            final full = expanded || size.width < 700;
            return Dialog(
              insetPadding: EdgeInsets.all(full ? 8 : 24),
              child: SizedBox(
                width: full ? size.width : 860,
                height: full ? size.height : size.height * .9,
                child: Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
                      child: Row(
                        children: [
                          const Icon(Icons.auto_awesome),
                          const SizedBox(width: 10),
                          const Expanded(
                            child: Text(
                              'Mavae',
                              style: TextStyle(
                                fontFamily: 'Arial',
                                fontSize: 22,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          if (size.width >= 700)
                            IconButton(
                              tooltip: expanded
                                  ? 'Compact chat'
                                  : 'Expand Mavae',
                              onPressed: () =>
                                  update(() => expanded = !expanded),
                              icon: Icon(
                                expanded
                                    ? Icons.fullscreen_exit
                                    : Icons.fullscreen,
                              ),
                            ),
                          IconButton(
                            tooltip: 'Close Mavae',
                            onPressed: () => Navigator.of(dialogContext).pop(),
                            icon: const Icon(Icons.close),
                          ),
                        ],
                      ),
                    ),
                    const Divider(height: 1),
                    Expanded(
                      child: _MavaeConversation(
                        controller: _controller,
                        onConfirm: _agent.executeConfirmed,
                        onOpen: (item) => Navigator.of(dialogContext).pop(item),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      );
      if (selected != null && mounted) {
        await openMatch(selected);
      }
    } finally {
      _open = false;
      if (mounted && previousFocus != null) {
        previousFocus.requestFocus();
      }
    }
  }

  /// Opens a search or Mavae result in the screen that owns it.
  Future<void> openMatch(AiMediaMatch selected) async {
    if (!mounted) return;
    if (selected.mediaType == 'screen') {
      await _openScreen(selected.mediaId, prompt: selected.overview);
      return;
    }
    final connection = DeviceConnection.instance.connectionKey;
    if (selected.mediaType == 'account') {
      await Navigator.of(context).push<void>(
        MaterialPageRoute<void>(
          builder: (_) => CustomerAccountPanel(profileId: widget.profileId),
        ),
      );
      return;
    }
    if (selected.mediaType == 'updates') {
      await Navigator.of(context).push<void>(
        MaterialPageRoute<void>(
          builder: (_) => const Scaffold(body: AccountUpdatesPanel()),
        ),
      );
      return;
    }
    if (selected.mediaType == 'settings') {
      await Navigator.of(context).push<void>(
        MaterialPageRoute<void>(
          builder: (_) => AppSettingsScreen(profileId: widget.profileId),
        ),
      );
      return;
    }
    if (selected.mediaType == 'music-playlist') {
      final owner = int.tryParse(selected.sourceId.split(':').last);
      await _openCuratedPlaylist(selected.mediaId, owner ?? widget.profileId);
      return;
    }
    if (selected.mediaType == 'music' || selected.mediaType == 'channel') {
      MusicTrack? initialTrack;
      if (selected.mediaType == 'music') {
        try {
          final tracks = await MusicService().loadLibraryCache(
            widget.profileId,
          );
          for (final track in tracks) {
            if (track.id == selected.mediaId) {
              initialTrack = track;
              break;
            }
          }
        } catch (_) {
          initialTrack = null;
        }
      }
      if (!mounted) {
        return;
      }
      await Navigator.of(context).push<void>(
        MaterialPageRoute<void>(
          builder: (_) => selected.mediaType == 'music'
              ? MusicScreen(
                  profileId: widget.profileId,
                  initialTrack: initialTrack,
                )
              : LiveTvScreen(
                  profileId: widget.profileId,
                  initialSourceId: selected.sourceId,
                  initialChannelId: selected.mediaId,
                ),
        ),
      );
      return;
    }
    final listed = await _catalog.stillListed(selected);
    if (!mounted) return;
    if (!listed || DeviceConnection.instance.connectionKey != connection) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'This source or cached title changed. Search again.',
          ),
        ),
      );
      return;
    }
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => LiveTvMediaScreen(
          profileId: widget.profileId,
          initialSourceId: selected.sourceId,
          initialMediaType: selected.mediaType,
          initialMediaId: selected.mediaId,
          autoResume: true,
        ),
      ),
    );
  }

  /// Plays a playlist Mavae curated, in Music. [owner] is the profile it was
  /// made for (another family member when asked "for Rachel").
  Future<void> _openCuratedPlaylist(String id, int owner) async {
    var tracks = (await MavaeCuratedStore.instance.byId(owner, id))?.tracks;
    if (tracks == null || tracks.isEmpty) {
      for (final list in await MusicService().playlists(owner)) {
        if (list.id == id) tracks = list.tracks;
      }
    }
    if (!mounted) return;
    final found = tracks != null && tracks.isNotEmpty;
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => MusicScreen(
          profileId: widget.profileId,
          initialQueue: found ? tracks : null,
          initialSection: found ? null : 'playlists',
        ),
      ),
    );
  }

  /// Opens a screen named in Mavae's manual (see [MavaeScreens]). [prompt] is
  /// what was asked for, for screens that start from it (a story, a class).
  Future<void> _openScreen(String screen, {String? prompt}) async {
    if (screen == MavaeScreens.homeHub || screen.startsWith('${MavaeScreens.homeHub}:')) {
      if (!DeviceConnection.instance.homeHubEnabled) return;
      final page = screen.contains(':') ? screen.substring(screen.indexOf(':') + 1) : null;
      await openHomeHub(page: page);
      return;
    }
    final profileId = widget.profileId;
    final Widget? page = switch (screen) {
      MavaeScreens.liveTv => LiveTvScreen(profileId: profileId),
      MavaeScreens.movies => LiveTvMediaScreen(profileId: profileId),
      MavaeScreens.music => MusicScreen(profileId: profileId),
      MavaeScreens.podcasts => PodcastsScreen(profileId: profileId),
      MavaeScreens.youtube => YouTubeScreen(profileId: profileId),
      MavaeScreens.playlists => PlaylistsScreen(
        profileId: profileId,
        view: PlaylistHubView.playlists,
      ),
      MavaeScreens.appStore => AppStoreScreen(profileId: profileId),
      MavaeScreens.settings => AppSettingsScreen(profileId: profileId),
      MavaeScreens.account => CustomerAccountPanel(profileId: profileId),
      MavaeScreens.stories => MavaeStoriesScreen(profileId: profileId, prompt: prompt),
      MavaeScreens.learn => MavaeStoriesScreen(profileId: profileId, learn: true, prompt: prompt),
      MavaeScreens.messages => Scaffold(
        appBar: AppBar(title: const Text('Messages')),
        body: MessageInbox(profileId: profileId),
      ),
      MavaeScreens.search => GlobalSearchScreen(
        profileId: profileId,
        sources: GlobalSearchSources.fromAgent(_agent),
        onOpen: openMatch,
        onAskMavae: _show,
      ),
      _ => null,
    };
    if (page == null || !mounted) return;
    await Navigator.of(
      context,
    ).push<void>(MaterialPageRoute<void>(builder: (_) => page));
  }

  @override
  void dispose() {
    MavaeAccess.unregister(_show);
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MavaeScope(
    show: _show,
    openMatch: openMatch,
    agent: _agent,
    child: CallbackShortcuts(
    bindings: {
      const SingleActivator(LogicalKeyboardKey.f2): () {
        unawaited(_show());
      },
      const SingleActivator(LogicalKeyboardKey.browserSearch): () {
        unawaited(_show());
      },
    },
    child: Stack(
      fit: StackFit.expand,
      children: [
        widget.child,
        Positioned(
          right: 18,
          bottom: 150,
          child: SafeArea(
            child: Material(
              elevation: 6,
              color: Theme.of(context).colorScheme.primaryContainer,
              shape: const CircleBorder(),
              child: IconButton(
                key: const ValueKey('mavae-launcher'),
                tooltip: 'Open Mavae',
                iconSize: 28,
                padding: const EdgeInsets.all(16),
                onPressed: _show,
                icon: const MavaeMark(size: 28),
              ),
            ),
          ),
        ),
      ],
    ),
  ),
  );
}

class _MavaeConversation extends StatefulWidget {
  const _MavaeConversation({
    required this.controller,
    required this.onOpen,
    required this.onConfirm,
  });
  final Future<String> Function(AiActionProposal) onConfirm;
  final ValueChanged<AiMediaMatch> onOpen;
  final AiController controller;
  @override
  State<_MavaeConversation> createState() => _MavaeConversationState();
}

class _MavaeConversationState extends State<_MavaeConversation>
    with WidgetsBindingObserver {
  final Map<AiActionProposal, String> _actionResults = {};
  AiActionProposal? _applying;
  late final MavaeVoiceController _voice;
  int _processedMessageCount = 0;
  Future<void> _confirm(AiActionProposal proposal) async {
    if (_applying != null ||
        widget.controller.busy ||
        _actionResults.containsKey(proposal)) {
      return;
    }
    final approved = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Confirm Mavae action'),
        content: SingleChildScrollView(child: Text(proposal.summary)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Apply'),
          ),
        ],
      ),
    );
    if (approved != true || !mounted || _applying != null) {
      return;
    }
    setState(() => _applying = proposal);
    String result;
    try {
      result = await widget.onConfirm(proposal);
    } catch (_) {
      result =
          'Action was not confirmed successful. It may have expired, changed, or failed. Check the timer/mixer before retrying.';
    }
    if (!mounted) {
      return;
    }
    setState(() {
      _applying = null;
      _actionResults[proposal] = result;
    });
  }

  final _input = TextEditingController();
  final _scroll = ScrollController();
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final profile = int.tryParse(widget.controller.profileId) ?? 0;
    _voice = MavaeVoiceController(profileId: profile);
    _voice.addListener(_onVoiceChanged);
    unawaited(_voice.initialize());
    widget.controller.addListener(_onControllerChanged);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      unawaited(_voice.cancelListening());
      unawaited(_voice.stopSpeaking());
    }
  }

  void _onControllerChanged() {
    _scrollToLatest();
    unawaited(_autoSpeakNewMessages());
  }

  Future<void> _autoSpeakNewMessages() async {
    final messages = widget.controller.messages;
    if (_processedMessageCount > messages.length) {
      _processedMessageCount = messages.length;
    }
    for (var i = _processedMessageCount; i < messages.length; i++) {
      final message = messages[i];
      if (message.role != AiRole.assistant || !_voice.speakResponses) {
        continue;
      }
      final summary = _voice.summarizeForSpeech(
        text: message.text,
        resultCount: message.media.length,
        sensitive: _isSensitive(message),
      );
      await _voice.speakText(summary, userInitiated: false, messageIndex: i);
    }
    _processedMessageCount = messages.length;
  }

  bool _isSensitive(AiMessage message) {
    if (_voice.looksSensitive(message.text)) {
      return true;
    }
    return message.media.any(
      (item) => item.mediaType == 'account' || item.mediaType == 'updates',
    );
  }

  void _onVoiceChanged() {
    if (!mounted) {
      return;
    }
    final draft = _voice.draftText;
    if (draft != _input.text) {
      _input.value = TextEditingValue(
        text: draft,
        selection: TextSelection.collapsed(offset: draft.length),
      );
    }
    setState(() {});
  }

  void _scrollToLatest() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      _scroll.animateTo(
        _scroll.position.maxScrollExtent,
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOut,
      );
    });
  }

  void _send() {
    if (widget.controller.busy || _applying != null) return;
    final text = _input.text.trim();
    if (text.isEmpty) return;
    _input.clear();
    _voice.clearDraft();
    widget.controller.send(text);
  }

  Future<void> _sendVoiceDraft() async {
    if (widget.controller.busy || _applying != null) {
      return;
    }
    await _voice.submitDraft((text) async {
      _input.clear();
      await widget.controller.send(text);
    });
  }

  Future<void> _showVoiceSettings() async {
    if (!mounted) {
      return;
    }
    await _voice.refreshVoices();
    if (!mounted) {
      return;
    }
    var selectedVoiceId = _voice.preferredVoiceId ?? _voice.effectiveVoiceId;
    var speechRate = _voice.speechRate;
    var speechVolume = _voice.speechVolume;
    var speechPitch = _voice.speechPitch;
    var speakResponses = _voice.speakResponses;
    var speakSensitive = _voice.speakSensitiveResponses;
    var filter = 'recommended';
    if (_voice.filterVoices(filter).isEmpty) {
      filter = _voice.filterVoices('en').isNotEmpty ? 'en' : 'all';
    }
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) => AlertDialog(
          title: const Text('Mavae voice settings'),
          content: SizedBox(
            width: 640,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Speak responses'),
                    subtitle: const Text(
                      'Read assistant replies aloud automatically.',
                    ),
                    value: speakResponses,
                    onChanged: (value) => setDialogState(() {
                      speakResponses = value;
                    }),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Auto-speak sensitive responses'),
                    subtitle: const Text(
                      'Includes billing and support details. Off by default.',
                    ),
                    value: speakSensitive,
                    onChanged: (value) => setDialogState(() {
                      speakSensitive = value;
                    }),
                  ),
                  const SizedBox(height: 8),
                  if (_voice.voiceFallbackMessage != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Text(
                        _voice.voiceFallbackMessage!,
                        style: const TextStyle(fontSize: 12),
                      ),
                    ),
                  Row(
                    children: [
                      const Text('Language filter:'),
                      const SizedBox(width: 8),
                      DropdownButton<String>(
                        value: filter,
                        items: [
                          const DropdownMenuItem(
                            value: 'en',
                            child: Text('English voices'),
                          ),
                          const DropdownMenuItem(
                            value: 'recommended',
                            child: Text('Warm female (recommended)'),
                          ),
                          const DropdownMenuItem(
                            value: 'all',
                            child: Text('All voices'),
                          ),
                          for (final locale in _voice.localeFilters().where(
                            (value) => value != 'all' && value != 'en',
                          ))
                            DropdownMenuItem(
                              value: locale,
                              child: Text(locale),
                            ),
                        ],
                        onChanged: (value) {
                          if (value == null) {
                            return;
                          }
                          setDialogState(() {
                            filter = value;
                          });
                        },
                      ),
                      const Spacer(),
                      TextButton.icon(
                        onPressed: () async {
                          await _voice.refreshVoices();
                          setDialogState(() {
                            if (_voice.filterVoices(filter).isEmpty) {
                              filter = 'all';
                            }
                          });
                        },
                        icon: const Icon(Icons.refresh),
                        label: const Text('Refresh'),
                      ),
                    ],
                  ),
                  if (_voice.voicesLoading)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 8),
                      child: LinearProgressIndicator(),
                    ),
                  if (_voice.voiceError != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Text(_voice.voiceError!),
                    ),
                  if (!_voice.voicesLoading && _voice.voices.isEmpty)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 12),
                      child: Text(
                        'No TTS voices were enumerated on this device.',
                      ),
                    ),
                  if (_voice.voices.isNotEmpty)
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxHeight: 240),
                      child: ListView(
                        shrinkWrap: true,
                        children: [
                          for (final voice in _voice.filterVoices(filter))
                            Card(
                              child: ListTile(
                                onTap: () => setDialogState(() {
                                  selectedVoiceId = voice.id;
                                }),
                                title: Text(voice.displayTitle),
                                subtitle: Text(
                                  '${voice.locale}${_voiceAttributesText(voice)}',
                                ),
                                leading: Icon(
                                  selectedVoiceId == voice.id
                                      ? Icons.check_circle
                                      : Icons.radio_button_unchecked,
                                ),
                                trailing: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    if (_voice.recommendedWarmVoices().any(
                                      (item) => item.id == voice.id,
                                    ))
                                      const Chip(label: Text('Warm pick')),
                                    if ((_voice.effectiveVoiceId ?? '') ==
                                        voice.id)
                                      const Chip(label: Text('Current')),
                                    TextButton(
                                      onPressed: () async {
                                        await _voice.previewVoice(
                                          voice: voice,
                                          rate: speechRate,
                                          volume: speechVolume,
                                          pitch: speechPitch,
                                        );
                                        if (mounted) {
                                          setDialogState(() {});
                                        }
                                      },
                                      child: const Text('Preview'),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  if (_voice.recommendedWarmVoices().isEmpty)
                    const Padding(
                      padding: EdgeInsets.only(top: 8),
                      child: Text(
                        'No warmer female English voices were reported by this device. Install additional system voices, then refresh.',
                        style: TextStyle(fontSize: 12),
                      ),
                    ),
                  if (_voice.speaking)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton.icon(
                        onPressed: _voice.stopSpeaking,
                        icon: const Icon(Icons.stop),
                        label: const Text('Stop preview'),
                      ),
                    ),
                  const SizedBox(height: 12),
                  Text('Speed: ${(speechRate * 100).round()}%'),
                  Slider(
                    value: speechRate,
                    min: 0.2,
                    max: 1.0,
                    divisions: 16,
                    label: speechRate.toStringAsFixed(2),
                    onChanged: (value) => setDialogState(() {
                      speechRate = value;
                    }),
                  ),
                  Text('Volume: ${(speechVolume * 100).round()}%'),
                  Slider(
                    value: speechVolume,
                    min: 0,
                    max: 1.0,
                    divisions: 20,
                    label: speechVolume.toStringAsFixed(2),
                    onChanged: (value) => setDialogState(() {
                      speechVolume = value;
                    }),
                  ),
                  if (_voice.supportsPitch) ...[
                    Text('Pitch: ${speechPitch.toStringAsFixed(2)}'),
                    Slider(
                      value: speechPitch,
                      min: 0.5,
                      max: 2.0,
                      divisions: 15,
                      label: speechPitch.toStringAsFixed(2),
                      onChanged: (value) => setDialogState(() {
                        speechPitch = value;
                      }),
                    ),
                  ],
                  const SizedBox(height: 8),
                  const Text(
                    'Available voices depend on this device speech engine and installed voice support. The app only lists voices it can enumerate here.',
                    style: TextStyle(fontSize: 12),
                  ),
                  if (Platform.isWindows)
                    TextButton.icon(
                      onPressed: _openSystemSpeechSettings,
                      icon: const Icon(Icons.settings),
                      label: const Text('Open Windows speech settings'),
                    )
                  else
                    const Padding(
                      padding: EdgeInsets.only(top: 6),
                      child: Text(
                        'On Android, install voices in system Text-to-speech settings and then refresh this list.',
                        style: TextStyle(fontSize: 12),
                      ),
                    ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () {
                final warm = _voice.recommendedWarmVoices();
                final english = _voice.voices
                    .where((voice) => voice.languageCode == 'en')
                    .toList();
                setDialogState(() {
                  selectedVoiceId = warm.isNotEmpty
                      ? warm.first.id
                      : english.isNotEmpty
                      ? english.first.id
                      : null;
                  speechRate = 0.48;
                  speechVolume = 1.0;
                  speechPitch = 1.0;
                  speakResponses = false;
                  speakSensitive = false;
                });
              },
              child: const Text('Restore defaults'),
            ),
            TextButton(
              onPressed: () {
                _voice.stopSpeaking();
                Navigator.of(dialogContext).pop();
              },
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () async {
                await _voice.saveVoicePreferences(
                  selectedVoiceId: selectedVoiceId,
                  rate: speechRate,
                  volume: speechVolume,
                  pitch: speechPitch,
                  speakResponsesEnabled: speakResponses,
                  speakSensitiveEnabled: speakSensitive,
                );
                if (!mounted) {
                  return;
                }
                Navigator.of(context).pop();
              },
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
  }

  String _voiceAttributesText(MavaeTtsVoice voice) {
    if (voice.attributes.isEmpty) {
      return '';
    }
    final rendered = voice.attributes.entries
        .map((entry) => '${entry.key}: ${entry.value}')
        .join(' | ');
    return ' • $rendered';
  }

  Future<void> _openSystemSpeechSettings() async {
    if (!Platform.isWindows) {
      return;
    }
    final uri = Uri.parse('ms-settings:speech');
    if (!await launchUrl(uri)) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Could not open Windows speech settings.'),
          ),
        );
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.controller.removeListener(_onControllerChanged);
    _voice.removeListener(_onVoiceChanged);
    _voice.dispose();
    _scroll.dispose();
    _input.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: widget.controller,
    builder: (context, _) {
      final controller = widget.controller;
      final messages = controller.messages;
      return Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          children: [
            const Text(
              'Mavae: app searches and confirmed sleep controls. Cached media/music; no future schedules or search history yet.',
              style: TextStyle(fontFamily: 'Arial', fontSize: 13, height: 1.4),
            ),
            Row(
              children: [
                Expanded(
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      onPressed: controller.busy || _applying != null
                          ? null
                          : () {
                              controller.clear();
                              _voice.clearDraft();
                              _processedMessageCount = 0;
                            },
                      icon: const Icon(Icons.delete_outline, size: 18),
                      label: const Text('Clear chat'),
                    ),
                  ),
                ),
                Tooltip(
                  message: _voice.speakResponses
                      ? 'Disable Speak responses'
                      : 'Enable Speak responses',
                  child: IconButton(
                    onPressed: () =>
                        _voice.setSpeakResponses(!_voice.speakResponses),
                    icon: Icon(
                      _voice.speakResponses
                          ? Icons.volume_up
                          : Icons.volume_off,
                    ),
                  ),
                ),
                if (_voice.speaking)
                  TextButton.icon(
                    onPressed: _voice.stopSpeaking,
                    icon: const Icon(Icons.stop_circle_outlined, size: 18),
                    label: const Text('Stop speaking'),
                  ),
                IconButton(
                  tooltip: 'Voice settings',
                  onPressed: _showVoiceSettings,
                  icon: const Icon(Icons.settings_voice_outlined),
                ),
              ],
            ),
            Expanded(
              child: messages.isEmpty
                  ? const Center(
                      child: Text(
                        'Hi, I am Mavae. What would you like to discuss?',
                      ),
                    )
                  : ListView.builder(
                      controller: _scroll,
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      itemCount: messages.length,
                      itemBuilder: (context, index) {
                        final message = messages[index];
                        final user = message.role == AiRole.user;
                        return Align(
                          alignment: user
                              ? Alignment.centerRight
                              : Alignment.centerLeft,
                          child: Card(
                            color: user
                                ? Theme.of(context).colorScheme.primaryContainer
                                : null,
                            child: Padding(
                              padding: const EdgeInsets.all(14),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    user ? 'You' : 'Mavae',
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  const SizedBox(height: 6),
                                  SelectableText(
                                    message.text,
                                    style: const TextStyle(
                                      fontFamily: 'Arial',
                                      fontSize: 16,
                                      height: 1.5,
                                    ),
                                  ),
                                  if (!user)
                                    Padding(
                                      padding: const EdgeInsets.only(top: 8),
                                      child: TextButton.icon(
                                        onPressed: () {
                                          if (_voice.speaking &&
                                              _voice.lastSpokenMessageIndex ==
                                                  index) {
                                            _voice.stopSpeaking();
                                            return;
                                          }
                                          final summary = _voice
                                              .summarizeForSpeech(
                                                text: message.text,
                                                resultCount:
                                                    message.media.length,
                                                sensitive: _isSensitive(
                                                  message,
                                                ),
                                              );
                                          unawaited(
                                            _voice.speakText(
                                              summary,
                                              userInitiated: true,
                                              messageIndex: index,
                                            ),
                                          );
                                        },
                                        icon: Icon(
                                          _voice.speaking &&
                                                  _voice.lastSpokenMessageIndex ==
                                                      index
                                              ? Icons.stop_circle_outlined
                                              : Icons.volume_up_outlined,
                                          size: 18,
                                        ),
                                        label: Text(
                                          _voice.speaking &&
                                                  _voice.lastSpokenMessageIndex ==
                                                      index
                                              ? 'Stop read aloud'
                                              : 'Read aloud',
                                        ),
                                      ),
                                    ),
                                  if (message.proposal != null)
                                    Padding(
                                      padding: const EdgeInsets.only(top: 12),
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(message.proposal!.summary),
                                          const SizedBox(height: 8),
                                          FilledButton.icon(
                                            onPressed:
                                                controller.busy ||
                                                    _applying != null ||
                                                    _actionResults.containsKey(
                                                      message.proposal,
                                                    )
                                                ? null
                                                : () => _confirm(
                                                    message.proposal!,
                                                  ),
                                            icon: const Icon(Icons.task_alt),
                                            label: Text(
                                              _applying == message.proposal
                                                  ? 'Applying...'
                                                  : 'Review action',
                                            ),
                                          ),
                                          if (_actionResults.containsKey(
                                            message.proposal,
                                          ))
                                            Text(
                                              _actionResults[message.proposal]!,
                                            ),
                                        ],
                                      ),
                                    ),
                                  for (final item in message.media)
                                    Padding(
                                      padding: const EdgeInsets.only(top: 12),
                                      child: Container(
                                        padding: const EdgeInsets.all(12),
                                        decoration: BoxDecoration(
                                          border: Border.all(
                                            color: Theme.of(
                                              context,
                                            ).dividerColor,
                                          ),
                                          borderRadius: BorderRadius.circular(
                                            12,
                                          ),
                                        ),
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            if (item.posterUrl != null &&
                                                item.posterUrl!.isNotEmpty)
                                              Padding(
                                                padding: const EdgeInsets.only(
                                                  bottom: 10,
                                                ),
                                                child: ClipRRect(
                                                  borderRadius:
                                                      BorderRadius.circular(8),
                                                  child: NetImage(
                                                    item.posterUrl!,
                                                    width: 110,
                                                    height: 150,
                                                    fit: BoxFit.cover,
                                                    errorBuilder:
                                                        (_, error, stack) =>
                                                            const SizedBox.shrink(),
                                                  ),
                                                ),
                                              ),
                                            Text(
                                              item.title,
                                              style: const TextStyle(
                                                fontFamily: 'Arial',
                                                fontSize: 17,
                                                fontWeight: FontWeight.w600,
                                              ),
                                            ),
                                            Text(
                                              '${item.year ?? "Year unknown"} | ${item.mediaType} | ${item.sourceName}',
                                            ),
                                            if (item.genres.isNotEmpty)
                                              Text(item.genres.join(' / ')),
                                            if (item.overview != null &&
                                                item.overview!
                                                    .trim()
                                                    .isNotEmpty)
                                              Padding(
                                                padding: const EdgeInsets.only(
                                                  top: 6,
                                                ),
                                                child: Text(
                                                  item.overview!,
                                                  maxLines: 4,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                ),
                                              ),
                                            if (item.mediaType == 'movie' ||
                                                item.mediaType == 'series')
                                              Text(
                                                'Catalog cached: ${item.cachedAt.toLocal().toString().split(".").first}',
                                              ),
                                            const SizedBox(height: 8),
                                            FilledButton.icon(
                                              onPressed: controller.busy
                                                  ? null
                                                  : () => widget.onOpen(item),
                                              icon: Icon(
                                                item.mediaType == 'series'
                                                    ? Icons.video_library
                                                    : Icons.play_arrow,
                                              ),
                                              label: Text(
                                                item.mediaType == 'music'
                                                    ? 'Open Music'
                                                    : item.mediaType ==
                                                          'channel'
                                                    ? 'Open Live TV source'
                                                    : item.mediaType ==
                                                          'account'
                                                    ? 'Open Account'
                                                    : item.mediaType ==
                                                          'updates'
                                                    ? 'Open Updates'
                                                    : item.mediaType ==
                                                          'settings'
                                                    ? 'Open Settings'
                                                    : item.mediaType == 'series'
                                                    ? 'Open series'
                                                    : 'Play movie',
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ),
                        );
                      },
                    ),
            ),
            if (controller.busy) const LinearProgressIndicator(),
            if (controller.error != null)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Text(controller.error!),
              ),
            const SizedBox(height: 8),
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(
                  child: TextField(
                    controller: _input,
                    style: const TextStyle(
                      fontFamily: 'Arial',
                      fontSize: 16,
                      height: 1.4,
                    ),
                    enabled: !controller.busy && _applying == null,
                    minLines: 1,
                    maxLines: 10,
                    maxLength: 12000,
                    textInputAction: TextInputAction.send,
                    onSubmitted: (_) => _send(),
                    decoration: InputDecoration(
                      labelText: _voice.listening
                          ? 'Listening... review and edit before sending'
                          : 'Ask Mavae',
                      labelStyle: const TextStyle(
                        fontFamily: 'Arial',
                        fontSize: 16,
                      ),
                      border: const OutlineInputBorder(),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                IconButton.filledTonal(
                  tooltip: _voice.listening ? 'Stop listening' : 'Tap to talk',
                  onPressed: controller.busy || _applying != null
                      ? null
                      : () {
                          if (_voice.listening) {
                            unawaited(
                              _voice.stopListening(keepTranscript: true),
                            );
                          } else {
                            unawaited(_voice.startListening(_input.text));
                          }
                        },
                  icon: Icon(
                    _voice.listening ? Icons.mic : Icons.mic_none_outlined,
                  ),
                ),
                const SizedBox(width: 8),
                IconButton.filled(
                  tooltip: 'Send message',
                  onPressed: controller.busy || _applying != null
                      ? null
                      : (_voice.hasVoiceDraft ? _sendVoiceDraft : _send),
                  icon: const Icon(Icons.arrow_upward),
                ),
              ],
            ),
            if (_voice.listening || _voice.statusMessage != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Row(
                  children: [
                    if (_voice.listening) ...[
                      const Icon(Icons.fiber_manual_record, size: 14),
                      const SizedBox(width: 6),
                    ],
                    Expanded(
                      child: Text(
                        _voice.statusMessage ??
                            (_voice.listening
                                ? 'Listening...'
                                : 'Voice ready.'),
                      ),
                    ),
                    if (_voice.listening)
                      TextButton(
                        onPressed: () =>
                            _voice.stopListening(keepTranscript: true),
                        child: const Text('Stop'),
                      ),
                    if (_voice.listening || _voice.hasVoiceDraft)
                      TextButton(
                        onPressed: _voice.cancelListening,
                        child: const Text('Cancel'),
                      ),
                  ],
                ),
              ),
          ],
        ),
      );
    },
  );
}

/// Lets screens below [MavaeHost] open Mavae or open a result the way Mavae does.
class MavaeScope extends InheritedWidget {
  const MavaeScope({
    super.key,
    required this.show,
    required this.openMatch,
    required this.agent,
    required super.child,
  });

  final Future<void> Function() show;
  final Future<void> Function(AiMediaMatch match) openMatch;
  final MavaeAgentService agent;

  static MavaeScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<MavaeScope>();

  @override
  bool updateShouldNotify(MavaeScope oldWidget) =>
      show != oldWidget.show ||
      openMatch != oldWidget.openMatch ||
      agent != oldWidget.agent;
}
