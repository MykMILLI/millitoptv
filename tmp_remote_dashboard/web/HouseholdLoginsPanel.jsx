import React, { useEffect, useState } from 'react';

// Household logins, Netflix-style: each household (account) has one owner who
// pays the bill, plus members. Everyone signs in with their own email and
// password and sees the same profiles and content; only the owner sees
// billing. Pairing codes (Devices) keep working.
const statusLabel = { active: 'Signed up', invited: 'Invite sent, waiting for them to join', expired: 'Invite expired' };

export default function HouseholdLoginsPanel({ request, token, households }) {
  const [status, setStatus] = useState(null);
  const [householdId, setHouseholdId] = useState('');
  const [members, setMembers] = useState([]);
  const [form, setForm] = useState({ email: '', name: '' });
  const [testTo, setTestTo] = useState('');
  const [link, setLink] = useState(null);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');
  const [notice, setNotice] = useState('');
  const [homeHub, setHomeHub] = useState(null);

  const household = households.find(h => h.id === householdId);
  const owner = members.find(m => m.role === 'owner');
  const others = members.filter(m => m.role !== 'owner');
  const ready = Boolean(status?.schemaReady);

  async function loadStatus() {
    setStatus(await request('/api/admin/accounts/status'));
  }

  async function loadMembers(id = householdId) {
    if (!id || !ready) return setMembers([]);
    setMembers(await request(`/api/admin/households/${id}/members`));
  }

  useEffect(() => {
    loadStatus().catch(e => setError(e.message));
  }, [token]);

  useEffect(() => {
    if (!householdId && households.length) setHouseholdId(households[0].id);
  }, [households]);

  useEffect(() => {
    setLink(null);
    loadMembers().catch(e => setError(e.message));
  }, [householdId, ready]);

  useEffect(() => {
    setHomeHub(null);
    if (!householdId) return;
    request(`/api/admin/households/${householdId}/features`).then(f => setHomeHub(Boolean(f.homeHub))).catch(() => setHomeHub(null));
  }, [householdId, token]);

  async function toggleHomeHub(enabled) {
    setBusy(true); setError(''); setNotice('');
    try {
      const saved = await request(`/api/admin/households/${householdId}/features`, { method: 'POST', body: JSON.stringify({ homeHub: enabled }) });
      setHomeHub(Boolean(saved.homeHub));
      setNotice(saved.homeHub
        ? `${household?.name ?? 'This household'} now has Home Hub: "Go to Home Hub" and Mavae's Home Hub help appear in their apps.`
        : `Home Hub is off for ${household?.name ?? 'this household'}. Their apps no longer show it.`);
    } catch (e) {
      setError(e.message);
    } finally {
      setBusy(false);
    }
  }

  async function act(work, message) {
    setBusy(true); setError(''); setNotice('');
    try {
      const result = await work();
      await loadMembers();
      setNotice(typeof message === 'function' ? message(result) : message);
    } catch (e) {
      setError(e.message);
    } finally {
      setBusy(false);
    }
  }

  function inviteOutcome(result, who) {
    if (result?.emailSent) { setLink(null); return `Invite emailed to ${who}.`; }
    setLink({ email: who, url: result?.inviteUrl, reason: result?.emailError });
    return `${who} was added, but the email didn't go out. Copy the invite link below and send it to them.`;
  }

  async function add(event) {
    event.preventDefault();
    const email = form.email.trim();
    const role = owner ? 'member' : 'owner';
    await act(async () => {
      const result = await request(`/api/admin/households/${householdId}/members`, {
        method: 'POST',
        body: JSON.stringify({ email, name: form.name.trim(), role })
      });
      setForm({ email: '', name: '' });
      return result;
    }, result => inviteOutcome(result, email));
  }

  const resend = m => act(() => request(`/api/admin/members/${m.id}/resend`, { method: 'POST', body: '{}' }), r => inviteOutcome(r, m.email));

  function remove(m) {
    const devices = m.devices ? ` They will be signed out of ${m.devices} device(s).` : '';
    if (!window.confirm(`Remove ${m.email} from ${household?.name}?${devices} The household's profiles and content stay.`)) return;
    return act(() => request(`/api/admin/members/${m.id}/remove`, { method: 'POST', body: '{}' }), `${m.email} was removed.`);
  }

  function makeOwner(m) {
    if (!window.confirm(`Make ${m.email} the account owner of ${household?.name}? ${owner ? `${owner.email} becomes a regular member.` : ''}`)) return;
    return act(() => request(`/api/admin/members/${m.id}/make-owner`, { method: 'POST', body: '{}' }), `${m.email} is now the account owner.`);
  }

  async function testEmail(event) {
    event.preventDefault();
    setBusy(true); setError(''); setNotice('');
    try {
      const result = await request('/api/admin/accounts/smtp/test', { method: 'POST', body: JSON.stringify(testTo ? { to: testTo } : {}) });
      setNotice(`Test email sent to ${result.to}. Check that inbox.`);
    } catch (e) {
      setError(e.message);
    } finally {
      setBusy(false);
    }
  }

  const person = (m, isOwner) => <article className="device-card" key={m.id}>
    <h4>{m.name ? `${m.name} · ` : ''}{m.email}</h4>
    <p>{isOwner ? 'Account owner · can invite people and sees billing' : 'Member'} · {statusLabel[m.status]}{m.status === 'active' ? ` · signed in on ${m.devices} device(s)` : ''}</p>
    {m.status !== 'active' && m.emailError && <p>Email problem: {m.emailError}</p>}
    {m.status !== 'active' && <button type="button" className="secondary" disabled={busy} onClick={() => resend(m)}>Send invite again</button>}
    {!isOwner && <button type="button" className="secondary" disabled={busy} onClick={() => makeOwner(m)}>Make account owner</button>}
    <button type="button" className="secondary" disabled={busy} onClick={() => remove(m)}>Remove</button>
  </article>;

  return <div className="page-stack">
    <section className="panel">
      <h2>Household logins</h2>
      <p>Each household works like a Netflix account. The <strong>account owner</strong> gets an invite, sets a password and can invite the rest of the household from Account in the app. Everyone signs in with their own email and password and gets the same profiles, channels, movies and shows. Only the owner sees billing.</p>
      {error && <div role="alert" className="error">{error}</div>}
      {notice && <p role="status">{notice}</p>}
      {status && <ul className="households">
        <li><span>{ready ? '✓ Database ready' : '• Database not ready'}</span><span>{ready ? '' : (status.schemaProblem || 'Run account-schema.sql in the Supabase SQL Editor.')}</span></li>
        <li><span>{status.smtp ? `✓ Email from ${status.smtp.fromEmail}` : '• Email not copied yet'}</span><span>{status.smtp ? `Using ${status.smtp.source}'s settings (${status.smtp.host})` : 'On your PC run: tools\\copy-homehub-email.ps1'}</span></li>
        <li><span>{status.serviceKeyConfigured ? '✓ Supabase admin key' : '• Supabase admin key missing'}</span><span>{status.serviceKeyConfigured ? '' : 'Save it as secrets/supabase_service_role_key on the dashboard server, then restart the dashboard.'}</span></li>
      </ul>}
      {status?.smtp && <form className="inline" onSubmit={testEmail}>
        <input type="email" aria-label="Send a test email to" placeholder="Send a test email to (defaults to you)" value={testTo} onChange={e => setTestTo(e.target.value)} disabled={busy}/>
        <button className="secondary" disabled={busy}>Send test email</button>
      </form>}
    </section>

    <section className="panel">
      <label>Household
        <select value={householdId} onChange={e => setHouseholdId(e.target.value)} disabled={busy}>
          {households.map(h => <option key={h.id} value={h.id}>{h.name}</option>)}
        </select>
      </label>
      {homeHub !== null && <label style={{ display: 'flex', gap: 8, alignItems: 'center', margin: '10px 0' }}>
        <input type="checkbox" checked={homeHub} disabled={busy} onChange={e => toggleHomeHub(e.target.checked)}/>
        <span><strong>MILLITOP Home Hub</strong>: this household uses Home Hub (shows "Go to Home Hub" in the apps, and lets Mavae help with it). Off for households that don't have Home Hub.</span>
      </label>}
      {!ready && <p className="empty">Finish the database step above, then you can add people here.</p>}

      {ready && <>
        <h3>Account owner</h3>
        {owner ? person(owner, true) : <p className="empty">No account owner yet. Add the person who pays for {household?.name ?? 'this household'} below.</p>}

        <h3>Members</h3>
        {others.length ? others.map(m => person(m, false)) : <p className="empty">{owner ? 'No members yet. The owner can invite people from the app, or add them here.' : 'Add the account owner first.'}</p>}

        {link?.url && <div className="device-card">
          <h4>Invite link for {link.email}</h4>
          {link.reason && <p>Email problem: {link.reason}</p>}
          <p><code style={{ wordBreak: 'break-all' }}>{link.url}</code></p>
          <button type="button" className="secondary" onClick={() => navigator.clipboard?.writeText(link.url).then(() => setNotice('Invite link copied.'))}>Copy link</button>
          <p>It works once, for 7 days. Send it only to {link.email}.</p>
        </div>}

        <h3>{owner ? 'Invite a member' : 'Add the account owner'}</h3>
        <form onSubmit={add} className="web-app-form">
          <label>Email<input name="email" type="email" required maxLength={320} value={form.email} onChange={e => setForm(f => ({ ...f, email: e.target.value }))} disabled={busy}/></label>
          <label>Name (optional)<input name="name" maxLength={80} value={form.name} onChange={e => setForm(f => ({ ...f, name: e.target.value }))} disabled={busy}/></label>
          <button disabled={busy || !householdId}>{busy ? 'Sending…' : (owner ? 'Send invite' : 'Add owner and send invite')}</button>
        </form>
      </>}
    </section>
  </div>;
}
