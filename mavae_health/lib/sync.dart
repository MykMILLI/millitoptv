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

/// Everything else Home Hub keeps (smart scale, vitals, sleep stages, water…): type -> (Home Hub kind, how a day adds up).
/// Each is read on its own, so a phone or watch without one of them still syncs the rest.
const extraTypes = <HealthDataType, (String, String)>{
  HealthDataType.BODY_WATER_MASS: ('body_water_kg', 'latest'),
  HealthDataType.LEAN_BODY_MASS: ('lean_mass_kg', 'latest'),
  HealthDataType.HEIGHT: ('height_cm', 'latest'),
  HealthDataType.BASAL_ENERGY_BURNED: ('bmr_kcal', 'latest'),
  HealthDataType.BLOOD_OXYGEN: ('spo2_pct', 'avg'),
  HealthDataType.HEART_RATE_VARIABILITY_RMSSD: ('hrv_ms', 'avg'),
  HealthDataType.RESPIRATORY_RATE: ('resp_rate', 'avg'),
  HealthDataType.VO2_MAX: ('vo2max', 'latest'),
  HealthDataType.BODY_TEMPERATURE: ('body_temp_c', 'avg'),
  HealthDataType.BLOOD_PRESSURE_SYSTOLIC: ('bp_sys', 'avg'),
  HealthDataType.BLOOD_PRESSURE_DIASTOLIC: ('bp_dia', 'avg'),
  HealthDataType.BLOOD_GLUCOSE: ('glucose_mgdl', 'avg'),
  HealthDataType.WATER: ('water_ml', 'sum'),
  HealthDataType.FLIGHTS_CLIMBED: ('floors', 'sum'),
  HealthDataType.DISTANCE_DELTA: ('distance_m', 'sum'),
  HealthDataType.TOTAL_CALORIES_BURNED: ('total_kcal', 'sum'),
  HealthDataType.SLEEP_DEEP: ('sleep_deep_min', 'minutes'),
  HealthDataType.SLEEP_LIGHT: ('sleep_light_min', 'minutes'),
  HealthDataType.SLEEP_REM: ('sleep_rem_min', 'minutes'),
  HealthDataType.SLEEP_AWAKE: ('sleep_awake_min', 'minutes'),
};

/// The types this phone can read (asking for one it can't would fail the whole request).
Future<List<HealthDataType>> availableTypes(Health health) async {
  final out = <HealthDataType>[...healthTypes];
  for (final t in extraTypes.keys) {
    try {
      if (health.isDataTypeAvailable(t)) out.add(t);
    } catch (_) {}
  }
  return out;
}

/// Converts a reading to Home Hub's units (some sources send metres, litres or fractions).
num _toHub(String kind, num v) {
  switch (kind) {
    case 'height_cm':
      return v < 3 ? v * 100 : v;
    case 'water_ml':
      return v < 20 ? v * 1000 : v;
    case 'spo2_pct':
      return v <= 1 ? v * 100 : v;
    default:
      return v;
  }
}

const appVersion = '1.2.0';

/// A short history on the phone (newest first), shown under Health → Sync log.
Future<void> addLog(String line) async {
  final p = await SharedPreferences.getInstance();
  final now = DateTime.now();
  final stamp = '${now.month}/${now.day} ${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}';
  final log = p.getStringList('log') ?? <String>[];
  log.insert(0, '$stamp  $line');
  await p.setStringList('log', log.take(40).toList());
}

Map<String, String> appHeaders(SharedPreferences p) => {
      'X-Mavae-App': appVersion,
      'X-Mavae-Device': p.getString('device') ?? 'Android',
    };

/// Tells Home Hub about a problem on the phone, so it shows in the Fitness sync history. Never throws.
Future<void> reportProblem(String stage, String message) async {
  try {
    final p = await SharedPreferences.getInstance();
    final server = cleanServer(p.getString('server') ?? '');
    final code = (p.getString('code') ?? '').trim();
    if (server.isEmpty) return;
    await http
        .post(Uri.parse('$server/api/health-sync/report'),
            headers: {
              ...appHeaders(p),
              'Content-Type': 'application/json',
              if (code.isNotEmpty) 'Authorization': 'Bearer $code',
            },
            body: jsonEncode({'stage': stage, 'message': message.length > 240 ? message.substring(0, 240) : message}))
        .timeout(const Duration(seconds: 15));
  } catch (_) {}
}

/// A pairing link from Home Hub's QR code (mavae://connect?server=...&code=...). Returns true if it was saved.
Future<bool> applyLink(String url) async {
  final u = Uri.tryParse(url);
  if (u == null || u.scheme != 'mavae' || u.host != 'connect') return false;
  return saveConnection(u.queryParameters['server'] ?? '', u.queryParameters['code'] ?? '');
}

Future<bool> saveConnection(String server, String code) async {
  final s = cleanServer(server);
  final c = code.trim();
  if (s.isEmpty || !c.startsWith('mvh_')) return false;
  final p = await SharedPreferences.getInstance();
  await p.setString('server', s);
  await p.setString('code', c);
  await addLog('Connected to $s (code …${c.substring(c.length - 4)})');
  return true;
}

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

bool _syncing = false;

/// A quiet sync when the app comes to the front, if the last one is over 5 minutes old.
Future<void> syncIfStale() async {
  if (_syncing) return;
  try {
    final p = await SharedPreferences.getInstance();
    if (!(p.getString('code') ?? '').startsWith('mvh_')) return;
    final last = DateTime.tryParse(p.getString('lastSync') ?? '');
    if (last != null && DateTime.now().difference(last) < const Duration(minutes: 5)) return;
    await syncNow();
  } catch (_) {}
}

Future<SyncResult> syncNow() async {
  _syncing = true;
  final SyncResult r;
  try {
    r = await _syncNow();
  } finally {
    _syncing = false;
  }
  await addLog('${r.ok ? '✅' : '⚠️'} ${r.message}');
  return r;
}

Future<SyncResult> _syncNow() async {
  final prefs = await SharedPreferences.getInstance();
  final server = cleanServer(prefs.getString('server') ?? '');
  final code = (prefs.getString('code') ?? '').trim();
  if (server.isEmpty || code.isEmpty) return const SyncResult(false, 'Not connected yet. Tap "Connect with Home Hub".');

  final health = Health();
  await health.configure();
  if (!await health.isHealthConnectAvailable()) {
    await reportProblem('health_connect', 'Health Connect is not installed or needs an update');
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
    await reportProblem('health_connect', 'Reading data failed: $e');
    return SyncResult(false, 'Health Connect would not share the data. Tap "Allow Health Connect". ($e)');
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
  for (final p in points.where((p) => p.type == HealthDataType.NUTRITION)) {
    final v = p.value;
    if (v is NutritionHealthValue) {
      final d = day(dayKey(p.dateFrom));
      if (v.carbs != null) d['_carbs'] = ((d['_carbs'] ?? 0) as num) + v.carbs!;
      if (v.fat != null) d['_fat'] = ((d['_fat'] ?? 0) as num) + v.fat!;
    }
  }

  // The extra readings, one type at a time.
  final measures = <Map<String, dynamic>>[];
  final perDay = <String, List<num>>{};   // "kind|day" -> values
  final latestAt = <String, DateTime>{};
  for (final entry in extraTypes.entries) {
    List<HealthDataPoint> rows;
    try {
      if (!health.isDataTypeAvailable(entry.key)) continue;
      rows = await health.getHealthDataFromTypes(types: [entry.key], startTime: start, endTime: now);
    } catch (_) {
      continue;   // not allowed or not on this phone: skip it
    }
    final (kind, how) = entry.value;
    for (final p in rows) {
      final key = '$kind|${dayKey(how == 'minutes' ? p.dateTo : p.dateFrom)}';
      if (how == 'minutes') {
        perDay.putIfAbsent(key, () => []).add(p.dateTo.difference(p.dateFrom).inMinutes);
        continue;
      }
      final n = numberOf(p);
      if (n == null) continue;
      final v = _toHub(kind, n);
      if (how == 'latest') {
        if (latestAt[key] == null || p.dateFrom.isAfter(latestAt[key]!)) {
          latestAt[key] = p.dateFrom;
          perDay[key] = [v];
        }
      } else {
        perDay.putIfAbsent(key, () => []).add(v);
      }
    }
  }
  final howOf = {for (final e in extraTypes.values) e.$1: e.$2};
  perDay.forEach((key, values) {
    if (values.isEmpty) return;
    final parts = key.split('|');
    final how = howOf[parts[0]] ?? 'avg';
    final total = values.reduce((a, b) => a + b);
    final value = how == 'avg' ? total / values.length : (how == 'latest' ? values.last : total);
    measures.add({'date': parts[1], 'kind': parts[0], 'value': value});
  });
  for (final d in days.values) {
    final carbs = d.remove('_carbs'), fat = d.remove('_fat');
    if (carbs != null) measures.add({'date': d['date'], 'kind': 'carbs_g', 'value': carbs});
    if (fat != null) measures.add({'date': d['date'], 'kind': 'fat_g', 'value': fat});
  }

  // Steps: Health Connect's own total, so phone + watch steps aren't counted twice.
  for (var d = start; !d.isAfter(now); d = d.add(const Duration(days: 1))) {
    final end = d.add(const Duration(days: 1));
    try {
      final steps = await health.getTotalStepsInInterval(d, end.isAfter(now) ? now : end);
      if (steps > 0) day(dayKey(d))['steps'] = steps;
    } catch (_) {}
  }

  final body = jsonEncode({'workouts': workouts, 'days': days.values.toList(), 'weights': weights.values.toList(), 'measures': measures});
  http.Response r;
  try {
    r = await http
        .post(Uri.parse('$server/api/health-sync'),
            headers: {...appHeaders(prefs), 'Authorization': 'Bearer $code', 'Content-Type': 'application/json'}, body: body)
        .timeout(const Duration(seconds: 60));
  } catch (e) {
    return SyncResult(false, "Couldn't reach Home Hub at $server ($e). Check your internet or the address.");
  }
  Map<String, dynamic> reply = {};
  try {
    reply = jsonDecode(r.body) as Map<String, dynamic>;
  } catch (_) {}
  if (r.statusCode != 200) {
    // Show Home Hub's own reason; a web page instead of JSON means something in between (sign-in, a proxy) answered.
    final why = reply['error'] ?? (r.body.trimLeft().startsWith('<') ? 'got a web page instead of Home Hub (sign-in page or proxy?)' : 'no details');
    return SyncResult(false, 'Home Hub said no (${r.statusCode}): $why');
  }
  await prefs.setString('lastSync', now.toIso8601String());
  final added = reply['workouts_added'] ?? 0;
  final msg = 'Synced ${days.length} days, ${workouts.length} workouts ($added new), ${weights.length} weigh-ins and ${measures.length} other readings for ${reply['member'] ?? 'you'}.';
  await prefs.setString('lastMessage', msg);
  return SyncResult(true, msg);
}
