import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:millitop_tv/services/live_tv_epg.dart';

const _xml = '''<?xml version="1.0" encoding="UTF-8"?>
<tv>
<channel id="test.c"><display-name>Test &amp; TV</display-name></channel>
<programme channel="test.c" start="20261114130000 +0000" stop="20261114140000 +0000"><title>Next Show</title></programme>
<programme channel="test.c" start="20261114120000 +0000" stop="20261114130000 +0000"><title>First &amp; Show</title></programme>
<programme channel="test.c" start="20261114120000 +0000" stop="20261114130000 +0000"><title>First &amp; Show</title></programme>
</tv>''';

Future<Uri> _serve(
  List<int> bytes, {
  String path = '/guide.xml',
  String contentType = 'application/xml',
  int statusCode = 200,
}) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  addTearDown(() async {
    await server.close(force: true);
  });
  server.listen((request) async {
    request.response.statusCode = statusCode;
    request.response.headers.set(HttpHeaders.contentTypeHeader, contentType);
    request.response.add(bytes);
    await request.response.close();
  });
  return Uri.http('127.0.0.1:${server.port}', path);
}

class _CountingNetworkOverride extends HttpOverrides {
  int calls = 0;
  @override
  HttpClient createHttpClient(SecurityContext? context) {
    calls++;
    return super.createHttpClient(context);
  }
}

void _expectGuide(LiveTvEpg guide) {
  final programs = guide.byChannelId['test.c']!;
  expect(programs.map((program) => program.title), [
    'First & Show',
    'Next Show',
  ]);
  expect(programs.first.start, DateTime.utc(2026, 11, 14, 12));
  expect(guide.resolveChannelId(channelTitle: 'Test & TV'), 'test.c');
  expect(
    guide.current('test.c', DateTime.utc(2026, 11, 14, 12, 30))?.title,
    'First & Show',
  );
  expect(
    guide.next('test.c', DateTime.utc(2026, 11, 14, 12, 30))?.title,
    'Next Show',
  );
}

void main() {
  test(
    'worker preserves XMLTV sorting deduplication names and current/next',
    () async {
      final uri = await _serve(utf8.encode(_xml));
      final guide = await const LiveTvEpgService().loadFromUrl(uri.toString());
      _expectGuide(guide);
    },
  );

  for (final path in ['/guide.xml', '/guide.xml.gz']) {
    test(
      'worker decompresses gzip asset at $path and preserves program data',
      () async {
        final uri = await _serve(
          gzip.encode(utf8.encode(_xml)),
          path: path,
          contentType: 'application/gzip',
        );
        final guide = await const LiveTvEpgService().loadFromUrl(
          uri.toString(),
        );
        _expectGuide(guide);
      },
    );
  }

  test(
    'HTTP stays on caller so existing network overrides are preserved',
    () async {
      final uri = await _serve(utf8.encode(_xml));
      final override = _CountingNetworkOverride();
      final guide = await HttpOverrides.runWithHttpOverrides(
        () => const LiveTvEpgService().loadFromUrl(uri.toString()),
        override,
      );
      expect(override.calls, 1);
      _expectGuide(guide);
    },
  );

  test(
    'large synthetic guide completes with caller event loop still active',
    () async {
      final body = StringBuffer('<tv>');
      for (var i = 0; i < 100; i++) {
        body.write(
          '<channel id="c$i"><display-name>Fixture $i</display-name></channel>',
        );
      }
      for (var i = 0; i < 20000; i++) {
        body.write(
          '<programme channel="c${i % 100}" start="20261114120000 +0000" '
          'stop="20261114130000 +0000"><title>Fixture program $i</title></programme>',
        );
      }
      body.write('</tv>');
      final uri = await _serve(utf8.encode(body.toString()));
      var heartbeat = 0;
      final timer = Timer.periodic(
        const Duration(milliseconds: 5),
        (_) => heartbeat++,
      );
      late LiveTvEpg guide;
      try {
        guide = await const LiveTvEpgService().loadFromUrl(uri.toString());
      } finally {
        timer.cancel();
      }
      expect(guide.byChannelId.length, 100);
      expect(
        guide.byChannelId.values.fold<int>(0, (sum, rows) => sum + rows.length),
        20000,
      );
      expect(heartbeat, greaterThan(0));
    },
  );

  test(
    'HTTP failure remains explicit instead of fabricating an empty guide',
    () async {
      final uri = await _serve(utf8.encode('unavailable'), statusCode: 503);
      await expectLater(
        const LiveTvEpgService().loadFromUrl(uri.toString()),
        throwsA(isA<StateError>()),
      );
    },
  );

  test(
    'invalid EPG schemes and embedded credentials remain rejected',
    () async {
      for (final url in [
        'file:///test-guide.xml',
        'https://user:pass@example.invalid/guide.xml',
      ]) {
        await expectLater(
          const LiveTvEpgService().loadFromUrl(url),
          throwsA(isA<FormatException>()),
        );
      }
    },
  );
}
