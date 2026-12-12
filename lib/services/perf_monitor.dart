import 'dart:async';
import 'dart:io' show ProcessInfo;

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';

import 'app_log.dart';

/// How smooth the app is on this device: once a minute, while the screen is
/// actually changing, it sends frame times and memory to the dashboard's
/// Device logs. A minute that drops a lot of frames is a warning, so a slow
/// device (an NVIDIA Shield, an older phone) shows up there with numbers.
class PerfMonitor {
  PerfMonitor._();

  static final PerfMonitor instance = PerfMonitor._();

  static const Duration period = Duration(seconds: 60);

  /// One frame at 60 frames a second.
  static const double budgetMs = 1000 / 60;

  final List<double> _totals = [];
  int _slow = 0;
  double _worstBuild = 0;
  double _worstRaster = 0;
  Timer? _timer;

  void start() {
    if (_timer != null) {
      return;
    }
    SchedulerBinding.instance.addTimingsCallback(_onTimings);
    _timer = Timer.periodic(period, (_) => _report());
  }

  void _onTimings(List<FrameTiming> timings) {
    for (final t in timings) {
      final build = t.buildDuration.inMicroseconds / 1000;
      final raster = t.rasterDuration.inMicroseconds / 1000;
      _totals.add(t.totalSpan.inMicroseconds / 1000);
      if (build > budgetMs || raster > budgetMs) {
        _slow++;
      }
      if (build > _worstBuild) _worstBuild = build;
      if (raster > _worstRaster) _worstRaster = raster;
    }
  }

  /// Frame numbers for one period (null when too few frames to say anything).
  @visibleForTesting
  static Map<String, Object?>? summarize(
    List<double> totals,
    int slow, {
    double worstBuild = 0,
    double worstRaster = 0,
  }) {
    if (totals.length < 30) {
      return null; // nothing much moved on screen: not worth a report
    }
    final sorted = [...totals]..sort();
    double at(double q) => sorted[((sorted.length - 1) * q).round()];
    double round1(double v) => (v * 10).roundToDouble() / 10;
    return {
      'frames': sorted.length,
      'slowFrames': slow,
      'slowPct': round1(slow * 100 / sorted.length),
      'p50Ms': round1(at(0.5)),
      'p90Ms': round1(at(0.9)),
      'p99Ms': round1(at(0.99)),
      'worstMs': round1(sorted.last),
      'worstBuildMs': round1(worstBuild),
      'worstRasterMs': round1(worstRaster),
    };
  }

  /// Janky when a quarter of the frames miss, or one in ten takes twice as long as it should.
  @visibleForTesting
  static bool janky(Map<String, Object?> s) =>
      (s['slowPct'] as double) >= 25 || (s['p90Ms'] as double) > 2 * budgetMs;

  void _report() {
    final summary = summarize(
      _totals,
      _slow,
      worstBuild: _worstBuild,
      worstRaster: _worstRaster,
    );
    _totals.clear();
    _slow = 0;
    _worstBuild = 0;
    _worstRaster = 0;
    if (summary == null) {
      return;
    }
    if (!kIsWeb) {
      try {
        summary['memoryMb'] = ProcessInfo.currentRss ~/ (1024 * 1024);
      } catch (_) {}
    }
    if (janky(summary)) {
      AppLog.warn(
        LogCategory.perf,
        'Slow, choppy screen: ${summary['slowPct']}% of frames were late',
        details: summary,
      );
    } else {
      AppLog.info(LogCategory.perf, 'Screen smoothness', details: summary);
    }
  }
}
