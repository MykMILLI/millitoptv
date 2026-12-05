import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:millitop_tv/services/web_play_errors.dart';

void main() {
  test('browser autoplay blocks wait for a tap instead of retrying', () {
    for (final message in [
      "play() failed because the user didn't interact with the document first. https://goo.gl/xX8pDD",
      'NotAllowedError: The request is not allowed by the user agent or the platform in the current context, possibly because the user denied permission.',
      'The play method is not allowed by the user agent or the platform in the current context, possibly because the user denied permission.',
    ]) {
      expect(classifyWebPlayError(message), WebPlayError.needsUserGesture);
    }
  });

  test('interrupted play() calls are harmless', () {
    for (final message in [
      'The play() request was interrupted by a new load request. https://goo.gl/LdLk22',
      'The play() request was interrupted by a call to pause().',
      'AbortError: The operation was aborted.',
      'The play() request was interrupted because the media was removed from the document. https://goo.gl/LdLk22',
      'MEDIA_ELEMENT_ERROR: Empty src attribute',
    ]) {
      expect(classifyWebPlayError(message), WebPlayError.interrupted);
    }
    expect(classifyWebPlayError('PipelineStatus::DEMUXER_ERROR_COULD_NOT_PARSE'), WebPlayError.failure);
  });

  test('real stream failures still recover', () {
    expect(
      classifyWebPlayError(
        'Failed to load because no supported source was found.',
      ),
      WebPlayError.failure,
    );
    expect(
      classifyWebPlayError('MEDIA_ERR_NETWORK: network error'),
      WebPlayError.failure,
    );
  });

  test('web hls.js hook keeps one instance per video element', () async {
    final node = await Process.run('node', [
      '--version',
    ]).catchError((_) => ProcessResult(0, 1, '', ''));
    if (node.exitCode != 0) {
      markTestSkipped('node is not installed');
      return;
    }
    final script = File(
      'web/hls_lifecycle.js',
    ).absolute.path.replaceAll('\\', '/');
    final result = await Process.run('node', [
      '-e',
      '''
require("$script");
const destroyed = [];
class FakeHls { constructor(n){this.n=n;} attachMedia(m){ this.media=m; } destroy(){ destroyed.push(this.n); } }
globalThis.Hls = FakeHls; // what the bundled hls.js does
const video = {};
for (const n of ["a","b","c"]) new globalThis.Hls(n).attachMedia(video);
if (destroyed.join() !== "a,b") { console.error(destroyed.join()); process.exit(1); }
''',
    ]);
    expect(result.exitCode, 0, reason: '${result.stdout}${result.stderr}');
  });
}
