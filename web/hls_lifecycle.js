// Keeps at most one hls.js instance per <video> element.
//
// media_kit's web player creates a new hls.js instance every time a stream is
// opened (including retries and recovery) and never destroys the old one, so
// several instances end up fighting over the same video element, downloading
// in parallel. Resuming a Jellyfin title could then stall or crash the tab.
// This wraps hls.js when media_kit loads it: attaching a new instance to an
// element destroys the previous one, and removing the element destroys it too.
(function (root) {
  'use strict';
  function patch(Hls) {
    if (!Hls || !Hls.prototype || Hls.__millitopLifecycle) return Hls;
    Hls.__millitopLifecycle = true;
    var attach = Hls.prototype.attachMedia;
    Hls.prototype.attachMedia = function (media) {
      try {
        var previous = media && media.__millitopHls;
        if (previous && previous !== this) previous.destroy();
      } catch (error) {
        if (root.console) root.console.warn('hls cleanup failed', error);
      }
      if (media) media.__millitopHls = this;
      return attach.apply(this, arguments);
    };
    return Hls;
  }

  var current;
  try {
    Object.defineProperty(root, 'Hls', {
      configurable: true,
      enumerable: true,
      get: function () { return current; },
      set: function (value) { current = patch(value); },
    });
  } catch (error) {
    // Hls already defined by someone else: patch it in place.
    patch(root.Hls);
  }

  var elementProto = root.Element && root.Element.prototype;
  if (elementProto && elementProto.remove && !elementProto.__millitopRemove) {
    var remove = elementProto.remove;
    elementProto.__millitopRemove = true;
    elementProto.remove = function () {
      var hls = this.__millitopHls;
      if (hls) {
        this.__millitopHls = null;
        try { hls.destroy(); } catch (_) {}
      }
      return remove.apply(this, arguments);
    };
  }
})(typeof globalThis !== 'undefined' ? globalThis : window);
