import 'package:flutter_test/flutter_test.dart';
import 'package:millitop_tv/services/live_tv_playlist.dart';

void main() {
  test('an Xtream login that the typed host refuses tries the EPG host, then the cf. host', () {
    // Rachel's L7-R: "l7i.org" answers 403, the provider's API (and EPG) is on cf.l7i.org.
    expect(
      LiveTvPlaylistService.xtreamHostCandidates('http://l7i.org/', 'http://cf.l7i.org/xmltv.php?username=u&password=p'),
      ['http://l7i.org', 'http://cf.l7i.org'],
    );
    expect(
      LiveTvPlaylistService.xtreamHostCandidates('http://layerseveny.com', null),
      ['http://layerseveny.com', 'http://cf.layerseveny.com'],
    );
    expect(
      LiveTvPlaylistService.xtreamHostCandidates('http://cf.layerseveny.com', 'http://cf.layersevenx.com/xmltv.php'),
      ['http://cf.layerseveny.com', 'http://cf.layersevenx.com'],
    );
  });
}
