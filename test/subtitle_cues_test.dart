import 'package:flutter_test/flutter_test.dart';
import 'package:millitop_tv/services/subtitle_cues.dart';

void main() {
  test('reads WebVTT with header, cue ids and markup', () {
    const vtt = 'WEBVTT\n\n1\n00:00:01.000 --> 00:00:03.500\n<i>Hello</i> there\n\n'
        '00:01:00.000 --> 00:01:02.000 align:start\n{\\an8}Top line\nSecond\n';
    final cues = parseSubtitleCues(vtt);
    expect(cues.length, 2);
    expect(cues[0].text, 'Hello there');
    expect(cues[0].start, const Duration(seconds: 1));
    expect(cues[0].end, const Duration(milliseconds: 3500));
    expect(cues[1].text, 'Top line\nSecond');
    expect(cues[1].start, const Duration(minutes: 1));
  });

  test('reads SRT with comma times and CRLF', () {
    const srt = '1\r\n00:00:05,200 --> 00:00:07,000\r\nSubtitle\r\n\r\n';
    final cues = parseSubtitleCues(srt);
    expect(cues.single.start, const Duration(milliseconds: 5200));
  });

  test('finds the line showing at a time', () {
    final cues = parseSubtitleCues(
      'WEBVTT\n\n00:00:01.000 --> 00:00:02.000\nA\n\n00:00:05.000 --> 00:00:06.000\nB\n',
    );
    expect(subtitleTextAt(cues, const Duration(milliseconds: 500)), isNull);
    expect(subtitleTextAt(cues, const Duration(milliseconds: 1500)), 'A');
    expect(subtitleTextAt(cues, const Duration(seconds: 3)), isNull);
    expect(subtitleTextAt(cues, const Duration(milliseconds: 5500)), 'B');
  });
}
