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

  test('nothing is selected when everything was already reported', () {
    expect(ExitReport.select([_exit('CRASH', 5)], since: 5), isEmpty);
  });
}
