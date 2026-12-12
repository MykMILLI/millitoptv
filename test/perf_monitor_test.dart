import 'package:flutter_test/flutter_test.dart';
import 'package:millitop_tv/services/perf_monitor.dart';

void main() {
  test('a quiet minute is not reported', () {
    expect(PerfMonitor.summarize([16, 16, 16], 0), isNull);
  });

  test('smooth frames are fine and late ones are flagged', () {
    final smooth = PerfMonitor.summarize(List<double>.filled(120, 12), 2)!;
    expect(smooth['frames'], 120);
    expect(PerfMonitor.janky(smooth), isFalse);
    final choppy = PerfMonitor.summarize(
      [...List<double>.filled(60, 12), ...List<double>.filled(60, 45)],
      60,
      worstRaster: 44,
    )!;
    expect(choppy['slowPct'], 50.0);
    expect(choppy['worstMs'], 45.0);
    expect(PerfMonitor.janky(choppy), isTrue);
  });
}
