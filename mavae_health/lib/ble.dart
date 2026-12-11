part of 'main.dart';

// ------------------------------------------------------------------ Bluetooth for Home Hub pages
// Home Hub's static/js/mavae_ble.js gives the page navigator.bluetooth; each step comes here through the
// MavaeAndroid channel and goes to the phone's Bluetooth (android_src/BleBridge.kt). Choosing a device
// is this app's picker (Chrome shows its own). The treadmill and heart-rate straps then work in the app.
class Ble {
  static final found = ValueNotifier<List<Map<String, dynamic>>>(const []);
  static final _owners = <String, HubViewState>{};      // device -> the page that connected it

  /// From the phone: a device seen while the picker is open.
  static void onFound(Map<String, dynamic> d) {
    final id = '${d['id'] ?? ''}';
    if (id.isEmpty) return;
    final list = [...found.value.where((x) => x['id'] != id), d]
      ..sort((a, b) => ((b['rssi'] as num?) ?? -999).compareTo((a['rssi'] as num?) ?? -999));
    found.value = list;
  }

  /// From the phone: notifications and disconnects go to the page that owns the device.
  static void onEvent(Map<String, dynamic> e) {
    final owner = _owners[e['id']];
    owner?._web?.runJavaScript('window.__mavaeBle && window.__mavaeBle.event(${jsonEncode(e)})');
    if (e['type'] == 'disconnected') _owners.remove(e['id']);
  }

  /// One step from the page. Returns what goes back to it.
  static Future<Map<String, dynamic>> step(HubViewState page, Map<String, dynamic> req) async {
    final action = '${req['action']}';
    if (action == 'ble_request') return _pick(page, req);
    final r = Map<String, dynamic>.from((await _device.invokeMethod('run', req) as Map?) ?? {'ok': false});
    if (action == 'ble_connect' && r['ok'] == true) _owners['${req['device']}'] = page;
    return r;
  }

  static Future<Map<String, dynamic>> _pick(HubViewState page, Map<String, dynamic> req) async {
    const none = {'ok': false, 'error': 'NotFoundError', 'message': 'No device was picked.'};
    final perm = Map<String, dynamic>.from((await _device.invokeMethod('run', {'action': 'ble_perms'}) as Map?) ?? {});
    if (perm['ok'] != true) return {...none, 'error': 'SecurityError', 'message': perm['message'] ?? 'Allow Nearby devices for Mavae.'};
    found.value = const [];
    final scan = Map<String, dynamic>.from((await _device.invokeMethod('run',
        {'action': 'ble_scan', 'filters': req['filters'] ?? const [], 'acceptAll': req['acceptAll'] == true}) as Map?) ?? {});
    if (scan['ok'] != true) return {...none, 'message': scan['message'] ?? 'Bluetooth scan didn\'t start.'};
    if (!page.mounted) return none;
    final hr = jsonEncode(req['filters'] ?? '').contains('0000180d');
    final picked = await showDialog<Map<String, dynamic>>(
      context: page.context,
      builder: (ctx) => AlertDialog(
        icon: const Icon(Icons.bluetooth_searching, color: Color(0xFF22D3EE), size: 36),
        title: Text(hr ? 'Pick your heart-rate strap' : 'Pick your treadmill'),
        content: SizedBox(
          width: 360,
          height: 280,
          child: ValueListenableBuilder<List<Map<String, dynamic>>>(
            valueListenable: found,
            builder: (_, list, __) => list.isEmpty
                ? Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                    const CircularProgressIndicator(),
                    const SizedBox(height: 16),
                    Text(hr ? 'Looking… put the strap on (it wakes up when it touches skin).' : 'Looking… make sure the treadmill console is on.',
                        textAlign: TextAlign.center),
                  ])
                : ListView(children: [
                    for (final d in list)
                      ListTile(
                        leading: Icon(hr ? Icons.favorite : Icons.directions_run),
                        title: Text('${d['name']}'.isEmpty ? 'Unnamed device' : '${d['name']}'),
                        subtitle: Text('${d['id']} · signal ${d['rssi']}'),
                        onTap: () => Navigator.pop(ctx, d),
                      ),
                  ]),
          ),
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel'))],
      ),
    );
    await _device.invokeMethod('run', {'action': 'ble_scan_stop'});
    if (picked == null) return none;
    return {'ok': true, 'device': picked['id'], 'name': picked['name'] ?? ''};
  }
}
