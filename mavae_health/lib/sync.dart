// Reads the last days from Health Connect (where Samsung Health puts the Galaxy
// Watch's data) and sends them to Home Hub. Safe to repeat: the Hub matches
// workouts by their Health Connect id and days by date.
import 'dart:convert';

import 'package:health/health.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

const healthTypes = <HealthDataType>[
  HealthDataType.WORKOUT,
  HealthDataType.STEPS,
  HealthDataType.ACTIVE_ENERGY_BURNED,
  HealthDataType.HEART_RATE,
  HealthDataType.RESTING_HEART_RATE,
  HealthDataType.SLEEP_SESSION,
  HealthDataType.WEIGHT,
  HealthDataType.BODY_FAT_PERCENTAGE,
  HealthDataType.NUTRITION,
];

class SyncResult {
  const SyncResult(this.ok, this.message);
  final bool ok;
  final String message;
}

/// The Hub address, from whatever the person pasted ("hub.millitop.net", or the full sync address).
String cleanServer(String raw) {
  var s = raw.trim();
  if (s.isEmpty) return s;
  if (!s.startsWith('http://') && !s.startsWith('https://')) s = 'https://$s';
  s = s.replaceAll(RegExp(r'/+$'), '');
  if (s.endsWith('/api/health-sync')) s = s.substring(0, s.length - '/api/health-sync'.length);
  return s;
}

String dayKey(DateTime d) {
  final l = d.toLocal();
  return '${l.year}-${l.month.toString().padLeft(2, '0')}-${l.day.toString().padLeft(2, '0')}';
}

num? numberOf(HealthDataPoint p) {
  final v = p.value;
  return v is NumericHealthValue ? v.numericValue : null;
}

Future<SyncResult> syncNow() async {
  final prefs = await SharedPreferences.getInstance();
  final server = cleanServer(prefs.getString('server') ?? '');
  final code = (prefs.getString('code') ?? '').trim();
  if (server.isEmpty || code.isEmpty) return const SyncResult(false, 'Add the Home Hub address and your sync code first.');

  final health = Health();
  await health.configure();
  if (!await health.isHealthConnectAvailable()) {
    return const SyncResult(false, 'Health Connect is not installed or needs an update.');
  }

  final now = DateTime.now();
  final last = DateTime.tryParse(prefs.getString('lastSync') ?? '');
  // First time: the last 30 days. After that: from two days before the last sync (late watch uploads).
  final from = last == null ? now.subtract(const Duration(days: 30)) : last.subtract(const Duration(days: 2));
  final start = DateTime(from.year, from.month, from.day);

  List<HealthDataPoint> points;
  try {
    points = await health.getHealthDataFromTypes(types: healthTypes, startTime: start, endTime: now);
  } catch (e) {
    return SyncResult(false, 'Health Connect would not share the data. Open the app and tap "Allow Health Connect". ($e)');
  }
  final seen = <String>{};
  points = points.where((p) => seen.add('${p.uuid}|${p.type.name}|${p.dateFrom}')).toList();

  final heart = points.where((p) => p.type == HealthDataType.HEART_RATE).toList();
  final workouts = <Map<String, dynamic>>[];
  final days = <String, Map<String, dynamic>>{};
  Map<String, dynamic> day(String key) => days.putIfAbsent(key, () => <String, dynamic>{'date': key});
  final weights = <String, Map<String, dynamic>>{};
  final bodyFat = <String, num>{};

  for (final p in points) {
    final v = p.value;
    switch (p.type) {
      case HealthDataType.WORKOUT:
        if (v is! WorkoutHealthValue) break;
        final hr = heart.where((h) => !h.dateFrom.isBefore(p.dateFrom) && !h.dateFrom.isAfter(p.dateTo)).map(numberOf).whereType<num>().toList();
        workouts.add({
          'id': p.uuid,
          'type': v.workoutActivityType.name,
          'start': p.dateFrom.toUtc().toIso8601String(),
          'end': p.dateTo.toUtc().toIso8601String(),
          if (v.totalEnergyBurned != null) 'calories': v.totalEnergyBurned,
          if (v.totalDistance != null) 'distance_m': v.totalDistance,
          if (v.totalSteps != null) 'steps': v.totalSteps,
          if (hr.isNotEmpty) 'avg_hr': (hr.reduce((a, b) => a + b) / hr.length).round(),
          if (hr.isNotEmpty) 'max_hr': hr.reduce((a, b) => a > b ? a : b).round(),
        });
        final d = day(dayKey(p.dateFrom));
        d['active_min'] = (d['active_min'] ?? 0) + p.dateTo.difference(p.dateFrom).inMinutes;
        break;
      case HealthDataType.ACTIVE_ENERGY_BURNED:
        final n = numberOf(p);
        if (n != null) day(dayKey(p.dateFrom))['active_kcal'] = ((day(dayKey(p.dateFrom))['active_kcal'] ?? 0) as num) + n;
        break;
      case HealthDataType.RESTING_HEART_RATE:
        final n = numberOf(p);
        if (n != null) day(dayKey(p.dateFrom))['resting_hr'] = n.round();
        break;
      case HealthDataType.SLEEP_SESSION:
        // Counted on the morning you woke up.
        final mins = p.dateTo.difference(p.dateFrom).inMinutes;
        final d = day(dayKey(p.dateTo));
        d['sleep_min'] = ((d['sleep_min'] ?? 0) as num) + mins;
        break;
      case HealthDataType.WEIGHT:
        final n = numberOf(p);
        if (n != null) weights[dayKey(p.dateFrom)] = {'date': dayKey(p.dateFrom), 'kg': n};
        break;
      case HealthDataType.BODY_FAT_PERCENTAGE:
        final n = numberOf(p);
        if (n != null) bodyFat[dayKey(p.dateFrom)] = n;
        break;
      case HealthDataType.NUTRITION:
        if (v is NutritionHealthValue) {
          final d = day(dayKey(p.dateFrom));
          if (v.calories != null) d['eaten_kcal'] = ((d['eaten_kcal'] ?? 0) as num) + v.calories!;
          if (v.protein != null) d['protein_g'] = ((d['protein_g'] ?? 0) as num) + v.protein!;
        }
        break;
      default:
        break;
    }
  }
  bodyFat.forEach((k, bf) => weights[k]?['body_fat'] = bf);

  // Steps: Health Connect's own total, so phone + watch steps aren't counted twice.
  for (var d = start; !d.isAfter(now); d = d.add(const Duration(days: 1))) {
    final end = d.add(const Duration(days: 1));
    try {
      final steps = await health.getTotalStepsInInterval(d, end.isAfter(now) ? now : end);
      if (steps != null && steps > 0) day(dayKey(d))['steps'] = steps;
    } catch (_) {}
  }

  final body = jsonEncode({'workouts': workouts, 'days': days.values.toList(), 'weights': weights.values.toList()});
  http.Response r;
  try {
    r = await http
        .post(Uri.parse('$server/api/health-sync'),
            headers: {'Authorization': 'Bearer $code', 'Content-Type': 'application/json'}, body: body)
        .timeout(const Duration(seconds: 60));
  } catch (e) {
    return SyncResult(false, "Couldn't reach Home Hub at $server. Check your internet or the address.");
  }
  if (r.statusCode == 401) return const SyncResult(false, 'Home Hub says the sync code is not valid. Make a new one on the Fitness page.');
  if (r.statusCode != 200) return SyncResult(false, 'Home Hub answered with an error (${r.statusCode}).');
  Map<String, dynamic> reply = {};
  try {
    reply = jsonDecode(r.body) as Map<String, dynamic>;
  } catch (_) {}
  await prefs.setString('lastSync', now.toIso8601String());
  final added = reply['workouts_added'] ?? 0;
  final msg = 'Synced ${days.length} days and ${workouts.length} workouts ($added new) for ${reply['member'] ?? 'you'}.';
  await prefs.setString('lastMessage', msg);
  return SyncResult(true, msg);
}
