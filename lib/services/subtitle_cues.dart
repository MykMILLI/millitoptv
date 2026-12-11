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
  if (text.contains('[Events]')) {
    final ass = _parseAss(text);
    if (ass.isNotEmpty) return ass;
  }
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

/// Reads the dialogue lines of an ASS/SSA file. Styling is dropped.
List<SubtitleCue> _parseAss(String text) {
  final cues = <SubtitleCue>[];
  var startAt = 1, endAt = 2, textAt = 9, fields = 10;
  var inEvents = false;
  for (final raw in text.replaceAll('\r\n', '\n').replaceAll('\r', '\n').split('\n')) {
    final line = raw.trim();
    if (line.startsWith('[')) {
      inEvents = line.toLowerCase() == '[events]';
      continue;
    }
    if (!inEvents) continue;
    if (line.toLowerCase().startsWith('format:')) {
      final names = line
          .substring(7)
          .split(',')
          .map((name) => name.trim().toLowerCase())
          .toList();
      fields = names.length;
      startAt = names.indexOf('start');
      endAt = names.indexOf('end');
      textAt = names.indexOf('text');
      if (startAt < 0 || endAt < 0 || textAt < 0) return const [];
      continue;
    }
    if (!line.toLowerCase().startsWith('dialogue:')) continue;
    final parts = line.substring(9).trim().split(',');
    if (parts.length < fields) continue;
    final start = _stamp(parts[startAt].trim());
    final end = _stamp(parts[endAt].trim());
    if (start == null || end == null) continue;
    final body = parts
        .sublist(textAt)
        .join(',')
        .replaceAll(RegExp(r'\{[^}]*\}'), '')
        .replaceAll('\\N', '\n')
        .replaceAll('\\n', '\n')
        .replaceAll('\\h', ' ')
        .trim();
    if (body.isEmpty) continue;
    cues.add(SubtitleCue(start, end, body));
  }
  cues.sort((a, b) => a.start.compareTo(b.start));
  return cues;
}
