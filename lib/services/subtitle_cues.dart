/// One timed line of a subtitle file.
class SubtitleCue {
  const SubtitleCue(this.start, this.end, this.text);

  final Duration start;
  final Duration end;
  final String text;
}

final RegExp _timing = RegExp(
  r'((?:\d{1,2}:)?\d{1,2}:\d{2}[.,]\d{1,3})\s*-->\s*((?:\d{1,2}:)?\d{1,2}:\d{2}[.,]\d{1,3})',
);

Duration? _stamp(String raw) {
  final parts = raw.replaceAll(',', '.').split(':');
  if (parts.length < 2 || parts.length > 3) return null;
  final seconds = double.tryParse(parts.last);
  final minutes = int.tryParse(parts[parts.length - 2]);
  final hours = parts.length == 3 ? int.tryParse(parts.first) : 0;
  if (seconds == null || minutes == null || hours == null) return null;
  return Duration(
    milliseconds:
        ((hours * 3600 + minutes * 60) * 1000 + (seconds * 1000).round()),
  );
}

/// Reads WebVTT or SRT text into cues. Markup (`<i>`, `{\an8}`) is removed.
/// Anything it cannot read is skipped, so a damaged file gives fewer cues, not
/// an error.
List<SubtitleCue> parseSubtitleCues(String text) {
  final cues = <SubtitleCue>[];
  final blocks = text
      .replaceAll('\r\n', '\n')
      .replaceAll('\r', '\n')
      .replaceFirst('﻿', '')
      .split(RegExp(r'\n{2,}'));
  for (final block in blocks) {
    final lines = block.split('\n');
    final at = lines.indexWhere(_timing.hasMatch);
    if (at < 0) continue;
    final match = _timing.firstMatch(lines[at])!;
    final start = _stamp(match.group(1)!);
    final end = _stamp(match.group(2)!);
    if (start == null || end == null) continue;
    final body = lines
        .skip(at + 1)
        .join('\n')
        .replaceAll(RegExp(r'<[^>]*>'), '')
        .replaceAll(RegExp(r'\{\\[^}]*\}'), '')
        .replaceAll('&amp;', '&')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&nbsp;', ' ')
        .trim();
    if (body.isEmpty) continue;
    cues.add(SubtitleCue(start, end, body));
  }
  cues.sort((a, b) => a.start.compareTo(b.start));
  return cues;
}

/// The text to show at [at], or null between lines.
String? subtitleTextAt(List<SubtitleCue> cues, Duration at) {
  if (cues.isEmpty) return null;
  var low = 0;
  var high = cues.length - 1;
  var found = -1;
  while (low <= high) {
    final mid = (low + high) ~/ 2;
    if (cues[mid].start <= at) {
      found = mid;
      low = mid + 1;
    } else {
      high = mid - 1;
    }
  }
  // Cues may overlap; look back a few for one that is still showing.
  for (var i = found; i >= 0 && i > found - 4; i--) {
    if (at < cues[i].end) return cues[i].text;
  }
  return null;
}
