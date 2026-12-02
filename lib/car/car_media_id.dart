/// Media ids used by the Android Auto browse tree, e.g.
/// `car:track?ctx=playlist~42&i=3&id=song9`. Kept separate from the plain track
/// ids the Music screen publishes so both can coexist in one media session.
class CarMediaId {
  const CarMediaId(this.kind, [this.params = const {}]);

  final String kind;
  final Map<String, String> params;

  // Browsable folders.
  static const listenNow = 'listen';
  static const library = 'library';
  static const podcasts = 'podcasts';
  static const mavae = 'mavae';
  static const playlists = 'playlists';
  static const playlist = 'playlist';
  static const favorites = 'favorites';
  static const stations = 'stations';
  static const show = 'show';

  // Playable items.
  static const track = 'track';
  static const shuffle = 'shuffle';
  static const station = 'station';
  static const episode = 'episode';
  static const ask = 'ask';
  static const notice = 'notice';

  String get encoded => Uri(
    scheme: 'car',
    path: kind,
    queryParameters: params.isEmpty ? null : params,
  ).toString();

  String? operator [](String key) => params[key];

  static CarMediaId? parse(String id) {
    if (!id.startsWith('car:')) {
      return null;
    }
    final uri = Uri.tryParse(id);
    if (uri == null || uri.path.isEmpty) {
      return null;
    }
    return CarMediaId(uri.path, uri.queryParameters);
  }

  @override
  String toString() => encoded;
}
