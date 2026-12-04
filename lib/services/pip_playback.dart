import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

class PipPlaybackSession {
  final Player player;
  final VideoController video;
  final String title;
  final String? subtitle;
  final bool seekable;
  final Future<void> Function()? onClose;

  /// Rebuilds the full player screen around [player] when PiP is expanded,
  /// so the viewer returns to the same screen instead of a generic one.
  final Widget Function()? restore;

  /// True when [restore] opens its own stream (live TV): the PiP player is
  /// closed first instead of being handed over.
  final bool restoreReopens;

  const PipPlaybackSession({
    required this.player,
    required this.video,
    required this.title,
    this.subtitle,
    required this.seekable,
    this.onClose,
    this.restore,
    this.restoreReopens = false,
  });
}

class PipPlaybackController extends ChangeNotifier {
  PipPlaybackController._();
  static final instance = PipPlaybackController._();

  PipPlaybackSession? _session;
  bool _expanding = false;
  final Map<Player, Future<void>> _disposing = Map.identity();

  PipPlaybackSession? get session => _session;
  bool get expanding => _expanding;
  bool get hasVisibleMiniPlayer => _session != null && !_expanding;

  Future<void> minimize(PipPlaybackSession session) async {
    final previous = _session;
    _session = session;
    _expanding = false;
    notifyListeners();
    if (previous != null && !identical(previous.player, session.player)) {
      await _disposeSession(previous);
    }
  }

  Future<PipPlaybackSession?> beginExpand() async {
    final current = _session;
    if (current == null) {
      return null;
    }
    _expanding = true;
    notifyListeners();
    return current;
  }

  void endExpand() {
    if (_session == null) {
      _expanding = false;
      notifyListeners();
      return;
    }
    if (!_expanding) {
      return;
    }
    _expanding = false;
    notifyListeners();
  }

  /// Hands the running player back to a full player screen without disposing
  /// it; the mini player disappears.
  void release(PipPlaybackSession session) {
    if (!identical(_session, session)) {
      return;
    }
    _session = null;
    _expanding = false;
    notifyListeners();
  }

  Future<void> close() async {
    final current = _session;
    if (current == null) {
      return;
    }
    _session = null;
    _expanding = false;
    notifyListeners();
    await _disposeSession(current);
  }

  Future<void> _disposeSession(PipPlaybackSession session) {
    final running = _disposing[session.player];
    if (running != null) {
      return running;
    }
    final task =
        Future<void>.sync(() async {
          if (session.onClose != null) {
            await session.onClose!.call();
          } else {
            await session.player.dispose();
          }
        }).whenComplete(() {
          _disposing.remove(session.player);
        });
    _disposing[session.player] = task;
    return task;
  }
}
