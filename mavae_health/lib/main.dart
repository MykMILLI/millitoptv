// Mavae for Android: the family assistant on your phone.
//  - "Mavae" tab: her Home Hub app page, wired to this phone (alarms, timers, calls,
//    texts, directions, apps, flashlight, volume, music, Do Not Disturb, find my phone,
//    and the phone's own speech recognition for the mic).
//  - "Health" tab: Galaxy Watch -> Samsung Health -> Health Connect -> Home Hub Fitness.
//    Pairing needs no typing: tap "Connect with Home Hub" (uses the Home Hub sign-in in
//    the Mavae tab), or scan the QR code on the Fitness page (opens mavae://connect?...).
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:health/health.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';
import 'package:workmanager/workmanager.dart';

import 'sync.dart';

const _task = 'mavae-health-hourly';
const _device = MethodChannel('mavae/device');
const _bg = Color(0xFF0B0716);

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
  runApp(const MavaeApp());
}

Future<String> hubAddress() async {
  final p = await SharedPreferences.getInstance();
  final s = cleanServer(p.getString('server') ?? '');
  return s.isEmpty ? 'https://hub.millitop.net' : s;
}

class MavaeApp extends StatelessWidget {
  const MavaeApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Mavae',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        brightness: Brightness.dark,
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF8B5CF6), brightness: Brightness.dark),
        scaffoldBackgroundColor: _bg,
        useMaterial3: true,
      ),
      home: const Shell(),
    );
  }
}

class Shell extends StatefulWidget {
  const Shell({super.key});

  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> with WidgetsBindingObserver {
  int _tab = 0;
  final _mavae = GlobalKey<_MavaePageState>();
  final _health = GlobalKey<_HealthPageState>();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _device.setMethodCallHandler((call) async {
      if (call.method == 'link') await _takeLink();
      return null;
    });
    _rememberDevice();
    WidgetsBinding.instance.addPostFrameCallback((_) => _takeLink());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _takeLink();
  }

  // The phone's name goes with each sync, so Home Hub's sync history says which phone it was.
  Future<void> _rememberDevice() async {
    try {
      final r = Map<String, dynamic>.from((await _device.invokeMethod('run', {'action': 'device_info'}) as Map?) ?? {});
      final p = await SharedPreferences.getInstance();
      await p.setString('device', '${r['model'] ?? 'Android'} (Android ${r['android'] ?? '?'})');
    } catch (_) {}
  }

  // A scanned pairing QR code opened the app with mavae://connect?server=...&code=...
  Future<void> _takeLink() async {
    try {
      final r = Map<String, dynamic>.from((await _device.invokeMethod('run', {'action': 'take_link'}) as Map?) ?? {});
      final url = r['url'];
      if (url is String && url.isNotEmpty) {
        if (await applyLink(url)) {
          await _connected();
        } else {
          await addLog('⚠️ The pairing link was incomplete: make a new QR code in Home Hub.');
          _health.currentState?.reload();
          setState(() => _tab = 1);
        }
      }
    } catch (_) {}
  }

  // Connected (from the QR code or the Connect button): show Health and sync straight away.
  Future<void> _connected() async {
    setState(() => _tab = 1);
    await Future<void>.delayed(const Duration(milliseconds: 300));
    await _health.currentState?.syncAfterConnect();
  }

  // "Connect with Home Hub": the Mavae tab is already signed in to Home Hub, so it makes the code.
  void _connectViaHub() {
    setState(() => _tab = 0);
    _mavae.currentState?.openPath('/fitness/connect-phone');
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        if (_tab == 0 && await (_mavae.currentState?.goBack() ?? Future.value(false))) return;
        if (_tab != 0) {
          setState(() => _tab = 0);
          return;
        }
        SystemNavigator.pop();
      },
      child: Scaffold(
        body: SafeArea(
          child: IndexedStack(index: _tab, children: [
            MavaePage(key: _mavae, onHealthLinked: _connected),
            HealthPage(key: _health, onConnect: _connectViaHub),
          ]),
        ),
        bottomNavigationBar: NavigationBar(
          height: 64,
          backgroundColor: const Color(0xFF151029),
          selectedIndex: _tab,
          onDestinationSelected: (i) => setState(() => _tab = i),
          destinations: const [
            NavigationDestination(icon: Icon(Icons.auto_awesome), label: 'Mavae'),
            NavigationDestination(icon: Icon(Icons.favorite), label: 'Health'),
          ],
        ),
      ),
    );
  }
}

// ------------------------------------------------------------------ Mavae (her app page + this phone)
class MavaePage extends StatefulWidget {
  const MavaePage({super.key, required this.onHealthLinked});

  final Future<void> Function() onHealthLinked;

  @override
  State<MavaePage> createState() => _MavaePageState();
}

class _MavaePageState extends State<MavaePage> {
  WebViewController? _web;
  String _host = '';
  String _hub = '';
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _open();
  }

  Future<void> _open() async {
    final hub = await hubAddress();
    _hub = hub;
    _host = Uri.parse(hub).host;
    // The page keeps the microphone open during a conversation so you can talk over her.
    final c = WebViewController(
      onPermissionRequest: (request) {
        if (request.types.contains(WebViewPermissionResourceType.microphone)) {
          request.grant();
        } else {
          request.deny();
        }
      },
    )
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(_bg)
      ..addJavaScriptChannel('MavaeAndroid', onMessageReceived: (m) => _fromPage(m.message))
      ..setNavigationDelegate(NavigationDelegate(
        onPageFinished: (_) => setState(() => _loading = false),
        onNavigationRequest: (req) {
          final u = Uri.tryParse(req.url);
          if (u == null || u.host == _host || u.scheme == 'about' || u.scheme == 'data' || u.scheme == 'blob') {
            return NavigationDecision.navigate;
          }
          _device.invokeMethod('run', {'action': 'open_url', 'url': req.url}); // other sites open in their own app
          return NavigationDecision.prevent;
        },
      ))
      ..loadRequest(Uri.parse('$hub/mavae/app'));
    final p = c.platform;
    if (p is AndroidWebViewController) {
      await p.setMediaPlaybackRequiresUserGesture(false); // she can speak her answers
    }
    setState(() => _web = c);
  }

  /// Opens a Home Hub page in this tab (signing in first if needed).
  Future<void> openPath(String path) async {
    final hub = _hub.isEmpty ? await hubAddress() : _hub;
    setState(() => _loading = true);
    await _web?.loadRequest(Uri.parse('$hub$path'));
  }

  // The page asked the phone to do something: {id, action, ...}
  Future<void> _fromPage(String raw) async {
    Map<String, dynamic> req;
    try {
      req = jsonDecode(raw) as Map<String, dynamic>;
    } catch (_) {
      return;
    }
    if (req['action'] == 'health_link') {
      // Home Hub's connect page made a sync code for whoever is signed in here.
      final ok = await saveConnection('${req['server'] ?? ''}', '${req['code'] ?? ''}');
      if (ok) {
        await widget.onHealthLinked();
        await _web?.loadRequest(Uri.parse('${_hub.isEmpty ? await hubAddress() : _hub}/mavae/app'));
      } else {
        await addLog('⚠️ Home Hub sent an incomplete sync code.');
      }
      return;
    }
    Map<String, dynamic> result;
    try {
      final r = await _device.invokeMethod('run', req);
      result = Map<String, dynamic>.from((r as Map?) ?? {'ok': false});
    } catch (e) {
      result = {'ok': false, 'message': '$e'};
    }
    await _web?.runJavaScript('window.__mavaeAndroidReply && window.__mavaeAndroidReply(${jsonEncode(req['id'])}, ${jsonEncode(result)})');
  }

  Future<bool> goBack() async {
    final c = _web;
    if (c != null && await c.canGoBack()) {
      await c.goBack();
      return true;
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final c = _web;
    return Stack(children: [
      if (c != null) WebViewWidget(controller: c),
      if (_loading) const Center(child: CircularProgressIndicator()),
    ]);
  }
}

// ------------------------------------------------------------------ Health (Galaxy Watch sync)
class HealthPage extends StatefulWidget {
  const HealthPage({super.key, required this.onConnect});

  final VoidCallback onConnect;

  @override
  State<HealthPage> createState() => _HealthPageState();
}

class _HealthPageState extends State<HealthPage> {
  final _server = TextEditingController();
  final _code = TextEditingController();
  bool _hourly = false;
  bool _busy = false;
  bool _connected = false;
  String _status = '';
  String _last = '';
  List<String> _log = const [];

  @override
  void initState() {
    super.initState();
    reload();
  }

  Future<void> reload() async {
    final p = await SharedPreferences.getInstance();
    if (!mounted) return;
    setState(() {
      _server.text = p.getString('server') ?? 'https://hub.millitop.net';
      _code.text = p.getString('code') ?? '';
      _connected = (p.getString('code') ?? '').startsWith('mvh_');
      _hourly = p.getBool('hourly') ?? false;
      _last = p.getString('lastMessage') ?? '';
      final when = DateTime.tryParse(p.getString('lastSync') ?? '');
      if (when != null) _last = '$_last\nLast sync: ${TimeOfDay.fromDateTime(when).format(context)} on ${when.month}/${when.day}';
      _log = p.getStringList('log') ?? const [];
    });
  }

  /// Called right after pairing: ask for Health Connect if needed, sync, and turn on hourly syncing.
  Future<void> syncAfterConnect() async {
    await reload();
    setState(() => _status = '✅ Connected to Home Hub. Checking Health Connect…');
    await _allow(quiet: true);
    await _sync();
    if (_status.startsWith('✅') && !_hourly) await _setHourly(true);
  }

  Future<void> _saveTyped() async {
    final ok = await saveConnection(_server.text, _code.text);
    if (!ok) {
      setState(() => _status = '⚠️ That code doesn\'t look right: it starts with mvh_. Easier: tap "Connect with Home Hub".');
      return;
    }
    await syncAfterConnect();
  }

  Future<void> _allow({bool quiet = false}) async {
    setState(() => _busy = true);
    try {
      final health = Health();
      await health.configure();
      if (!await health.isHealthConnectAvailable()) {
        setState(() => _status = 'Health Connect is needed. Opening the Play Store…');
        await reportProblem('health_connect', 'Health Connect missing; opened the Play Store');
        await health.installHealthConnect();
        return;
      }
      final types = await availableTypes(health);   // watch, scale and vitals this phone can read
      final has = await health.hasPermissions(types, permissions: types.map((_) => HealthDataAccess.READ).toList()) ?? false;
      if (has && quiet) return;
      final ok = await health.requestAuthorization(types, permissions: types.map((_) => HealthDataAccess.READ).toList());
      var background = false;
      try {
        background = await health.requestHealthDataInBackgroundAuthorization();
      } catch (_) {}
      if (!ok) await reportProblem('health_connect', 'Not all Health Connect permissions were allowed');
      await addLog(ok ? 'Health Connect allowed${background ? ' (with background)' : ''}' : '⚠️ Health Connect: some permissions not allowed');
      setState(() => _status = ok
          ? 'Health Connect is allowed${background ? ', including hourly syncing in the background' : ' (allow "access in background" too for hourly syncing)'}. In Samsung Health, turn on Settings → Health Connect so your watch data flows in.'
          : 'Some permissions were not allowed. Tap "Allow Health Connect" and allow them all.');
    } catch (e) {
      await reportProblem('health_connect', 'Asking for permission failed: $e');
      await addLog('⚠️ Could not ask Health Connect: $e');
      setState(() => _status = 'Could not ask Health Connect: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
      await reload();
    }
  }

  Future<void> _sync() async {
    setState(() {
      _busy = true;
      _status = 'Syncing…';
    });
    final r = await syncNow();
    if (!mounted) return;
    setState(() {
      _busy = false;
      _status = r.ok ? '✅ ${r.message}' : '⚠️ ${r.message}';
    });
    await reload();
  }

  Future<void> _setHourly(bool on) async {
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
    if (mounted) setState(() => _hourly = on);
  }

  @override
  Widget build(BuildContext context) {
    const lime = Color(0xFFA3E635);
    return ListView(padding: const EdgeInsets.all(20), children: [
      const Text('Galaxy Watch → Home Hub', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w900)),
      const SizedBox(height: 6),
      const Text('Your workouts, steps, calories, heart rate, sleep and weight go to your Fitness page, where Coach Mavae can use them.',
          style: TextStyle(color: Colors.white70)),
      const SizedBox(height: 18),
      Card(
        child: ListTile(
          leading: Icon(_connected ? Icons.check_circle : Icons.link_off, color: _connected ? lime : Colors.orangeAccent),
          title: Text(_connected ? 'Connected to Home Hub' : 'Not connected yet'),
          subtitle: Text(_connected
              ? _server.text
              : 'Tap below. You sign in to Home Hub once and it connects itself. Or scan the QR code on Fitness → ⚙️ Connect.'),
        ),
      ),
      const SizedBox(height: 12),
      _connected
          ? OutlinedButton.icon(onPressed: _busy ? null : widget.onConnect, icon: const Icon(Icons.link), label: const Text('Connect again'))
          : FilledButton.icon(
              style: FilledButton.styleFrom(backgroundColor: lime, foregroundColor: Colors.black, minimumSize: const Size.fromHeight(52)),
              onPressed: _busy ? null : widget.onConnect,
              icon: const Icon(Icons.link),
              label: const Text('Connect with Home Hub')),
      const SizedBox(height: 10),
      FilledButton.tonalIcon(onPressed: _busy ? null : () => _allow(), icon: const Icon(Icons.favorite), label: const Text('Allow Health Connect')),
      const SizedBox(height: 10),
      if (_connected)
        FilledButton.icon(
            style: FilledButton.styleFrom(backgroundColor: lime, foregroundColor: Colors.black),
            onPressed: _busy ? null : _sync,
            icon: const Icon(Icons.sync),
            label: const Text('Sync now')),
      if (_connected)
        SwitchListTile(
            value: _hourly,
            onChanged: _busy ? null : _setHourly,
            title: const Text('Sync every hour'),
            subtitle: const Text('Keeps your Fitness page up to date')),
      if (_status.isNotEmpty) Card(child: Padding(padding: const EdgeInsets.all(14), child: Text(_status))),
      if (_last.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 8), child: Text(_last, style: const TextStyle(color: Colors.white60))),
      const SizedBox(height: 12),
      ExpansionTile(
        title: const Text('Sync log'),
        subtitle: const Text('What happened on this phone. Home Hub keeps its own log too.'),
        children: [
          if (_log.isEmpty) const Padding(padding: EdgeInsets.all(12), child: Text('Nothing yet.', style: TextStyle(color: Colors.white60))),
          for (final line in _log)
            Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                child: Align(alignment: Alignment.centerLeft, child: Text(line, style: const TextStyle(fontSize: 13, color: Colors.white70)))),
        ],
      ),
      ExpansionTile(
        title: const Text('Type the address and code instead'),
        children: [
          TextField(controller: _server, decoration: const InputDecoration(labelText: 'Home Hub address', border: OutlineInputBorder())),
          const SizedBox(height: 12),
          TextField(controller: _code, decoration: const InputDecoration(labelText: 'Sync code (starts with mvh_)', border: OutlineInputBorder())),
          const SizedBox(height: 10),
          Align(alignment: Alignment.centerRight, child: TextButton(onPressed: _busy ? null : _saveTyped, child: const Text('Save and sync'))),
          const SizedBox(height: 8),
        ],
      ),
      const Padding(padding: EdgeInsets.only(top: 10), child: Text('Mavae $appVersion', style: TextStyle(color: Colors.white38, fontSize: 12))),
    ]);
  }
}
