/// The one place that decides when a title counts as "started" and when it
/// counts as "finished". Every player, every Continue Watching list and every
/// resume prompt uses these, so all devices agree.
///
/// * Under [minResumeFraction] (3%) nothing is worth resuming, so a movie
///   stays out of Continue Watching.
/// * At [completeFraction] (97%) or beyond the title is finished: credits are
///   not worth resuming, and it leaves Continue Watching.
class PlaybackProgressRules {
  const PlaybackProgressRules._();

  static const double minResumeFraction = 0.03;
  static const double completeFraction = 0.97;

  /// Position as a 0..1 fraction, or null when the length is unknown.
  static double? fraction(int positionMs, int durationMs) {
    if (durationMs <= 0) {
      return null;
    }
    return (positionMs / durationMs).clamp(0.0, 1.0);
  }

  /// True once [positionMs] reaches 97% of [durationMs]. Unknown lengths are
  /// never complete.
  static bool isComplete(int positionMs, int durationMs) {
    final f = fraction(positionMs, durationMs);
    return f != null && f >= completeFraction;
  }

  /// True when at least 3% has been watched.
  static bool isStarted(int positionMs, int durationMs) {
    final f = fraction(positionMs, durationMs);
    return f != null && f >= minResumeFraction;
  }

  /// True when the title is worth listing under Continue Watching:
  /// started and not finished.
  static bool isResumable(int positionMs, int durationMs) =>
      isStarted(positionMs, durationMs) && !isComplete(positionMs, durationMs);

  /// Chooses where playback should start when two devices disagree: this
  /// device's saved position ([localMs] at [localAt]) or a server's
  /// ([remoteMs] at [remoteAt], for example Jellyfin's resume point). The more
  /// recently updated one wins, so pausing on one device and resuming on
  /// another always continues from the spot you left. A remote position with
  /// no timestamp wins unless this device has one, so older behaviour is kept
  /// for servers that report none. Returns null when neither has a position.
  static int? pickResumeMs({
    int? localMs,
    DateTime? localAt,
    int? remoteMs,
    DateTime? remoteAt,
    Duration tolerance = const Duration(seconds: 10),
  }) {
    final local = (localMs ?? 0) > 0 ? localMs : null;
    final remote = (remoteMs ?? 0) > 0 ? remoteMs : null;
    if (local == null) {
      return remote;
    }
    if (remote == null) {
      return local;
    }
    if (localAt == null) {
      return remote;
    }
    if (remoteAt == null) {
      // The server gave no time to compare: trust this device's own newer
      // record only when it is recent enough to be a live session.
      return DateTime.now().toUtc().difference(localAt.toUtc()) <
              const Duration(hours: 12)
          ? local
          : remote;
    }
    final difference = localAt.toUtc().difference(remoteAt.toUtc());
    // Both sides saw the same session (times within the tolerance): the
    // server's value, which includes everyone's reports, wins.
    if (difference.abs() <= tolerance) {
      return remote;
    }
    return difference.isNegative ? remote : local;
  }
}
