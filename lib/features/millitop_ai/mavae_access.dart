/// Lets any screen call on Mavae, including the players and Music, which
/// open as their own routes above the home screen and so sit outside
/// `MavaeScope`. The signed-in profile's `MavaeHost` registers itself here.
class MavaeAccess {
  MavaeAccess._();

  static Future<void> Function()? _show;

  /// Whether Mavae is ready for the current profile.
  static bool get available => _show != null;

  /// Opens Mavae's conversation on top of whatever is on screen.
  static Future<void> show() async {
    await _show?.call();
  }

  static void register(Future<void> Function() show) => _show = show;

  static void unregister(Future<void> Function() show) {
    if (_show == show) _show = null;
  }
}
