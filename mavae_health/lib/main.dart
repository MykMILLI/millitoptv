// Mavae Health: Galaxy Watch -> Samsung Health -> Health Connect -> Home Hub.
import 'package:flutter/material.dart';
import 'package:health/health.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:workmanager/workmanager.dart';

import 'sync.dart';

const _task = 'mavae-health-hourly';

@pragma('vm:entry-point')
void callbackDispatcher() {
  Workmanager().executeTask((task, input) async {
    WidgetsFlutterBinding.ensureInitialized();
    try {
      await syncNow();
    } catch (_) {}
    return true; // never pile up retries; the next hour tries again
  });
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Workmanager().initialize(callbackDispatcher);
  runApp(const MavaeHealthApp());
}

class MavaeHealthApp extends StatelessWidget {
  const MavaeHealthApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Mavae Health',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        brightness: Brightness.dark,
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF8B5CF6), brightness: Brightness.dark),
        scaffoldBackgroundColor: const Color(0xFF0C0F1A),
        useMaterial3: true,
      ),
      home: const HomePage(),
    );
  }
}

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  final _server = TextEditingController();
  final _code = TextEditingController();
  bool _hourly = false;
  bool _busy = false;
  String _status = '';
  String _last = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final p = await SharedPreferences.getInstance();
    setState(() {
      _server.text = p.getString('server') ?? 'https://hub.millitop.net';
      _code.text = p.getString('code') ?? '';
      _hourly = p.getBool('hourly') ?? false;
      _last = p.getString('lastMessage') ?? '';
      final when = DateTime.tryParse(p.getString('lastSync') ?? '');
      if (when != null) _last = '$_last\nLast sync: ${TimeOfDay.fromDateTime(when).format(context)} on ${when.month}/${when.day}';
    });
  }

  Future<void> _save() async {
    final p = await SharedPreferences.getInstance();
    await p.setString('server', cleanServer(_server.text));
    await p.setString('code', _code.text.trim());
  }

  Future<void> _allow() async {
    setState(() => _busy = true);
    try {
      final health = Health();
      await health.configure();
      if (!await health.isHealthConnectAvailable()) {
        setState(() => _status = 'Health Connect is needed. Opening the Play Store…');
        await health.installHealthConnect();
        return;
      }
      final ok = await health.requestAuthorization(healthTypes, permissions: healthTypes.map((_) => HealthDataAccess.READ).toList());
      var background = false;
      try {
        background = await health.requestHealthDataInBackgroundAuthorization();
      } catch (_) {}
      setState(() => _status = ok
          ? 'Health Connect is allowed${background ? ', including hourly syncing in the background' : ' (allow "access in background" too for hourly syncing)'}. In Samsung Health, turn on Settings → Health Connect so your watch data flows in.'
          : 'Some permissions were not allowed. Tap again and allow them all.');
    } catch (e) {
      setState(() => _status = 'Could not ask Health Connect: $e');
    } finally {
      setState(() => _busy = false);
    }
  }

  Future<void> _sync() async {
    await _save();
    setState(() {
      _busy = true;
      _status = 'Syncing…';
    });
    final r = await syncNow();
    setState(() {
      _busy = false;
      _status = r.ok ? '✅ ${r.message}' : '⚠️ ${r.message}';
    });
    if (r.ok) _load();
  }

  Future<void> _setHourly(bool on) async {
    await _save();
    final p = await SharedPreferences.getInstance();
    await p.setBool('hourly', on);
    if (on) {
      await Workmanager().registerPeriodicTask(_task, 'sync',
          frequency: const Duration(hours: 1),
          constraints: Constraints(networkType: NetworkType.connected),
          existingWorkPolicy: ExistingPeriodicWorkPolicy.update);
    } else {
      await Workmanager().cancelByUniqueName(_task);
    }
    setState(() => _hourly = on);
  }

  @override
  Widget build(BuildContext context) {
    const lime = Color(0xFFA3E635);
    return Scaffold(
      appBar: AppBar(title: const Text('Mavae Health'), backgroundColor: Colors.transparent),
      body: ListView(padding: const EdgeInsets.all(20), children: [
        const Text('Galaxy Watch → Home Hub', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w900)),
        const SizedBox(height: 6),
        const Text('Your workouts, steps, calories, heart rate, sleep and weight go to your Fitness page, where Coach Mavae can use them.',
            style: TextStyle(color: Colors.white70)),
        const SizedBox(height: 22),
        TextField(controller: _server, decoration: const InputDecoration(labelText: 'Home Hub address', border: OutlineInputBorder())),
        const SizedBox(height: 12),
        TextField(
            controller: _code,
            decoration: const InputDecoration(
                labelText: 'Sync code', helperText: 'Home Hub → Fitness → ⚙️ Connect → Make a sync code', border: OutlineInputBorder())),
        const SizedBox(height: 18),
        FilledButton.tonalIcon(onPressed: _busy ? null : _allow, icon: const Icon(Icons.favorite), label: const Text('Allow Health Connect')),
        const SizedBox(height: 10),
        FilledButton.icon(
            style: FilledButton.styleFrom(backgroundColor: lime, foregroundColor: Colors.black),
            onPressed: _busy ? null : _sync,
            icon: const Icon(Icons.sync),
            label: const Text('Sync now')),
        const SizedBox(height: 8),
        SwitchListTile(
            value: _hourly,
            onChanged: _busy ? null : _setHourly,
            title: const Text('Sync every hour'),
            subtitle: const Text('Keeps your Fitness page up to date')),
        if (_status.isNotEmpty) Card(child: Padding(padding: const EdgeInsets.all(14), child: Text(_status))),
        if (_last.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 8), child: Text(_last, style: const TextStyle(color: Colors.white60))),
      ]),
    );
  }
}
