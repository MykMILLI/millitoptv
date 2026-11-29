import 'package:flutter_test/flutter_test.dart';
import 'package:millitop_tv/features/millitop_ai/mavae_catalog_service.dart';

void main() {
  test('bare channel names find how providers list them', () {
    for (final title in [
      'Food Network',
      'US: FOOD NETWORK HD',
      'US| FOOD HD',
      'FOODNETWORK',
      'Food.Network.East',
    ]) {
      expect(mavaeMatchesChannel(title, 'food network'), isTrue, reason: title);
    }
    expect(mavaeMatchesChannel('ESPN 2', 'espn'), isTrue);
    expect(mavaeMatchesChannel('US: HGTV', 'hgtv channel'), isTrue);
  });

  test('unrelated channels do not match', () {
    expect(mavaeMatchesChannel('Fox News', 'food network'), isFalse);
    expect(mavaeMatchesChannel('Cooking Channel', 'food network'), isFalse);
  });

  test('the exact name ranks above looser matches', () {
    expect(
      mavaeChannelScore('Food Network', 'food network'),
      greaterThan(mavaeChannelScore('US| FOOD HD', 'food network')),
    );
  });
}
