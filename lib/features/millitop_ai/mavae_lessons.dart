import 'dart:async';

import '../../services/device_connection.dart';
import 'ai_models.dart';

/// A shorthand someone taught Mavae: when they say [phrase] they mean [means].
class MavaeShortcut {
  const MavaeShortcut(this.phrase, this.means);
  final String phrase;
  final String means;
}

/// Lessons that fit what was just said, for this household.
class MavaeLessonContext {
  const MavaeLessonContext({this.shortcuts = const [], this.block = ''});
  final List<MavaeShortcut> shortcuts;

  /// Ready-made "Things this family has taught you" text for her planner.
  final String block;
  static const empty = MavaeLessonContext();
}

/// What Mavae says after being corrected, and what to do now (if anything).
class MavaeTeachResult {
  const MavaeTeachResult({required this.text, this.redo = '', this.status});
  final String text;
  final String redo;

  /// 'active' (a trainer taught her), 'pending' (waits for approval) or null.
  final String? status;
}

final _notTeaching = RegExp(
  r"^(?:no(?:pe)?[,.! ]*(?:thanks?|thank you|problem|worries|need|that'?s ok(?:ay)?|it'?s fine|never ?mind)?|never ?mind)[.! ]*$",
  caseSensitive: false,
);
final _explicit = RegExp(
  r"\b(?:remember|learn|note|keep in mind|don'?t forget) that\b|^(?:from now on|next time|in the future|going forward)\b|^when (?:i|we|someone|anyone|[a-z]+) says?\b",
  caseSensitive: false,
);
final _afterReply = <RegExp>[
  RegExp(
    r"^(?:no|nope|wrong|incorrect|not quite|not right|that'?s not right|that is not right|that'?s wrong|that is wrong|that'?s incorrect)[,.!\s]+\S+\s+\S+",
    caseSensitive: false,
  ),
  RegExp(r'\bi meant\b', caseSensitive: false),
  RegExp(
    r"\bthat'?s not what i (?:meant|asked|wanted|said)\b",
    caseSensitive: false,
  ),
];

/// Is this someone correcting or teaching Mavae? Matches the dashboard's
/// check (mavae-lessons.mjs). "No, …" and "I meant …" only count right after
/// she said something; "remember that …" always does.
bool mavaeLooksLikeTeaching(String text, {bool afterReply = true}) {
  final t = text.trim();
  if (t.isEmpty || t.length > 600 || _notTeaching.hasMatch(t)) return false;
  if (_explicit.hasMatch(t)) return true;
  return afterReply && _afterReply.any((rx) => rx.hasMatch(t));
}

/// Swaps taught shortcuts into what someone said ("the big list" -> "Costco").
String mavaeApplyShortcuts(String text, List<MavaeShortcut> shortcuts) {
  var out = text;
  for (final s in shortcuts) {
    if (s.phrase.trim().isEmpty || s.means.trim().isEmpty) continue;
    final rx = RegExp(
      '(^|[^a-z0-9])${RegExp.escape(s.phrase)}(?=\$|[^a-z0-9])',
      caseSensitive: false,
    );
    out = out.replaceAllMapped(rx, (m) => '${m.group(1)}${s.means}');
  }
  return out;
}

/// Talks to the dashboard about Mavae's lessons.
abstract class MavaeLessonsClient {
  Future<MavaeLessonContext> lessons(String text);
  Future<MavaeTeachResult?> teach(String message, List<AiMessage> history);
}

class DeviceMavaeLessonsClient implements MavaeLessonsClient {
  DeviceMavaeLessonsClient({DeviceConnection? connection})
    : _connection = connection ?? DeviceConnection.instance;
  final DeviceConnection _connection;

  @override
  Future<MavaeLessonContext> lessons(String text) async {
    try {
      final data = await _connection
          .postDevice(
            '/api/device/mavae/lessons',
            {'text': text.length > 800 ? text.substring(0, 800) : text},
            expectedConnection: _connection.connectionKey,
          )
          .timeout(const Duration(seconds: 4));
      final raw = data['shortcuts'];
      final shortcuts = <MavaeShortcut>[
        if (raw is List)
          for (final item in raw.take(100))
            if (item is Map &&
                item['phrase'] is String &&
                item['means'] is String)
              MavaeShortcut(item['phrase'] as String, item['means'] as String),
      ];
      final block = data['block'];
      return MavaeLessonContext(
        shortcuts: shortcuts,
        block: block is String && block.length <= 1600 ? block : '',
      );
    } catch (_) {
      return MavaeLessonContext.empty;
    }
  }

  @override
  Future<MavaeTeachResult?> teach(
    String message,
    List<AiMessage> history,
  ) async {
    try {
      final data = await _connection
          .postDevice(
            '/api/device/mavae/teach',
            {
              'message': message,
              'history': [
                for (final m in history.skip(
                  history.length > 6 ? history.length - 6 : 0,
                ))
                  {
                    'role': m.role.name,
                    'text': m.text.length > 800
                        ? m.text.substring(0, 800)
                        : m.text,
                  },
              ],
            },
            expectedConnection: _connection.connectionKey,
          )
          .timeout(const Duration(seconds: 45));
      final text = data['text'];
      if (text is! String || text.trim().isEmpty) return null;
      final learned = data['learned'];
      return MavaeTeachResult(
        text: text.trim(),
        redo: data['redo'] is String ? (data['redo'] as String).trim() : '',
        status: learned is Map ? learned['status']?.toString() : null,
      );
    } catch (_) {
      return null;
    }
  }
}
