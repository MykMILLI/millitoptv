/// How a browser playback error message should be handled.
enum WebPlayError {
  /// A real stream failure: try recovery.
  failure,

  /// The browser blocked starting with sound (autoplay policy): wait for the
  /// person to press play. Retrying would only loop.
  needsUserGesture,

  /// A play() promise was cut short by a seek, pause or new load. Harmless.
  interrupted,
}

/// Classifies the message a browser gives for a rejected `play()` or media
/// error (Chrome, Edge, Safari and Firefox wordings).
WebPlayError classifyWebPlayError(String message) {
  final text = message.toLowerCase();
  if (text.contains('notallowederror') ||
      text.contains("didn't interact") ||
      text.contains('did not interact') ||
      text.contains('not allowed by the user agent') ||
      text.contains('user denied permission') ||
      text.contains('user gesture')) {
    return WebPlayError.needsUserGesture;
  }
  if (text.contains('aborterror') ||
      text.contains('interrupted by a call to pause') ||
      text.contains('interrupted by a new load request') ||
      text.contains('interrupted because the media was removed') ||
      // Reported when a player is closed or its source is being swapped.
      text.contains('empty src attribute') ||
      text.contains(
        'the fetching process for the media resource was aborted',
      )) {
    return WebPlayError.interrupted;
  }
  return WebPlayError.failure;
}
