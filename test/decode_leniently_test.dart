import 'package:flutter_test/flutter_test.dart';
import 'package:millitop_tv/library/managed_stream_url.dart';

void main() {
  test('a normal percent-encoded name is decoded', () {
    expect(decodeLeniently('Movie%20Name%20%282023%29'), 'Movie Name (2023)');
  });

  test('a stray percent sign is kept instead of crashing the catalog', () {
    expect(decodeLeniently('100% Real'), '100% Real');
    expect(decodeLeniently('Sale 50%'), 'Sale 50%');
    expect(decodeLeniently('bad%zzescape'), 'bad%zzescape');
  });

  test('network share paths with a stray percent still become stream urls', () {
    expect(
      () => managedPathToStreamUrl(r'smb://nas/Movies/100% Real/file.mkv'),
      returnsNormally,
    );
  });
}
