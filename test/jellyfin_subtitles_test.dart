import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:millitop_tv/services/jellyfin_client.dart';

void main() {
  test('finds subtitle files kept beside the video', () async {
    Uri? requested;
    final api = JellyfinApi(
      serverUrl: 'http://jelly.local:8096',
      deviceId: 'dev',
      accessToken: 'tok',
      transport: (method, uri, headers, body) async {
        requested = uri;
        return JellyfinHttpResponse(
          200,
          jsonEncode({
            'MediaSources': [
              {
                'Id': 'src1',
                'MediaStreams': [
                  {'Type': 'Video', 'Index': 0},
                  {
                    'Type': 'Subtitle',
                    'Index': 2,
                    'IsExternal': false,
                    'Codec': 'subrip',
                  },
                  {
                    'Type': 'Subtitle',
                    'Index': 3,
                    'IsExternal': true,
                    'IsTextSubtitleStream': true,
                    'Codec': 'subrip',
                    'Language': 'eng',
                    'DisplayTitle': 'English - SRT - External',
                    'IsDefault': true,
                  },
                  {
                    'Type': 'Subtitle',
                    'Index': 4,
                    'IsExternal': true,
                    'Codec': 'ass',
                    'Language': 'spa',
                  },
                  {
                    'Type': 'Subtitle',
                    'Index': 5,
                    'IsExternal': true,
                    'IsTextSubtitleStream': false,
                    'Codec': 'pgssub',
                  },
                ],
              },
            ],
          }),
        );
      },
    );

    final subtitles = await api.externalSubtitles('item1', userId: 'user1');

    expect(requested!.path, '/Items/item1/PlaybackInfo');
    expect(requested!.queryParameters['userId'], 'user1');
    expect(subtitles, hasLength(2), reason: 'embedded and image subs skipped');
    expect(
      subtitles.first.url,
      'http://jelly.local:8096/Videos/item1/src1/Subtitles/3/Stream.srt?ApiKey=tok&api_key=tok',
    );
    expect(subtitles.first.title, 'English - SRT - External');
    expect(subtitles.first.language, 'eng');
    expect(subtitles.first.isDefault, isTrue);
    expect(
      subtitles.last.url,
      endsWith('/Subtitles/4/Stream.ass?ApiKey=tok&api_key=tok'),
    );
    expect(subtitles.last.title, 'spa');
  });
}
