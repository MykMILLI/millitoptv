import 'package:flutter_test/flutter_test.dart';
import 'package:millitop_tv/features/millitop_ai/mavae_catalog_service.dart';

void main() {
  test('exact and whole-word titles score highest', () {
    expect(mediaSearchScore('Key & Peele', 'key peele'), greaterThan(0));
    expect(mediaSearchScore('The Bear', 'the bear'), 100);
    expect(mediaSearchScore('Dune: Part Two', 'dune'), greaterThanOrEqualTo(80));
  });

  test('typing the start of words finds the title', () {
    expect(mediaSearchScore('Key & Peele', 'key pee'), greaterThanOrEqualTo(55));
    expect(mediaSearchScore('Severance', 'sever'), greaterThanOrEqualTo(55));
  });

  test('a fragment inside a title finds it', () {
    expect(mediaSearchScore('Breaking Bad', 'king ba'), greaterThanOrEqualTo(55));
  });

  test('unrelated titles do not match', () {
    expect(mediaSearchScore('The Bear', 'zzz'), lessThan(55));
    expect(mediaSearchScore('Italian Job', 'xq'), lessThan(55));
  });
}
