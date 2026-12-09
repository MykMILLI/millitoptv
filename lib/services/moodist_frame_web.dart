import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'package:flutter/widgets.dart';

@JS('document')
external JSObject get _document;

@JS('window')
external JSObject get _window;

JSObject? _frame;
String _frameUrl = '';

bool get moodistFrameSupported => true;

/// One Moodist page that lives on the browser page itself, not inside the
/// dialog. Closing Sleep Mode only hides it, so the sounds keep playing in the
/// background; opening it again shows the same running mix.
JSObject _ensureFrame(String url) {
  var frame = _frame;
  if (frame == null) {
    frame = _document.callMethod<JSObject>(
      'createElement'.toJS,
      'iframe'.toJS,
    );
    frame.setProperty('allow'.toJS, 'autoplay; fullscreen'.toJS);
    _park(frame);
    final body = _document.getProperty<JSObject>('body'.toJS);
    body.callMethod<JSAny?>('appendChild'.toJS, frame);
    _frame = frame;
  }
  if (_frameUrl != url) {
    _frameUrl = url;
    frame.setProperty('src'.toJS, url.toJS);
  }
  return frame;
}

void _park(JSObject frame) {
  final style = frame.getProperty<JSObject>('style'.toJS);
  style.setProperty('position'.toJS, 'fixed'.toJS);
  style.setProperty('border'.toJS, '0'.toJS);
  style.setProperty('left'.toJS, '0'.toJS);
  style.setProperty('top'.toJS, '0'.toJS);
  style.setProperty('width'.toJS, '2px'.toJS);
  style.setProperty('height'.toJS, '2px'.toJS);
  style.setProperty('opacity'.toJS, '0'.toJS);
  style.setProperty('pointer-events'.toJS, 'none'.toJS);
  style.setProperty('z-index'.toJS, '-1'.toJS);
}

void _place(JSObject frame, Rect rect) {
  final style = frame.getProperty<JSObject>('style'.toJS);
  style.setProperty('left'.toJS, '${rect.left}px'.toJS);
  style.setProperty('top'.toJS, '${rect.top}px'.toJS);
  style.setProperty('width'.toJS, '${rect.width}px'.toJS);
  style.setProperty('height'.toJS, '${rect.height}px'.toJS);
  style.setProperty('border-radius'.toJS, '12px'.toJS);
  style.setProperty('opacity'.toJS, '1'.toJS);
  style.setProperty('pointer-events'.toJS, 'auto'.toJS);
  style.setProperty('z-index'.toJS, '2147483000'.toJS);
}

/// Shows the persistent Moodist page in the space this widget takes.
Widget moodistFrame(String url) => _MoodistSlot(url: url);

class _MoodistSlot extends StatefulWidget {
  const _MoodistSlot({required this.url});
  final String url;

  @override
  State<_MoodistSlot> createState() => _MoodistSlotState();
}

class _MoodistSlotState extends State<_MoodistSlot> {
  Timer? _follow;
  late final JSObject _frameElement = _ensureFrame(widget.url);

  @override
  void initState() {
    super.initState();
    _follow = Timer.periodic(
      const Duration(milliseconds: 100),
      (_) => _reposition(),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) => _reposition());
  }

  void _reposition() {
    final box = context.findRenderObject();
    if (!mounted || box is! RenderBox || !box.attached || !box.hasSize) {
      return;
    }
    final origin = box.localToGlobal(Offset.zero);
    _place(_frameElement, origin & box.size);
  }

  @override
  void didUpdateWidget(_MoodistSlot old) {
    super.didUpdateWidget(old);
    _ensureFrame(widget.url);
  }

  @override
  void dispose() {
    _follow?.cancel();
    _park(_frameElement); // hidden, but the sounds keep playing
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => const SizedBox.expand();
}

/// Calls [onMessage] for each JSON message the page at [origin] sends up.
void Function() listenMoodist(
  String origin,
  void Function(Map<String, dynamic> message) onMessage,
) {
  final handler = ((JSObject event) {
    final from = event.getProperty<JSAny?>('origin'.toJS);
    if (from == null || !from.isA<JSString>() || (from as JSString).toDart != origin) {
      return;
    }
    final data = event.getProperty<JSAny?>('data'.toJS);
    if (data == null || !data.isA<JSString>()) {
      return;
    }
    try {
      final decoded = jsonDecode((data as JSString).toDart);
      if (decoded is Map) {
        onMessage(Map<String, dynamic>.from(decoded));
      }
    } catch (_) {}
  }).toJS;
  _window.callMethod<JSAny?>('addEventListener'.toJS, 'message'.toJS, handler);
  return () {
    _window.callMethod<JSAny?>(
      'removeEventListener'.toJS,
      'message'.toJS,
      handler,
    );
  };
}

void postToMoodist(String origin, Map<String, dynamic> message) {
  final frame = _frame;
  if (frame == null) {
    return;
  }
  final target = frame.getProperty<JSAny?>('contentWindow'.toJS);
  if (target == null || target.isUndefinedOrNull) {
    return;
  }
  (target as JSObject).callMethod<JSAny?>(
    'postMessage'.toJS,
    jsonEncode(message).toJS,
    origin.toJS,
  );
}

void startBrowserDownload(String url, String fileName) {
  final link = _document.callMethod<JSObject>('createElement'.toJS, 'a'.toJS);
  link.setProperty('href'.toJS, url.toJS);
  link.setProperty('download'.toJS, fileName.toJS);
  link.callMethod<JSAny?>('click'.toJS);
}

String assetUrlOnPage(String path) {
  final base = _document.getProperty<JSAny?>('baseURI'.toJS);
  final root = base != null && base.isA<JSString>()
      ? Uri.parse((base as JSString).toDart)
      : Uri.base;
  return root.resolve(path).toString();
}
