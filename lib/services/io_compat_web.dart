// Browser stand-ins for the dart:io pieces the app uses (see io_compat.dart).
//
// Requests are sent with the browser's own networking. Anything on another
// origin goes through the dashboard's same-origin proxy, which avoids CORS and
// mixed-content failures (see web_proxy.dart).
import 'dart:async';
import 'dart:convert';
import 'dart:io' show SocketException;
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:millitop_tv/services/web_proxy.dart';

/// Browser replacement for dart:io [Platform]: the web is none of the desktop
/// or mobile platforms.
class Platform {
  const Platform._();

  static bool get isWindows => false;
  static bool get isLinux => false;
  static bool get isMacOS => false;
  static bool get isAndroid => false;
  static bool get isIOS => false;
  static bool get isFuchsia => false;
  static String get operatingSystem => 'web';
  static String get operatingSystemVersion => '';
  static String get pathSeparator => '/';
  static String get resolvedExecutable => '';
  static Map<String, String> get environment => const <String, String>{};
}

const Set<String> _browserControlledHeaders = {
  'accept-encoding',
  'connection',
  'content-length',
  'cookie',
  'host',
  'keep-alive',
  'origin',
  'referer',
  'te',
  'trailer',
  'transfer-encoding',
  'upgrade',
  'user-agent',
  'via',
};

/// Case-insensitive header bag matching the dart:io calls the app makes.
class WebHttpHeaders {
  final Map<String, List<String>> _values = <String, List<String>>{};

  void set(String name, Object value, {bool preserveHeaderCase = false}) {
    _values[name.toLowerCase()] = <String>['$value'];
  }

  void add(String name, Object value, {bool preserveHeaderCase = false}) {
    (_values[name.toLowerCase()] ??= <String>[]).add('$value');
  }

  String? value(String name) {
    final values = _values[name.toLowerCase()];
    if (values == null || values.isEmpty) {
      return null;
    }
    if (values.length > 1) {
      throw StateError('More than one value for header $name');
    }
    return values.single;
  }

  List<String>? operator [](String name) => _values[name.toLowerCase()];

  void forEach(void Function(String name, List<String> values) action) {
    _values.forEach(action);
  }

  void removeAll(String name) => _values.remove(name.toLowerCase());

  /// Accepts a dart:io ContentType (or any object whose toString is the type).
  set contentType(Object? type) {
    if (type == null) {
      removeAll('content-type');
    } else {
      set('content-type', type.toString());
    }
  }

  String? get contentType => value('content-type');

  set contentLength(int length) => set('content-length', length);
}

class HttpClient {
  HttpClient();

  Duration? connectionTimeout;
  Duration idleTimeout = const Duration(seconds: 15);
  bool autoUncompress = true;
  String? userAgent;

  final http.Client _inner = http.Client();

  Future<HttpClientRequest> getUrl(Uri url) => openUrl('GET', url);
  Future<HttpClientRequest> postUrl(Uri url) => openUrl('POST', url);
  Future<HttpClientRequest> putUrl(Uri url) => openUrl('PUT', url);
  Future<HttpClientRequest> deleteUrl(Uri url) => openUrl('DELETE', url);
  Future<HttpClientRequest> headUrl(Uri url) => openUrl('HEAD', url);

  Future<HttpClientRequest> openUrl(String method, Uri url) async {
    return HttpClientRequest._(this, method, url);
  }

  void close({bool force = false}) => _inner.close();
}

class HttpClientRequest {
  HttpClientRequest._(this._client, this.method, this.uri);

  final HttpClient _client;
  final String method;
  final Uri uri;
  final WebHttpHeaders headers = WebHttpHeaders();
  final BytesBuilder _body = BytesBuilder(copy: false);

  // Accepted for source compatibility. Browsers always follow redirects and
  // manage connections themselves.
  bool followRedirects = true;
  int maxRedirects = 5;
  bool persistentConnection = true;
  bool bufferOutput = true;
  int contentLength = -1;
  Encoding encoding = utf8;

  void add(List<int> data) => _body.add(data);

  void write(Object? object) => _body.add(encoding.encode('$object'));

  void writeln([Object? object = '']) => write('$object\n');

  Future<void> addStream(Stream<List<int>> stream) async {
    await for (final chunk in stream) {
      _body.add(chunk);
    }
  }

  Future<HttpClientResponse> close() async {
    final routed = await WebProxy.instance.route(uri);
    final proxied = routed.headers.isNotEmpty;
    final request = http.Request(method, routed.uri);
    headers.forEach((name, values) {
      final value = values.join(', ');
      if (proxied) {
        // Provider headers travel as x-up-<name> so the proxy relays them and
        // never forwards browser-only ones such as cookies.
        request.headers['x-up-$name'] = value;
        if (name == 'accept' || name == 'content-type') {
          request.headers[name] = value;
        }
      } else if (!_browserControlledHeaders.contains(name)) {
        request.headers[name] = value;
      }
    });
    final agent = _client.userAgent;
    if (proxied && agent != null && headers.value('user-agent') == null) {
      request.headers['x-up-user-agent'] = agent;
    }
    request.headers.addAll(routed.headers);
    final bytes = _body.takeBytes();
    if (bytes.isNotEmpty) {
      request.bodyBytes = bytes;
    }
    try {
      var pending = _client._inner.send(request);
      final timeout = _client.connectionTimeout;
      if (timeout != null) {
        pending = pending.timeout(timeout);
      }
      final streamed = await pending;
      final body = await streamed.stream.toBytes();
      final responseHeaders = WebHttpHeaders();
      streamed.headers.forEach(responseHeaders.set);
      return HttpClientResponse._(
        statusCode: streamed.statusCode,
        reasonPhrase: streamed.reasonPhrase ?? '',
        contentLength: streamed.contentLength ?? body.length,
        headers: responseHeaders,
        body: body,
      );
    } on http.ClientException catch (error) {
      // Callers written for dart:io catch SocketException for network failures.
      throw SocketException(error.message);
    }
  }
}

/// A fully buffered response that can still be consumed as a byte stream.
class HttpClientResponse extends Stream<List<int>> {
  HttpClientResponse._({
    required this.statusCode,
    required this.reasonPhrase,
    required this.contentLength,
    required this.headers,
    required Uint8List body,
  }) : _body = body;

  final int statusCode;
  final String reasonPhrase;
  final int contentLength;
  final WebHttpHeaders headers;
  final Uint8List _body;

  bool get isRedirect => false;
  bool get persistentConnection => true;

  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int> event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) {
    return Stream<List<int>>.value(_body).listen(
      onData,
      onError: onError,
      onDone: onDone,
      cancelOnError: cancelOnError,
    );
  }
}
