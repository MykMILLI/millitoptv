/*
 * MILLITOP bridge for Moodist (https://sleep.millitop.net).
 *
 * Added to the Moodist page by the reverse proxy. When Moodist is shown inside
 * the MILLITOP web app, this passes the person's saved mix to Moodist at the
 * start and sends every change back, so the app can keep it per profile.
 * On its own (Moodist opened directly) it does nothing.
 *
 * Messages are JSON strings. Moodist -> app:  {type:'moodist-ready'}
 *                                             {type:'moodist-state', state:{key:value}}
 *                            app -> Moodist:  {type:'moodist-restore', state:{...}|null}
 */
(function () {
  'use strict';
  if (window.__millitopBridge || window.parent === window) return;
  window.__millitopBridge = true;

  var PARENTS = ['https://tvadmin.millitop.net'];
  var MAX_BYTES = 400 * 1024;
  var RESTORED_FLAG = 'millitop-bridge-restored';
  var lastSent = '';
  var timer = null;

  function snapshot() {
    var state = {};
    try {
      for (var i = 0; i < localStorage.length; i++) {
        var key = localStorage.key(i);
        if (key && key.indexOf('millitop-') !== 0) state[key] = localStorage.getItem(key);
      }
    } catch (e) { /* storage blocked */ }
    return state;
  }

  function post(message) {
    var text = JSON.stringify(message);
    PARENTS.forEach(function (origin) {
      try { window.parent.postMessage(text, origin); } catch (e) { /* ignore */ }
    });
  }

  function sendState() {
    timer = null;
    var state = snapshot();
    var text = JSON.stringify(state);
    if (text === lastSent || text.length > MAX_BYTES) return;
    lastSent = text;
    post({ type: 'moodist-state', state: state });
  }

  function schedule() {
    if (timer) return;
    timer = setTimeout(sendState, 1500);
  }

  function restore(state) {
    if (!state || typeof state !== 'object') {
      // Nothing saved for this person yet: what is here becomes theirs.
      sendState();
      return;
    }
    var current = JSON.stringify(snapshot());
    var wanted = JSON.stringify(state);
    lastSent = wanted;
    if (current === wanted) return;
    // One restore per page session so a mismatch can never loop.
    try {
      if (sessionStorage.getItem(RESTORED_FLAG) === '1') return;
      sessionStorage.setItem(RESTORED_FLAG, '1');
    } catch (e) { /* ignore */ }
    try {
      var existing = [];
      for (var i = 0; i < localStorage.length; i++) existing.push(localStorage.key(i));
      existing.forEach(function (key) {
        if (key && key.indexOf('millitop-') !== 0) localStorage.removeItem(key);
      });
      Object.keys(state).forEach(function (key) {
        if (key.indexOf('millitop-') !== 0 && typeof state[key] === 'string') {
          localStorage.setItem(key, state[key]);
        }
      });
    } catch (e) { return; }
    // Moodist reads its saved mix when it starts, so start it again.
    location.reload();
  }

  window.addEventListener('message', function (event) {
    if (PARENTS.indexOf(event.origin) === -1 || typeof event.data !== 'string') return;
    var message;
    try { message = JSON.parse(event.data); } catch (e) { return; }
    if (message && message.type === 'moodist-restore') restore(message.state);
  });

  var setItem = Storage.prototype.setItem;
  var removeItem = Storage.prototype.removeItem;
  Storage.prototype.setItem = function () {
    var result = setItem.apply(this, arguments);
    if (this === window.localStorage) schedule();
    return result;
  };
  Storage.prototype.removeItem = function () {
    var result = removeItem.apply(this, arguments);
    if (this === window.localStorage) schedule();
    return result;
  };
  // Backup for anything that changed without going through setItem.
  setInterval(function () { if (JSON.stringify(snapshot()) !== lastSent) schedule(); }, 10000);

  post({ type: 'moodist-ready' });
})();
