/// What a message on the native player's error stream means for playback.
enum NativePlayError {
  /// Noise: playback carries on by itself (a hardware decoder was tried and
  /// software took over, the optional disk cache could not be created).
  harmless,

  /// A hiccup the player normally rides out (a dropped connection it will
  /// reconnect, one bad frame). Only act if playback then stops moving.
  transient,

  /// Playback cannot continue without reopening the stream.
  fatal,
}

const _harmless = <String>[
  'failed to create file cache',
  'both surface and native_window are null',
  'mediacodec',
  'could not open codec',
  'hardware decoding failed',
  'falling back to software',
  'failed to create hardware device',
  'using software decoding',
];

const _fatal = <String>[
  'failed to open',
  'cannot open file',
  'no such file',
  'failed to recognize file format',
  'failed to initialize a decoder',
  'no video or audio streams selected',
  'loading failed',
  'http error 4',
  'http error 5',
  'server returned 4',
  'server returned 5',
  'connection refused',
  'failed to resolve',
  'name or service not known',
  'unsupported protocol',
  'protocol not found',
];

/// The media_kit native player reports every error-level mpv log line as a
/// playback error. Most are not failures: reopening the stream for each one
/// restarted videos every few seconds. Anything unrecognised is treated as
/// [NativePlayError.transient] and left to the stall watchdog.
NativePlayError classifyNativePlayError(Object? message) {
  final text = (message ?? '').toString().toLowerCase();
  for (final pattern in _harmless) {
    if (text.contains(pattern)) {
      return NativePlayError.harmless;
    }
  }
  for (final pattern in _fatal) {
    if (text.contains(pattern)) {
      return NativePlayError.fatal;
    }
  }
  return NativePlayError.transient;
}

/// Whether a player that reported "finished" really reached the end, given
/// where it stopped and how long the item is. A dropped connection also
/// reports "finished", part-way through.
bool playbackEndedEarly({
  required Duration position,
  required Duration length,
}) {
  if (length <= const Duration(seconds: 20)) {
    return false;
  }
  return position < length - const Duration(seconds: 10) &&
      position.inMilliseconds < length.inMilliseconds * 0.9;
}
