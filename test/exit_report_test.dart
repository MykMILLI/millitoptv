import 'package:flutter_test/flutter_test.dart';
import 'package:millitop_tv/services/exit_report.dart';

Map<String, Object?> _exit(String reason, int timestamp) => {
  'timestamp': timestamp,
  'reason': reason,
  'description': 'test',
};

void main() {
  test('only abnormal endings newer than the last report are selected', () {
    final picked = ExitReport.select(
      [
        _exit('CRASH_NATIVE', 300),
        _exit('USER_REQUESTED', 290),
        _exit('EXIT_SELF', 280),
        _exit('ANR', 100),
        _exit('LOW_MEMORY', 200),
        'not a map',
      ],
      since: 150,
    );
    expect(picked.map((e) => e['reason']), ['LOW_MEMORY', 'CRASH_NATIVE']);
  });

  test('a long main-thread stack is split into 500-character-safe parts', () {
    final trace = List.filled(1100, 'x').join();
    final parts = ExitReport.traceDetails(trace);
    expect(parts.keys, ['mainThread1', 'mainThread2', 'mainThread3']);
    expect(parts.values.every((v) => (v! as String).length <= 480), isTrue);
    expect(parts.values.map((v) => (v! as String).length).reduce((a, b) => a + b), 1100);
    expect(ExitReport.traceDetails(null), isEmpty);
    expect(ExitReport.traceDetails('  '), isEmpty);
  });

  test('nothing is selected when everything was already reported', () {
    expect(ExitReport.select([_exit('CRASH', 5)], since: 5), isEmpty);
  });
}
