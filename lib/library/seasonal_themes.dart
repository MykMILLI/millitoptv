import 'package:flutter/material.dart';

/// A themed collection that is featured automatically during part of the year
/// (Christmas and holiday movies in December, horror in October, and so on).
///
/// Date ranges are defaults the owner can change; they may wrap the new year.
class SeasonalTheme {
  const SeasonalTheme({
    required this.id,
    required this.title,
    required this.blurb,
    required this.startMonth,
    required this.startDay,
    required this.endMonth,
    required this.endDay,
    required this.keywords,
    required this.gradient,
  });

  final String id;
  final String title;
  final String blurb;
  final int startMonth, startDay, endMonth, endDay;

  /// Lower-case words matched against titles, genres and tags.
  final List<String> keywords;
  final List<Color> gradient;

  bool activeOn(DateTime date) {
    final today = date.month * 100 + date.day;
    final start = startMonth * 100 + startDay;
    final end = endMonth * 100 + endDay;
    return start <= end
        ? today >= start && today <= end
        : today >= start || today <= end;
  }

  bool matchesText(String text) {
    final lower = text.toLowerCase();
    return keywords.any(lower.contains);
  }
}

class SeasonalThemes {
  const SeasonalThemes._();

  static const christmas = SeasonalTheme(
    id: 'christmas',
    title: 'Christmas & Holiday',
    blurb:
        'Every holiday movie and special from all your sources, in one place.',
    startMonth: 11,
    startDay: 15,
    endMonth: 1,
    endDay: 5,
    keywords: ['christmas', 'xmas', 'holiday', 'santa', 'noel'],
    gradient: [Color(0xFF7A1F2E), Color(0xFF1F5A44), Color(0xFF0A2A2E)],
  );

  static const halloween = SeasonalTheme(
    id: 'halloween',
    title: 'Halloween & Horror',
    blurb: 'Scary movies and spooky specials for October.',
    startMonth: 10,
    startDay: 1,
    endMonth: 10,
    endDay: 31,
    keywords: ['halloween', 'horror', 'haunted', 'zombie'],
    gradient: [Color(0xFF4A1A5A), Color(0xFF2A1020), Color(0xFF0A0A12)],
  );

  static const romance = SeasonalTheme(
    id: 'romance',
    title: 'Romance',
    blurb: 'Love stories for Valentine’s season.',
    startMonth: 2,
    startDay: 1,
    endMonth: 2,
    endDay: 14,
    keywords: ['romance', 'romantic', 'valentine'],
    gradient: [Color(0xFF7A3B5B), Color(0xFF2A1020), Color(0xFF0A0A12)],
  );

  static const summer = SeasonalTheme(
    id: 'summer',
    title: 'Summer blockbusters',
    blurb: 'Big action and adventure for the long days.',
    startMonth: 6,
    startDay: 1,
    endMonth: 8,
    endDay: 31,
    keywords: ['action', 'adventure', 'blockbuster'],
    gradient: [Color(0xFF8F5A2A), Color(0xFF2A1608), Color(0xFF0A0A12)],
  );

  static const thanksgiving = SeasonalTheme(
    id: 'thanksgiving',
    title: 'Thanksgiving',
    blurb: 'Family favourites and feel-good movies for the long weekend.',
    startMonth: 11,
    startDay: 1,
    endMonth: 11,
    endDay: 30,
    keywords: ['thanksgiving'],
    gradient: [Color(0xFF8F5A2A), Color(0xFF4A2A10), Color(0xFF0A0A12)],
  );

  static const defaults = <SeasonalTheme>[
    christmas,
    halloween,
    romance,
    summer,
  ];

  /// Look (title, blurb, colours) for a collection id, with a neutral
  /// fallback so any collection can be featured.
  static SeasonalTheme lookFor(String id, {required String label}) {
    for (final theme in [...defaults, thanksgiving]) {
      if (theme.id == id) return theme;
    }
    return SeasonalTheme(
      id: id,
      title: label,
      blurb: 'A themed collection from all your sources.',
      startMonth: 1,
      startDay: 1,
      endMonth: 12,
      endDay: 31,
      keywords: const [],
      gradient: const [Color(0xFF2A4D8F), Color(0xFF0E1B38)],
    );
  }

  /// The theme to feature on [now], or null when none applies.
  static SeasonalTheme? active(
    DateTime now, {
    List<SeasonalTheme> themes = defaults,
  }) {
    for (final theme in themes) {
      if (theme.activeOn(now)) return theme;
    }
    return null;
  }
}
