import 'package:flutter_test/flutter_test.dart';
import 'package:millitop_tv/services/subtitle_cues.dart';

void main() {
  test('ASS dialogue lines become cues without styling', () {
    const ass = '''
[Script Info]
Title: x

[Events]
Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text
Dialogue: 0,0:00:01.50,0:00:03.00,Default,,0,0,0,,{\\an8}Hello, world
Dialogue: 0,0:01:00.00,0:01:02.25,Default,,0,0,0,,Line one\\NLine two
''';
    final cues = parseSubtitleCues(ass);
    expect(cues, hasLength(2));
    expect(cues[0].start, const Duration(milliseconds: 1500));
    expect(cues[0].text, 'Hello, world');
    expect(cues[1].end, const Duration(minutes: 1, seconds: 2, milliseconds: 250));
    expect(cues[1].text, 'Line one\nLine two');
  });

  test('SRT still parses', () {
    final cues = parseSubtitleCues('1\n00:00:01,000 --> 00:00:02,500\n<i>Hi</i>\n');
    expect(cues.single.text, 'Hi');
  });
}
