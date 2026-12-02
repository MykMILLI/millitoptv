import 'package:flutter_test/flutter_test.dart';
import 'package:millitop_tv/library/managed_stream_url.dart';

void main() {
  group('managedPathToStreamUrl', () {
    test('an encoded percent sign is decoded once, not twice', () {
      // Uri.pathSegments already decodes; decoding again threw
      // "Illegal percent encoding" and broke the whole Movies & Series screen.
      final url = managedPathToStreamUrl(
        'smb://192.168.1.124/millitop-smb/100%25 Wolf.mkv',
        windows: true,
      );
      expect(
        Uri.parse(url).toFilePath(windows: true),
        r'\\192.168.1.124\millitop-smb\100% Wolf.mkv',
      );
    });

    test('a raw percent sign in a file name does not throw', () {
      final url = managedPathToStreamUrl(
        'smb://nas/share/Movies/50% Off.mp4',
        windows: true,
      );
      expect(
        Uri.parse(url).toFilePath(windows: true),
        r'\\nas\share\Movies\50% Off.mp4',
      );
      expect(
        () => managedPathToStreamUrl(
          'smb://nas/share/50% Off.mp4',
          windows: false,
        ),
        returnsNormally,
      );
    });

    test('ordinary SMB and UNC paths keep their existing mapping', () {
      final url = managedPathToStreamUrl(
        'smb://192.168.1.124/millitop-smb/Species%20III.mp4',
        windows: true,
      );
      expect(
        Uri.parse(url).toFilePath(windows: true),
        r'\\192.168.1.124\millitop-smb\Species III.mp4',
      );
      expect(
        managedPathToStreamUrl(
          'smb://nas/share/Species%20III.mp4',
          windows: false,
        ),
        'smb://nas/share/Species%20III.mp4',
      );
      expect(
        Uri.parse(
          managedPathToStreamUrl(r'\\nas\share\a.mkv'),
        ).toFilePath(windows: true),
        r'\\nas\share\a.mkv',
      );
    });
  });
}
