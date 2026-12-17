class M3uEpisodeLabel {
  final String showTitle;
  final int season;
  final int episode;
  final String episodeTitle;
  const M3uEpisodeLabel({
    required this.showTitle,
    required this.season,
    required this.episode,
    required this.episodeTitle,
  });
}

/// Providers often send "Key &amp; Peele" for some rows and "Key & Peele" for
/// others. Decoding first keeps every episode of a show under one name.
String decodeTitleEntities(String value) {
  if (!value.contains('&')) return value;
  return value
      .replaceAll('&amp;', '&')
      .replaceAll('&#38;', '&')
      .replaceAll('&#039;', "'")
      .replaceAll('&#39;', "'")
      .replaceAll('&apos;', "'")
      .replaceAll('&quot;', '"')
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&amp;', '&');
}

/// A show's name reduced to what identifies it: "Key & Peele",
/// "Key and Peele" and "Key &amp; Peele" are the same show.
String showIdentity(String value) => decodeTitleEntities(value)
    .toLowerCase()
    .replaceAll(RegExp(r'\s*&\s*'), ' and ')
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();

M3uEpisodeLabel? parseM3uEpisodeLabel(String value) {
  value = decodeTitleEntities(value);
  final patterns = [
    RegExp(
      r'^(.*?)\bS(\d{1,3})[\s._-]*E(\d{1,4})\b(.*)$',
      caseSensitive: false,
    ),
    RegExp(r'^(.*?)\b(\d{1,3})x(\d{1,4})\b(.*)$', caseSensitive: false),
  ];
  for (final pattern in patterns) {
    final match = pattern.firstMatch(value.trim());
    if (match == null) continue;
    final show = match
        .group(1)!
        .replaceAll(RegExp(r'[._]'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .replaceFirst(RegExp(r'[\s:—–-]+$'), '')
        .trim();
    if (show.isEmpty) return null;
    final tail = match
        .group(4)!
        .replaceFirst(RegExp(r'^[\s:—–._-]+'), '')
        .trim();
    return M3uEpisodeLabel(
      showTitle: show,
      season: int.parse(match.group(2)!),
      episode: int.parse(match.group(3)!),
      episodeTitle: tail.isEmpty ? value.trim() : tail,
    );
  }
  return null;
}

String normalizeLiveTvMetadataTitle(String value) {
  var title = parseM3uEpisodeLabel(value)?.showTitle ?? value.trim();
  title = title.replaceAll(RegExp(r'\[[^\]]*\]'), ' ');
  title = title.replaceAll(RegExp(r'\((?:19|20)\d{2}\)'), ' ');
  title = title.replaceAll(RegExp(r'[._]'), ' ');
  title = title.replaceAll(
    RegExp(
      r'\b(uhd|fhd|hd|sd|hevc|x265|x264|h264|h265|web-dl|webrip|bluray|brrip|dvdrip|hdrip|remux|dubbed|multi|xvid|aac|ac3|dts|proper|repack|yify|rarbg|1080p|720p|2160p|480p)\b',
      caseSensitive: false,
    ),
    ' ',
  );
  return title.replaceAll(RegExp(r'\s+'), ' ').trim();
}
