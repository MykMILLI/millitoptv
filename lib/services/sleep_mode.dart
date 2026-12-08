import 'dart:async';
import 'dart:io' hide Platform, HttpClient, HttpClientRequest, HttpClientResponse;
import 'package:millitop_tv/services/io_compat.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:local_notifier/local_notifier.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import 'package:window_manager/window_manager.dart';
import 'device_connection.dart';
import 'music_mini_player.dart';
import 'pc_agent.dart';
import 'pip_playback.dart';
import 'playlist_playback.dart';
import 'podcast_playback.dart';
import 'viewing_sessions.dart';

/// Windows desktop runs the keep-awake guard and can power the displays off.
/// Other platforms stop playback, release the wake lock and dim to a black
/// screen so the device's own screen timeout turns the display off.
bool get _windowsDesktop =>
    !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;

class SleepMode extends ChangeNotifier {
  static final instance = SleepMode();
  final Future<void> Function()? prepareOverride,
      closeOverride,
      displayOverride;
  final DateTime Function()? clock;
  SleepMode({
    this.prepareOverride,
    this.closeOverride,
    this.displayOverride,
    this.clock,
  });
  DateTime _now() => clock?.call() ?? DateTime.now();
  DateTime? deadline;
  Timer? _timer;
  Process? _guard;
  Future<void>? _startingGuard;
  File? _guardFile;
  bool overnight = false, applying = false, _opening = false;
  bool darkScreenModeAvailable = false;
  bool darkScreenModeEnabled = false;
  bool _warned = false;
  int _generation = 0;
  String message = '';
  String lastTimerAction = 'No timer action yet.';
  int _countdownPromptId = 0;
  int get countdownPromptId => _countdownPromptId;
  Duration get remaining {
    final d = deadline;
    if (d == null) {
      return Duration.zero;
    }
    final value = d.difference(_now());
    return value.isNegative ? Duration.zero : value;
  }

  Future<String> _helper() async {
    final base = Platform.environment['LOCALAPPDATA'];
    if (base == null) {
      throw StateError('Windows app-data folder unavailable.');
    }
    final dir = Directory('$base\\MILLITOPTV\\helpers');
    await dir.create(recursive: true);
    final file = File('${dir.path}\\overnight_tools.ps1');
    await file.writeAsString(
      await rootBundle.loadString('assets/native/overnight_tools.ps1'),
      flush: true,
    );
    return file.path;
  }

  List<String> _args(String helper, String action) => [
    '-NoProfile',
    '-NonInteractive',
    '-WindowStyle',
    'Hidden',
    '-ExecutionPolicy',
    'Bypass',
    '-File',
    helper,
    '-Action',
    action,
  ];
  Future<void> _run(String action, {int profile = 1, String? url}) async {
    final result = await Process.run('powershell.exe', [
      ..._args(await _helper(), action),
      '-ProfileId',
      '$profile',
      if (url != null) ...['-Url', url],
    ]).timeout(const Duration(seconds: 45));
    if (result.exitCode != 0) {
      throw StateError(result.stderr.toString().trim());
    }
  }

  Future<void> _keepAwake() async {
    final previous = _startingGuard;
    if (previous != null) {
      await previous;
      return;
    }
    final task = _prepareGuard();
    _startingGuard = task;
    try {
      await task;
    } finally {
      if (identical(_startingGuard, task)) {
        _startingGuard = null;
      }
    }
  }

  Future<void> _prepareGuard() async {
    if (prepareOverride != null) {
      await prepareOverride!();
      overnight = true;
      notifyListeners();
      return;
    }
    if (_guard != null) {
      return;
    }
    final helper = await _helper();
    final dir = await Directory.systemTemp.createTemp('MillitopOvernight-');
    final flag = File('${dir.path}\\active');
    await flag.writeAsString('active', flush: true);
    final guard = await Process.start('powershell.exe', [
      ..._args(helper, 'Guard'),
      '-ParentPid',
      '$pid',
      '-GuardPath',
      flag.path,
    ]);
    _guard = guard;
    _guardFile = flag;
    final ready = Completer<void>();
    var readinessText = '';
    final sub = guard.stdout.listen((bytes) {
      readinessText += String.fromCharCodes(bytes);
      // The helper writes one ASCII readiness line before entering its loop.
      if (readinessText.contains('GUARD_READY') && !ready.isCompleted) {
        ready.complete();
      }
    });
    unawaited(guard.stderr.drain<void>());
    unawaited(guard.stdin.close());
    unawaited(
      guard.exitCode.then((_) async {
        if (!ready.isCompleted) {
          ready.completeError(
            StateError('Overnight keep-awake could not start.'),
          );
        }
        if (identical(_guard, guard)) {
          _guard = null;
          overnight = false;
          DeviceConnection.instance.setMediaActive('overnight', false);
          message =
              'Overnight keep-awake ended. Check Windows power settings before leaving audio overnight.';
          notifyListeners();
        }
        await sub.cancel();
        try {
          await dir.delete(recursive: true);
        } catch (_) {}
      }),
    );
    try {
      await ready.future.timeout(const Duration(seconds: 20));
    } catch (_) {
      if (await flag.exists()) {
        await flag.delete();
      }
      rethrow;
    }
    overnight = true;
    DeviceConnection.instance.setMediaActive('overnight', true);
    notifyListeners();
  }

  Future<void> openSounds(int profile, String url) async {
    if (_opening) {
      return;
    }
    _opening = true;
    try {
      await _keepAwake();
      await windowManager.setAlwaysOnTop(false);
      await _run('SleepSounds', profile: profile, url: url);
      message =
          'Sleep Sounds browser fallback opened. Embedded in-app mode is recommended when available.';
    } finally {
      _opening = false;
      notifyListeners();
    }
  }

  Future<void> stopSounds(int profile) async {
    if (profile < 1) {
      throw const FormatException('Invalid profile.');
    }
    await _run('StopSleepSounds', profile: profile);
    message = 'Sleep Sounds window closed.';
    notifyListeners();
  }

  Future<void> openSupport(int profile) async {
    if (applying) {
      throw StateError(
        'Wait for the viewing timer to finish before opening support.',
      );
    }
    cancelTimer();
    await windowManager.setAlwaysOnTop(false);
    await _run('Support', profile: profile);
    await windowManager.minimize();
  }

  Future<void> startTimer(int minutes) async {
    if (applying) {
      throw StateError('The previous timer is still finishing.');
    }
    if (minutes < 1 || minutes > 720) {
      throw ArgumentError('Choose 1 to 720 minutes.');
    }
    if (prepareOverride != null || _windowsDesktop) {
      await _keepAwake();
    }
    if (kIsWeb) {
      // With the PC agent installed the browser's PC stays awake until the
      // screen-off, and afterwards so Sleep Sounds can keep playing.
      unawaited(
        PcAgent.instance.check().then((found) async {
          if (found) {
            try {
              await PcAgent.instance.keepAwake(true);
            } catch (_) {}
          }
        }),
      );
    }
    _generation++;
    deadline = _now().add(Duration(minutes: minutes));
    darkScreenModeAvailable = false;
    darkScreenModeEnabled = false;
    lastTimerAction =
        'Timer started for $minutes minute${minutes == 1 ? '' : 's'}';
    _warned = false;
    message = 'Viewing timer started. Sleep Sounds is excluded.';
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      notifyListeners();
      if (!_warned && remaining <= const Duration(seconds: 30)) {
        _warned = true;
        _countdownPromptId++;
        message =
            'Viewing ends in 30 seconds. Add time or cancel to keep watching.';
        notifyListeners();
        unawaited(_warning());
      }
      if (remaining == Duration.zero) {
        unawaited(_expire(_generation));
      }
    });
    notifyListeners();
  }

  Future<void> _warning() async {
    if (prepareOverride != null) {
      return;
    }
    try {
      await LocalNotification(
        title: 'Millitop viewing timer',
        body: 'Viewing ends in 30 seconds. Sleep Sounds will keep running.',
      ).show();
    } catch (_) {}
  }

  void cancelTimer() {
    if (applying) {
      return;
    }
    _generation++;
    deadline = null;
    _timer?.cancel();
    lastTimerAction = 'Timer cancelled';
    message = 'Viewing timer cancelled. Overnight audio mode is unchanged.';
    notifyListeners();
  }

  void extend(int minutes) {
    if (applying || deadline == null) {
      return;
    }
    if (minutes < 1 || minutes > 720) {
      throw ArgumentError('Choose 1 to 720 minutes.');
    }
    final maxDeadline = _now().add(const Duration(hours: 12));
    final proposed = deadline!.add(Duration(minutes: minutes));
    if (proposed.isAfter(maxDeadline)) {
      throw ArgumentError('Viewing timer cannot exceed 12 hours from now.');
    }
    deadline = deadline!.add(Duration(minutes: minutes));
    lastTimerAction =
        'Timer extended by $minutes minute${minutes == 1 ? '' : 's'}';
    _warned = false;
    notifyListeners();
  }

  Future<void> _expire(int generation) async {
    if (applying || generation != _generation) {
      return;
    }
    applying = true;
    _timer?.cancel();
    notifyListeners();
    Object? closeFailure;
    Object? displayFailure;
    try {
      if (closeOverride == null) {
        try {
          await _stopEntertainmentNow();
        } catch (error) {
          closeFailure = error;
        }
      }
      try {
        final closeTask =
            closeOverride?.call() ?? ViewingSessions.instance.closeAll();
        await closeTask.timeout(const Duration(seconds: 45));
      } catch (error) {
        closeFailure ??= error;
      }
      if (generation != _generation) {
        return;
      }
      // Let browser/gallery window restoration finish before requesting darkness.
      await Future<void>.delayed(const Duration(seconds: 2));
      // In a browser the PC agent, when installed, can power the display off.
      final useAgent =
          displayOverride == null && kIsWeb && await PcAgent.instance.check();
      if (displayOverride == null && !_windowsDesktop && !useAgent) {
        // No app-level display-off here: go black and let the device's
        // screen timeout switch the display off (the wake lock is released).
        darkScreenModeAvailable = true;
        darkScreenModeEnabled = true;
        lastTimerAction = closeFailure == null
            ? 'Screen dimmed'
            : 'Screen dimmed + close partial';
        message = closeFailure == null
            ? 'Viewing finished. Playback stopped and the screen went dark; it turns off on your device\'s normal screen timeout. Sleep Sounds was left running.'
            : 'Viewing timer ended and the screen went dark, but some playback did not close. Close the media and try again.';
        return;
      }
      try {
        await (displayOverride?.call() ??
            (useAgent ? PcAgent.instance.screenOff() : _run('DisplaysOff')));
      } catch (error) {
        displayFailure = error;
      }
      if (closeFailure == null && displayFailure == null) {
        darkScreenModeAvailable = false;
        darkScreenModeEnabled = false;
        lastTimerAction = 'DisplayOff success';
        message =
            'Viewing finished. App-owned playback windows were closed and displays-off was requested. Sleep Sounds was left running.';
      } else if (closeFailure != null && displayFailure == null) {
        darkScreenModeAvailable = false;
        darkScreenModeEnabled = false;
        lastTimerAction = 'DisplayOff success + close partial';
        message =
            'Viewing timer ended and displays-off was requested, but one or more app-owned playback windows did not close. Close the media window and try again.';
      } else if (closeFailure == null && displayFailure != null) {
        darkScreenModeAvailable = true;
        darkScreenModeEnabled = false;
        lastTimerAction = 'DisplayOff failed';
        message =
            'App-owned playback windows were closed, but Windows did not confirm displays-off. Use dark-screen mode if needed, then check power/display settings.';
      } else {
        darkScreenModeAvailable = true;
        darkScreenModeEnabled = false;
        lastTimerAction = 'DisplayOff failed + close failed';
        message =
            'Could not safely finish viewing or turn the displays off. Use dark-screen mode if needed, then check media windows and display settings.';
      }
    } finally {
      deadline = null;
      applying = false;
      notifyListeners();
    }
  }

  Future<void> endOvernight() async {
    if (applying) {
      throw StateError('Wait for the timer to finish.');
    }
    cancelTimer();
    final flag = _guardFile;
    _guardFile = null;
    _guard = null;
    if (flag != null && await flag.exists()) {
      await flag.delete();
    }
    overnight = false;
    darkScreenModeEnabled = false;
    DeviceConnection.instance.setMediaActive('overnight', false);
    if (kIsWeb && PcAgent.instance.connected) {
      try {
        await PcAgent.instance.keepAwake(false);
      } catch (_) {}
    }
    message =
        'Overnight keep-awake ended. The Sleep Sounds browser was not closed.';
    notifyListeners();
  }

  Future<void> _stopEntertainmentNow() async {
    Object? failure;
    final mixed = PlaylistPlaybackRegistry.instance.active;
    if (mixed != null) {
      try {
        mixed.stop();
        PlaylistPlaybackRegistry.instance.clear(mixed);
      } catch (error) {
        failure ??= error;
      }
    }
    try {
      await WakelockPlus.disable().timeout(const Duration(seconds: 2));
    } catch (error) {
      failure ??= error;
    }
    try {
      await MusicMiniPlayerService.instance.closeMini().timeout(
        const Duration(seconds: 2),
      );
    } catch (error) {
      failure ??= error;
    }
    try {
      await PodcastPlayback.instance.stop().timeout(const Duration(seconds: 2));
    } catch (error) {
      failure ??= error;
    }
    try {
      await PipPlaybackController.instance.close().timeout(
        const Duration(seconds: 8),
      );
    } catch (error) {
      failure ??= error;
    }
    if (failure != null) {
      throw failure;
    }
  }

  Future<void> stopEntertainmentNow() async {
    await _stopEntertainmentNow();
    message =
        'App-owned entertainment playback stopped. Sleep Sounds is unchanged.';
    notifyListeners();
  }

  void setDarkScreenMode(bool enabled) {
    if (enabled && !darkScreenModeAvailable) {
      throw StateError(
        'Dark-screen mode is only available after display-off fails.',
      );
    }
    if (darkScreenModeEnabled == enabled) {
      return;
    }
    darkScreenModeEnabled = enabled;
    notifyListeners();
  }
}
