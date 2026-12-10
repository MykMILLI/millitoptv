/* Google Cast sender for the browser build.
 *
 * Chrome (and other Chromium browsers) expose Cast through Google's sender
 * script, which calls window.__onGCastApiAvailable once it has loaded. This
 * file must come before that script in index.html. It wraps the sender API in
 * a handful of plain functions that lib/services/cast/cast_backend_web.dart
 * calls, so the Dart side never touches the Cast classes directly.
 *
 * Every promise resolves to a string: '' means success, anything else is the
 * reason it failed.
 */
(function () {
  'use strict';

  var supported = /Chrome\/|Chromium\/|Edg\//.test(navigator.userAgent) &&
    !/iPhone|iPad|iPod/.test(navigator.userAgent);
  var failure = supported ? '' : 'This browser cannot cast. Use Chrome or Edge.';
  var resolveReady;
  var ready = new Promise(function (resolve) { resolveReady = resolve; });
  var context = null;
  var connectionListener = null;
  var remoteListener = null;
  var timer = 0;

  if (!supported) { resolveReady(false); }

  function session() { return context ? context.getCurrentSession() : null; }
  function media() { var s = session(); return s ? s.getMediaSession() : null; }
  function name() {
    var s = session();
    var device = s && s.getCastDevice ? s.getCastDevice() : null;
    return (device && device.friendlyName) || '';
  }
  function text(value) { return value === undefined || value === null ? '' : String(value); }

  function emitRemote() {
    var m = media();
    if (!remoteListener) { return; }
    if (!m) { remoteListener('idle', 0); return; }
    var state = text(m.playerState).toLowerCase();
    var position = 0;
    try { position = m.getEstimatedTime(); } catch (e) { position = m.currentTime || 0; }
    remoteListener(state, position || 0);
  }

  function onSessionState(event) {
    var state = text(event && event.sessionState);
    if (state === 'SESSION_STARTED' || state === 'SESSION_RESUMED') {
      if (connectionListener) { connectionListener(true, name()); }
      clearInterval(timer);
      timer = setInterval(emitRemote, 1000);
    } else if (state === 'SESSION_ENDED' || state === 'SESSION_START_FAILED') {
      clearInterval(timer);
      timer = 0;
      if (connectionListener) { connectionListener(false, ''); }
      if (remoteListener) { remoteListener('idle', 0); }
    }
  }

  window.__onGCastApiAvailable = function (available, reason) {
    if (!available) {
      failure = text(reason) || 'The Cast service did not load.';
      resolveReady(false);
      return;
    }
    try {
      context = cast.framework.CastContext.getInstance();
      context.setOptions({
        receiverApplicationId: chrome.cast.media.DEFAULT_MEDIA_RECEIVER_APP_ID,
        autoJoinPolicy: chrome.cast.AutoJoinPolicy.ORIGIN_SCOPED,
      });
      context.addEventListener(cast.framework.CastContextEventType.SESSION_STATE_CHANGED, onSessionState);
      resolveReady(true);
    } catch (e) {
      failure = text(e && e.message) || 'The Cast service could not start.';
      resolveReady(false);
    }
  };

  function fail(e) { return text(e && e.message ? e.message : e) || 'failed'; }
  function ok() { return ''; }

  function buildMedia(o) {
    var info = new chrome.cast.media.MediaInfo(o.url, o.contentType);
    var meta;
    if (o.audioOnly) {
      meta = new chrome.cast.media.MusicTrackMediaMetadata();
      meta.artist = o.artist || o.subtitle || '';
      meta.albumName = o.album || '';
    } else {
      meta = new chrome.cast.media.GenericMediaMetadata();
      meta.subtitle = o.subtitle || '';
    }
    meta.title = o.title || '';
    if (o.poster) { meta.images = [new chrome.cast.Image(o.poster)]; }
    info.metadata = meta;
    info.streamType = o.live ? chrome.cast.media.StreamType.LIVE : chrome.cast.media.StreamType.BUFFERED;
    if (o.durationSec > 0 && !o.live) { info.duration = o.durationSec; }
    return info;
  }

  function mediaCall(method, request) {
    return new Promise(function (resolve) {
      var m = media();
      if (!m) { resolve('nothing is playing on the receiver'); return; }
      m[method](request, function () { resolve(ok()); }, function (e) { resolve(fail(e)); });
    });
  }

  window.millitopCast = {
    supported: function () { return supported; },
    ready: function () { return ready; },
    error: function () { return failure; },
    connected: function () { var s = session(); return !!s && text(s.getSessionState && s.getSessionState()) === 'SESSION_STARTED'; },
    deviceName: name,
    onConnection: function (cb) { connectionListener = cb; },
    onRemote: function (cb) { remoteListener = cb; },
    // Opens the browser's own device picker. Must be called straight from a click.
    requestSession: function () {
      if (!context) { return Promise.resolve(failure || 'not ready'); }
      return context.requestSession().then(function (error) { return error ? text(error) : ok(); }, function (e) { return fail(e); });
    },
    load: function (o) {
      var s = session();
      if (!s) { return Promise.resolve('not connected'); }
      var request = new chrome.cast.media.LoadRequest(buildMedia(o));
      request.autoplay = o.autoPlay !== false;
      request.currentTime = o.live ? 0 : (o.positionSec || 0);
      return s.loadMedia(request).then(function (error) { return error ? text(error) : ok(); }, function (e) { return fail(e); });
    },
    play: function () { return mediaCall('play', new chrome.cast.media.PlayRequest()); },
    pause: function () { return mediaCall('pause', new chrome.cast.media.PauseRequest()); },
    stop: function () { return mediaCall('stop', new chrome.cast.media.StopRequest()); },
    seek: function (seconds) {
      var request = new chrome.cast.media.SeekRequest();
      request.currentTime = seconds;
      return mediaCall('seek', request);
    },
    setVolume: function (level) { var s = session(); if (s) { s.setVolume(level); } },
    end: function () { if (context) { context.endCurrentSession(true); } },
  };
})();
