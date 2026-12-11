part of 'main.dart';

// ------------------------------------------------------------------ updates
// tools/build-mavae-health.ps1 puts each new build on Home Hub with its version. The app checks when it
// opens (and when it comes back, at most every few hours); Mavae tells you, and on a yes she downloads it,
// checks it's exactly the build on Home Hub, and Android asks you to confirm the install.
class Updates {
  static DateTime? _last;
  static bool _busy = false;
  static int _offered = 0;                       // the build we already asked about (don't nag every time)

  static Future<void> check(BuildContext context, {bool quiet = false, bool force = false}) async {
    if (_busy) return;
    if (!force && _last != null && DateTime.now().difference(_last!) < const Duration(hours: 4)) return;
    _busy = true;
    try {
      _last = DateTime.now();
      final r = Map<String, dynamic>.from(
          (await _device.invokeMethod('run', {'action': 'update_check', 'hub': await hubAddress()}) as Map?) ?? {});
      final build = (r['build'] as num?)?.toInt() ?? 0;
      if (r['available'] != true) {
        if (force && context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('You have the newest Mavae (${r['current'] ?? ''}).')));
        }
        return;
      }
      if (quiet && build == _offered) return;
      _offered = build;
      if (!context.mounted) return;
      _device.invokeMethod('run', {'action': 'speak', 'text': 'I have an update. Want me to install it?'});
      final yes = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          icon: const Icon(Icons.system_update, color: Color(0xFF8B5CF6), size: 40),
          title: const Text('Mavae has an update'),
          content: Text('Version ${r['version'] ?? ''} is ready (you have ${r['current'] ?? ''}).'
              '${'${r['notes'] ?? ''}'.isNotEmpty ? '\n\n${r['notes']}' : ''}\n\n'
              'I\'ll download it (${r['size_mb'] ?? '?'} MB) and Android will ask you to confirm.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Later')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Update now')),
          ],
        ),
      );
      if (yes != true || !context.mounted) return;
      showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => const AlertDialog(
          content: Row(children: [CircularProgressIndicator(), SizedBox(width: 18), Expanded(child: Text('Downloading the update…'))]),
        ),
      );
      Map<String, dynamic> out;
      try {
        out = Map<String, dynamic>.from((await _device.invokeMethod('run', {'action': 'update_install', 'hub': await hubAddress()}) as Map?) ?? {});
      } catch (e) {
        out = {'ok': false, 'message': '$e'};
      }
      if (context.mounted) Navigator.of(context, rootNavigator: true).pop();
      if (out['needs_permission'] == true) _offered = 0;     // ask again when they come back from Settings
      if (context.mounted && '${out['message'] ?? ''}'.isNotEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('${out['message']}'), duration: const Duration(seconds: 6)));
      }
    } catch (_) {
      // Home Hub unreachable or not signed in yet: try again next time
    } finally {
      _busy = false;
    }
    if (_offered == 0) _last = null;
  }
}
