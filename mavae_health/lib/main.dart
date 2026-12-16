// Mavae for Android: the family assistant on your phone, and Home Hub in your pocket.
//  - "Mavae": her Home Hub app page, wired to this phone (alarms, timers, calls,
//    texts, directions, apps, flashlight, volume, music, Do Not Disturb, find my phone,
//    and the phone's own speech recognition for the mic). Calls ring here.
//  - "Messages": your Mavae messages (/mavae/messages). "Hub": Home Hub (links to another tab's page open there).
//  - 🎙️ in the middle: the walkie-talkie (talk.dart).
//  - "Fitness": Home Hub Fitness (workouts, progress, music, TV, the treadmill and heart-rate straps over
//    this phone's Bluetooth, ble.dart) and watch sync:
//    Galaxy Watch -> Samsung Health -> Health Connect -> Home Hub Fitness.
//  - Updates: Home Hub has the latest app; Mavae offers it and installs on a yes (updates.dart).
//    Pairing needs no typing: tap "Connect with Home Hub" (uses the Home Hub sign-in in
//    the Mavae tab), or scan the QR code on the Fitness page (opens mavae://connect?...).
import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:health/health.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';
import 'package:workmanager/workmanager.dart';

import 'sync.dart';

part 'ble.dart';
part 'talk.dart';
part 'updates.dart';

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
    return true; // never pile up retries; the next run tries again
  });
}

/// Background sync runs every 15 minutes, the shortest gap Android allows for repeating work.
const syncEvery = Duration(minutes: 15);

Future<void> scheduleSync() => Workmanager().registerPeriodicTask(_task, 'sync',
    frequency: syncEvery,
    constraints: Constraints(networkType: NetworkType.connected),
    existingWorkPolicy: ExistingPeriodicWorkPolicy.update);

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Workmanager().initialize(callbackDispatcher);
  try {
    final p = await SharedPreferences.getInstance();
    if (p.getBool('hourly') ?? false) await scheduleSync(); // phones set up for hourly move to every 15 minutes
  } catch (_) {}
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

// ------------------------------------------------------------------ the app: five places along the bottom
// Mavae · Messages · 🎙️ (walkie-talkie) · Hub · Fitness. Every tab is a Home Hub page signed in the same
// way; a link to another tab's page opens in that tab (so Mavae never shows up twice).
const tMavae = 0, tMessages = 1, tHub = 2, tFitness = 3;
const _startPath = {tMavae: '/mavae/app', tMessages: '/mavae/messages', tHub: '/', tFitness: '/fitness'};

/// Which tab a Home Hub page belongs in, or null to open it where you are (sign-in, files, sub-pages).
int? tabForPath(String path) {
  if (path == '/mavae/app' || path.startsWith('/mavae/app/')) return tMavae;
  if (path == '/mavae/messages' || path == '/mavae/send') return tMessages;   // Mavae messages
  if (path == '/fitness') return tFitness;
  const stay = ['/login', '/logout', '/api/', '/static/', '/download/', '/fitness/', '/connect/', '/auth', '/member-',
    '/s/', '/p/', '/supabase', '/invite'];
  if (stay.any(path.startsWith)) return null;
  return tHub;
}

/// Tells the walkie-talkie screen when a clip arrived (it refreshes its list).
final talkTick = ValueNotifier<int>(0);

class Shell extends StatefulWidget {
  const Shell({super.key});

  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> with WidgetsBindingObserver {
  int _tab = tMavae;
  bool _watch = false;                      // Fitness tab: the watch sync page instead of the Fitness page
  int _unread = 0;
  final _views = {for (final t in _startPath.keys) t: GlobalKey<HubViewState>()};
  final _health = GlobalKey<_HealthPageState>();
  Timer? _badge;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _device.setMethodCallHandler((call) async {
      if (call.method == 'link') await _takeLink();
      if (call.method == 'call') await _takeCall();
      if (call.method == 'open') await _takeOpen();
      if (call.method == 'talk') _heard(Map<String, dynamic>.from((call.arguments as Map?) ?? {}));
      if (call.method == 'ble_found') Ble.onFound(Map<String, dynamic>.from((call.arguments as Map?) ?? {}));
      if (call.method == 'ble_event') Ble.onEvent(Map<String, dynamic>.from((call.arguments as Map?) ?? {}));
      return null;
    });
    _rememberDevice();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _takeLink();
      _takeCall();
      _takeOpen();
    });
    _badge = Timer.periodic(const Duration(minutes: 1), (_) => _countUnread());
  }

  @override
  void dispose() {
    _badge?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _takeLink();
      _takeCall();
      _takeOpen();
      _countUnread();
      Updates.check(context, quiet: true);
      syncIfStale(); // opening the app sends the latest steps straight away
    }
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
          _show(tFitness, watch: true);
        }
      }
    } catch (_) {}
  }

  // The phone rang for a Home Hub call while Mavae was closed, and the person tapped the alert
  // (or Answer): show the Mavae page; with Answer, it picks up as soon as the call shows there.
  Future<void> _takeCall() async {
    try {
      final r = Map<String, dynamic>.from((await _device.invokeMethod('run', {'action': 'take_call'}) as Map?) ?? {});
      final call = r['call'];
      if (call is! Map) return;
      _show(tMavae);
      if (call['answer'] == true) await _views[tMavae]!.currentState?.answerCall('${call['room'] ?? ''}');
    } catch (_) {}
  }

  // A tap on one of Mavae's notifications: a Home Hub page, a walkie-talkie reply, or an update.
  Future<void> _takeOpen() async {
    try {
      final r = Map<String, dynamic>.from((await _device.invokeMethod('run', {'action': 'take_open'}) as Map?) ?? {});
      final o = r['open'];
      if (o is! Map) return;
      if (o['update'] == true) {
        if (mounted) await Updates.check(context, force: true);
      } else if (o['listen'] == true) {
        _show(tMavae);
        await _views[tMavae]!.currentState?.listen();
      } else if ('${o['talk'] ?? ''}'.isNotEmpty) {
        if (mounted) await openTalk(context, to: '${o['talk']}');
      } else if ('${o['path'] ?? ''}'.startsWith('/')) {
        await go('${o['path']}');
      }
    } catch (_) {}
  }

  // Someone talked on the walkie-talkie (it's already playing).
  void _heard(Map<String, dynamic> m) {
    talkTick.value++;
    if (!mounted) return;
    final from = '${m['from'] ?? 'Someone'}';
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text('🎙️ $from is talking'),
        duration: const Duration(seconds: 6),
        action: SnackBarAction(label: 'Reply', onPressed: () => openTalk(context, to: from)),
      ));
  }

  Future<void> _countUnread() async {
    try {
      final r = Map<String, dynamic>.from(
          (await _device.invokeMethod('run', {'action': 'hub_get', 'path': '/api/mavae/inbox?count=1', 'hub': await hubAddress()}) as Map?) ?? {});
      final d = r['data'];
      final n = d is Map ? int.tryParse('${d['unread'] ?? 0}') ?? 0 : 0;
      if (mounted && n != _unread) setState(() => _unread = n);
    } catch (_) {}
  }

  void _show(int tab, {bool? watch}) {
    setState(() {
      _tab = tab;
      if (watch != null) _watch = watch;
    });
    _views[tab]?.currentState?.wake();
    if (tab == tMessages) Future<void>.delayed(const Duration(seconds: 3), _countUnread);
  }

  /// Opens a Home Hub page (a path or a full address) in the tab it belongs to.
  Future<void> go(String where) async {
    final hub = await hubAddress();
    final url = where.startsWith('/') ? '$hub$where' : where;
    final tab = tabForPath(Uri.tryParse(url)?.path ?? '/') ?? _tab;
    _show(tab, watch: tab == tFitness ? false : null);
    await _views[tab]?.currentState?.load(url);
  }

  // Connected (from the QR code or the Connect button): show watch sync and sync straight away.
  Future<void> _connected() async {
    _show(tFitness, watch: true);
    await Future<void>.delayed(const Duration(milliseconds: 300));
    await _health.currentState?.syncAfterConnect();
  }

  // "Connect with Home Hub": the Mavae tab is already signed in to Home Hub, so it makes the code.
  void _connectViaHub() {
    _show(tMavae);
    _views[tMavae]?.currentState?.load('/fitness/connect-phone');
  }

  HubView _view(int tab) => HubView(
        key: _views[tab],
        tab: tab,
        path: _startPath[tab]!,
        eager: tab == tMavae,
        onRoute: go,
        onIncomingCall: () => _show(tMavae),
        onHealthLinked: _connected,
        onSignedIn: () => Updates.check(context, quiet: true),
      );

  @override
  Widget build(BuildContext context) {
    const purple = Color(0xFF8B5CF6);
    final nav = _tab < 2 ? _tab : _tab + 1;          // the walkie-talkie sits in the middle (index 2)
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        if (_tab == tFitness && _watch) {
          setState(() => _watch = false);
          return;
        }
        if (await (_views[_tab]?.currentState?.goBack() ?? Future.value(false))) return;
        if (_tab != tMavae) {
          _show(tMavae);
          return;
        }
        SystemNavigator.pop();
      },
      child: Scaffold(
        body: SafeArea(
          child: IndexedStack(index: _tab, children: [
            _view(tMavae),
            _view(tMessages),
            _view(tHub),
            Column(children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 6),
                child: SegmentedButton<bool>(
                  segments: const [
                    ButtonSegment(value: false, icon: Icon(Icons.fitness_center), label: Text('Workouts')),
                    ButtonSegment(value: true, icon: Icon(Icons.watch), label: Text('Watch sync')),
                  ],
                  selected: {_watch},
                  showSelectedIcon: false,
                  onSelectionChanged: (s) => setState(() => _watch = s.first),
                ),
              ),
              Expanded(
                child: IndexedStack(index: _watch ? 1 : 0, children: [
                  _view(tFitness),
                  HealthPage(key: _health, onConnect: _connectViaHub),
                ]),
              ),
            ]),
          ]),
        ),
        bottomNavigationBar: NavigationBar(
          height: 70,
          backgroundColor: const Color(0xFF151029),
          selectedIndex: nav,
          labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
          onDestinationSelected: (i) {
            if (i == 2) {
              openTalk(context);
              return;
            }
            final tab = i < 2 ? i : i - 1;
            if (tab == _tab && tab != tFitness) {
              _views[tab]?.currentState?.home();        // tap the tab you're on: back to its start page
              return;
            }
            _show(tab);
          },
          destinations: [
            const NavigationDestination(icon: Icon(Icons.auto_awesome), label: 'Mavae'),
            NavigationDestination(
              icon: Badge(isLabelVisible: _unread > 0, label: Text('$_unread'), child: const Icon(Icons.chat_bubble_outline)),
              selectedIcon: Badge(isLabelVisible: _unread > 0, label: Text('$_unread'), child: const Icon(Icons.chat_bubble)),
              label: 'Messages',
            ),
            NavigationDestination(
              icon: Container(
                width: 52,
                height: 52,
                decoration: const BoxDecoration(shape: BoxShape.circle, gradient: LinearGradient(colors: [purple, Color(0xFFEC4899)])),
                child: const Icon(Icons.mic, color: Colors.white, size: 28),
              ),
              label: 'Talk',
              tooltip: 'Walkie-talkie',
            ),
            const NavigationDestination(icon: Icon(Icons.home_outlined), selectedIcon: Icon(Icons.home), label: 'Hub'),
            const NavigationDestination(icon: Icon(Icons.fitness_center), label: 'Fitness'),
          ],
        ),
      ),
    );
  }
}

// ------------------------------------------------------------------ one Home Hub page (each tab) + this phone
class HubView extends StatefulWidget {
  const HubView({super.key, required this.tab, required this.path, required this.onRoute, required this.onIncomingCall,
    required this.onHealthLinked, required this.onSignedIn, this.eager = false});

  final int tab;
  final String path;
  final bool eager;                                    // the Mavae tab opens straight away (it answers calls)
  final Future<void> Function(String url) onRoute;
  final VoidCallback onIncomingCall;
  final Future<void> Function() onHealthLinked;
  final VoidCallback onSignedIn;

  @override
  State<HubView> createState() => HubViewState();
}

class HubViewState extends State<HubView> {
  WebViewController? _web;
  String _host = '';
  String _hub = '';
  String _here = '';                                   // the page's path now
  bool _loading = true;
  bool _afterLogin = false;
  bool _signedIn = false;

  @override
  void initState() {
    super.initState();
    if (widget.eager) _open();
  }

  /// The tab was shown: open its page the first time.
  void wake() {
    if (_web == null) _open();
  }

  bool _opening = false;
  Future<void> _open({String? first}) async {
    if (_web != null || _opening) return;
    _opening = true;
    final hub = await hubAddress();
    _hub = hub;
    _host = Uri.parse(hub).host;
    // Calls need the microphone and camera: Android allows them for the app first, then the page gets them.
    final c = WebViewController(
      onPermissionRequest: (request) async {
        final camera = request.types.contains(WebViewPermissionResourceType.camera);
        final mic = request.types.contains(WebViewPermissionResourceType.microphone);
        if (!camera && !mic) {
          await request.deny();
          return;
        }
        try {
          final r = Map<String, dynamic>.from(
              (await _device.invokeMethod('run', {'action': 'media_access', 'camera': camera, 'mic': mic}) as Map?) ?? {});
          if ((!camera || r['camera'] == true) && (!mic || r['mic'] == true)) {
            await request.grant();
            return;
          }
        } catch (_) {}
        await request.deny();
      },
    );
    // Home Hub knows it's inside the app (no second Mavae bubble; only the Mavae tab rings for calls).
    try {
      final ua = await c.getUserAgent();
      final v = Map<String, dynamic>.from((await _device.invokeMethod('run', {'action': 'app_version'}) as Map?) ?? {});
      await c.setUserAgent('${ua ?? ''} MavaeApp/${v['version'] ?? '1'}'.trim());
    } catch (_) {}
    c
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(_bg)
      ..addJavaScriptChannel('MavaeAndroid', onMessageReceived: (m) => _fromPage(m.message))
      ..setNavigationDelegate(NavigationDelegate(
        onPageStarted: (url) => _here = Uri.tryParse(url)?.path ?? '',
        onPageFinished: _finished,
        onNavigationRequest: _navigate,
      ))
      ..loadRequest(Uri.parse(first ?? '$hub${widget.path}'));
    final p = c.platform;
    if (p is AndroidWebViewController) {
      await p.setMediaPlaybackRequiresUserGesture(false); // she speaks, workout music and videos play
    }
    _opening = false;
    if (mounted) setState(() => _web = c);
  }

  NavigationDecision _navigate(NavigationRequest req) {
    final u = Uri.tryParse(req.url);
    if (u == null || u.scheme == 'about' || u.scheme == 'data' || u.scheme == 'blob' || u.scheme == 'javascript') {
      return NavigationDecision.navigate;
    }
    if (u.host != _host) {
      if (!req.isMainFrame) return NavigationDecision.navigate;            // videos and maps inside a page
      _device.invokeMethod('run', {'action': 'open_url', 'url': req.url}); // other sites open in their own app
      return NavigationDecision.prevent;
    }
    if (!req.isMainFrame) return NavigationDecision.navigate;
    if (_here.startsWith('/login')) {                                       // signing in: finish here first
      _afterLogin = true;
      return NavigationDecision.navigate;
    }
    final tab = tabForPath(u.path);
    if (tab == null || tab == widget.tab) return NavigationDecision.navigate;
    widget.onRoute(req.url);                                                // that page lives in another tab
    return NavigationDecision.prevent;
  }

  void _finished(String url) {
    if (mounted) setState(() => _loading = false);
    final path = Uri.tryParse(url)?.path ?? '';
    _here = path;
    if (path.startsWith('/login')) return;
    if (_afterLogin) {
      _afterLogin = false;
      final tab = tabForPath(path);
      if (tab != null && tab != widget.tab) {                               // signed in: back to this tab's page
        load('$_hub${widget.path}');
        return;
      }
    }
    if (!_signedIn) {
      _signedIn = true;
      widget.onSignedIn();
    }
    if (widget.tab == tMavae) {
      _watchCalls();
      // A call rings on the Mavae page: bring it to the front from any tab.
      _web?.runJavaScript("if(!window.__mavaeIncoming){window.__mavaeIncoming=1;document.addEventListener('familycall:incoming',"
          "function(){try{MavaeAndroid.postMessage(JSON.stringify({id:'incoming',action:'incoming_call'}))}catch(e){}});}");
    }
  }

  Future<void> load(String url) async {
    if (_web == null) {
      if (_opening) await Future<void>.delayed(const Duration(milliseconds: 600));
      if (_web == null) {
        await _open(first: url.startsWith('/') ? '${await hubAddress()}$url' : url);
        return;
      }
    }
    if (mounted) setState(() => _loading = true);
    await _web?.loadRequest(Uri.parse(url.startsWith('/') ? '${_hub.isEmpty ? await hubAddress() : _hub}$url' : url));
  }

  /// Back to this tab's own page (tapping the tab you're already on).
  Future<void> home() async => load('${_hub.isEmpty ? await hubAddress() : _hub}${widget.path}');

  /// Answer a call the phone rang for: the page picks up once the call shows there (it may still be loading).
  /// The side key (Mavae as the phone's assistant): open her page if needed and start listening.
  Future<void> listen() async {
    if (_web == null) {
      await load('/mavae/app?listen=1');
      return;
    }
    const js = 'window.MavaeListenNow ? (window.MavaeListenNow(), "ok") : "wait"';
    for (var i = 0; i < 30; i++) {
      try {
        final r = await _web?.runJavaScriptReturningResult(js);
        if ('$r'.contains('ok')) return;
      } catch (_) {}
      await Future<void>.delayed(const Duration(milliseconds: 300));
    }
    await load('/mavae/app?listen=1');
  }

  Future<void> answerCall(String room) async {
    if (room.isEmpty) return;
    final js = 'window.FamilyCall && window.FamilyCall.me ? (window.FamilyCall.answerWhenRinging(${jsonEncode(room)}), "ok") : "wait"';
    for (var i = 0; i < 40; i++) {
      try {
        final r = await _web?.runJavaScriptReturningResult(js);
        if ('$r'.contains('ok')) return;
      } catch (_) {}
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }
  }

  // Ring this phone for calls, walkie-talkie and Home Hub notices even when Mavae is closed (a small
  // "Ready for calls" notification stays in the shade). The first time, offer the settings that make it reliable.
  bool _watching = false;
  Future<void> _watchCalls() async {
    if (_watching) return;
    _watching = true;
    try {
      final r = Map<String, dynamic>.from((await _device.invokeMethod('run', {'action': 'calls_watch', 'on': true, 'hub': _hub})) as Map? ?? {});
      final p = await SharedPreferences.getInstance();
      if (p.getBool('callsSetupShown') ?? false) return;
      if (r['battery_ok'] == true && r['full_screen'] != false) return;
      await p.setBool('callsSetupShown', true);
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Ring this phone for calls'),
          content: const Text('So family calls, walkie-talkie and messages reach you even when Mavae is closed:\n\n'
              '• Battery: choose "Allow" (or "Unrestricted") so Android doesn\'t pause Mavae.\n'
              '• Full-screen alerts: turn it on so a call shows over the lock screen.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Later')),
            if (r['full_screen'] == false)
              TextButton(
                  onPressed: () => _device.invokeMethod('run', {'action': 'calls_settings', 'which': 'full_screen'}),
                  child: const Text('Full-screen alerts')),
            if (r['battery_ok'] != true)
              FilledButton(
                  onPressed: () => _device.invokeMethod('run', {'action': 'calls_settings', 'which': 'battery'}),
                  child: const Text('Battery')),
          ],
        ),
      );
    } catch (_) {}
  }

  // The page asked the phone to do something: {id, action, ...}
  Future<void> _fromPage(String raw) async {
    Map<String, dynamic> req;
    try {
      req = jsonDecode(raw) as Map<String, dynamic>;
    } catch (_) {
      return;
    }
    if ('${req['action']}'.startsWith('ble_')) {          // Bluetooth for the treadmill / heart-rate strap
      Map<String, dynamic> r;
      try {
        r = await Ble.step(this, req);
      } catch (e) {
        r = {'ok': false, 'message': '$e'};
      }
      await _web?.runJavaScript('window.__mavaeBle && window.__mavaeBle.reply(${jsonEncode(req['id'])}, ${jsonEncode(r)})');
      return;
    }
    if (req['action'] == 'incoming_call' || req['action'] == 'show_mavae') {   // a call, or "Hey Mavae"
      widget.onIncomingCall();
      return;
    }
    if (req['action'] == 'health_link') {
      // Home Hub's connect page made a sync code for whoever is signed in here.
      final ok = await saveConnection('${req['server'] ?? ''}', '${req['code'] ?? ''}');
      if (ok) {
        await widget.onHealthLinked();
        await load('${_hub.isEmpty ? await hubAddress() : _hub}${widget.path}');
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
          ? 'Health Connect is allowed${background ? ', including syncing in the background' : ' (allow "access in background" too for background syncing)'}. In Samsung Health, turn on Settings → Health Connect so your watch data flows in.'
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
      await scheduleSync();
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
            title: const Text('Sync every 15 minutes'),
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
