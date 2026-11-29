'use strict';
// Invite / password-reset / forgot-password page for MILLITOP TV accounts.
(function () {
  const view = document.getElementById('view');
  const eyebrow = document.getElementById('eyebrow');
  const hash = new URLSearchParams(location.hash.replace(/^#/, ''));
  const token = hash.get('invite') || hash.get('reset');
  // Keep the one-time token out of the address bar and history.
  if (location.hash) history.replaceState(null, '', location.pathname);

  const $ = id => document.getElementById(id);
  const esc = value => String(value ?? '').replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' })[c]);

  async function api(path, body) {
    const response = await fetch(path, {
      method: body ? 'POST' : 'GET',
      headers: body ? { 'Content-Type': 'application/json' } : {},
      body: body ? JSON.stringify(body) : undefined
    });
    let data = {};
    try { data = await response.json(); } catch { /* empty */ }
    return { ok: response.ok, status: response.status, data };
  }

  function render(html, focus) {
    view.innerHTML = html;
    const target = view.querySelector(focus || 'input:not([readonly]), button, a.button');
    if (target) target.focus();
  }

  function showError(message) {
    let box = view.querySelector('.error');
    if (!box) {
      box = document.createElement('p');
      box.className = 'error';
      box.setAttribute('role', 'alert');
      view.appendChild(box);
    }
    box.textContent = message;
  }

  function busy(form, on, label) {
    const button = form.querySelector('button[type=submit]');
    if (!button) return;
    if (on) { button.dataset.label = button.textContent; button.textContent = label; }
    else if (button.dataset.label) button.textContent = button.dataset.label;
    button.disabled = on;
  }

  function done(info) {
    eyebrow.textContent = info.kind === 'reset' ? 'Password updated' : 'Welcome';
    render(`
      <h1>${info.kind === 'reset' ? 'Your new password is saved' : "You're all set!"}</h1>
      <p>Open MILLITOP TV on any TV, PC or phone and sign in with:</p>
      <p><strong>${esc(info.email)}</strong></p>
      <ol class="steps">
        <li>Choose <strong>Sign in</strong> and enter your email and password.</li>
        <li>Pick your profile.</li>
        <li>That's it. No pairing code needed.</li>
      </ol>
      <a class="button" href="${esc(info.appUrl || '/app/')}">Open MILLITOP TV in this browser</a>`, 'a.button');
  }

  function passwordForm(info) {
    const isReset = info.kind === 'reset';
    eyebrow.textContent = isReset ? 'Password reset' : (info.role === 'owner' ? 'Your household account' : 'Household invite');
    render(`
      <h1>${isReset ? 'Choose a new password' : `Join ${esc(info.householdName)}`}</h1>
      <p class="muted">${isReset ? 'Pick something you will remember.' : (info.invitedBy ? `${esc(info.invitedBy)} invited you. ` : '') + "Set a password and you'll sign in with it on every device."}</p>
      <form id="form" novalidate>
        <label for="email">Email</label>
        <input id="email" type="email" value="${esc(info.email)}" readonly autocomplete="username">
        ${isReset ? '' : `<label for="name">Your name (optional)</label>
        <input id="name" type="text" maxlength="80" value="${esc(info.name || '')}" autocomplete="name">`}
        <label for="password">${isReset ? 'New password' : 'Choose a password'}</label>
        <input id="password" type="password" minlength="8" maxlength="128" autocomplete="new-password" required>
        <label for="confirm">Type it again</label>
        <input id="confirm" type="password" minlength="8" maxlength="128" autocomplete="new-password" required>
        <button type="submit">${isReset ? 'Save password' : 'Join MILLITOP TV'}</button>
      </form>`);
    const form = document.getElementById('form');
    form.addEventListener('submit', async event => {
      event.preventDefault();
      const password = $('password').value;
      if (password.length < 8) return showError('Use at least 8 characters.');
      if (password !== $('confirm').value) return showError("The two passwords don't match.");
      busy(form, true, 'Saving…');
      const result = await api(`/api/account/link/${encodeURIComponent(token)}`, {
        password,
        name: $('name') ? $('name').value : undefined
      });
      busy(form, false);
      if (result.ok) return done(result.data);
      if (result.data.existingAccount) return existingForm(info);
      showError(result.data.error || 'Something went wrong. Try again.');
    });
  }

  function existingForm(info) {
    eyebrow.textContent = 'Household invite';
    render(`
      <h1>You already have an account</h1>
      <p class="muted">${esc(info.email)} is already set up. Enter its current password to join ${esc(info.householdName)}.</p>
      <form id="form" novalidate>
        <label for="password">Current password</label>
        <input id="password" type="password" maxlength="128" autocomplete="current-password" required>
        <button type="submit">Join ${esc(info.householdName)}</button>
      </form>`);
    const form = document.getElementById('form');
    form.addEventListener('submit', async event => {
      event.preventDefault();
      busy(form, true, 'Checking…');
      const result = await api(`/api/account/link/${encodeURIComponent(token)}`, {
        password: $('password').value,
        existingAccount: true
      });
      busy(form, false);
      if (result.ok) return done(result.data);
      showError(result.data.error || 'Something went wrong. Try again.');
    });
  }

  function forgotForm(message) {
    eyebrow.textContent = 'Forgot password';
    render(`
      <h1>Reset your password</h1>
      <p class="muted">${esc(message || "Enter the email you sign in with. We'll send you a link to choose a new password.")}</p>
      <form id="form" novalidate>
        <label for="email">Email</label>
        <input id="email" type="email" maxlength="320" autocomplete="email" required>
        <button type="submit">Send reset link</button>
      </form>`);
    const form = document.getElementById('form');
    form.addEventListener('submit', async event => {
      event.preventDefault();
      busy(form, true, 'Sending…');
      const result = await api('/api/account/password-reset', { email: $('email').value });
      busy(form, false);
      if (!result.ok) return showError(result.data.error || 'Something went wrong. Try again.');
      render(`<h1>Check your email</h1><p>${esc(result.data.message)}</p>
        <a class="button" href="/app/">Back to MILLITOP TV</a>`, 'a.button');
    });
  }

  async function start() {
    if (!token) return forgotForm();
    const result = await api(`/api/account/link/${encodeURIComponent(token)}`);
    if (result.ok) return passwordForm(result.data);
    if (result.status === 410 && /reset/i.test(result.data.error || '')) return forgotForm(result.data.error);
    eyebrow.textContent = 'Link problem';
    render(`<h1>This link can't be used</h1><p>${esc(result.data.error || 'Please ask for a new one.')}</p>
      <button type="button" class="link" id="forgot">Forgot your password?</button>`, '#forgot');
    document.getElementById('forgot').addEventListener('click', () => forgotForm());
  }

  start().catch(() => render('<h1>Something went wrong</h1><p>Check your connection and reload this page.</p>'));
})();
