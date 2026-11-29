import React, { useEffect, useState } from 'react';

// Household logins: who can sign in to each household with email + password.
// Pairing codes (Devices) keep working alongside this.
const emptySmtp = { enabled: true, host: '', port: 587, security: 'starttls', username: '', password: '', fromEmail: '', fromName: 'MILLITOP TV', replyTo: '' };
const statusLabel = { active: 'Signed up', invited: 'Invite sent', expired: 'Invite expired' };

export default function HouseholdLoginsPanel({ request, token, households }) {
  const [status, setStatus] = useState(null);
  const [householdId, setHouseholdId] = useState('');
  const [members, setMembers] = useState([]);
  const [form, setForm] = useState({ email: '', name: '', role: 'member' });
  const [smtp, setSmtp] = useState(emptySmtp);
  const [smtpOpen, setSmtpOpen] = useState(false);
  const [testTo, setTestTo] = useState('');
  const [link, setLink] = useState(null);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');
  const [notice, setNotice] = useState('');

  const household = households.find(h => h.id === householdId);
  const hasOwner = members.some(m => m.role === 'owner');

  async function loadStatus() {
    const result = await request('/api/admin/accounts/status');
    setStatus(result);
    if (result.smtp) setSmtp({ ...emptySmtp, ...result.smtp, password: '', replyTo: result.smtp.replyTo ?? '' });
    if (!result.smtp) setSmtpOpen(true);
  }

  async function loadMembers(id = householdId) {
    if (!id) return setMembers([]);
    setMembers(await request(`/api/admin/households/${id}/members`));
  }

  useEffect(() => {
    let alive = true;
    loadStatus().catch(e => alive && setError(e.message));
    return () => { alive = false; };
  }, [token]);

  useEffect(() => {
    if (!householdId && households.length) setHouseholdId(households[0].id);
  }, [households]);

  useEffect(() => {
    setLink(null);
    loadMembers().catch(e => setError(e.message));
  }, [householdId]);

  useEffect(() => {
    setForm(old => ({ ...old, role: hasOwner ? 'member' : 'owner' }));
  }, [hasOwner, householdId]);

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
    return `${who} was added, but the email did not go out. Copy the invite link below and send it to them.`;
  }

  async function addPerson(event) {
    event.preventDefault();
    const email = form.email.trim();
    await act(async () => {
      const result = await request(`/api/admin/households/${householdId}/members`, {
        method: 'POST',
        body: JSON.stringify({ email, name: form.name.trim(), role: form.role })
      });
      setForm({ email: '', name: '', role: 'member' });
      return result;
    }, result => inviteOutcome(result, email));
  }

  function resend(member) {
    return act(() => request(`/api/admin/members/${member.id}/resend`, { method: 'POST', body: '{}' }), result => inviteOutcome(result, member.email));
  }

  function remove(member) {
    const devices = member.devices ? ` They will be signed out of ${member.devices} device(s).` : '';
    if (!window.confirm(`Remove ${member.email} from ${household?.name}?${devices} Their profiles and the household's data stay.`)) return;
    return act(() => request(`/api/admin/members/${member.id}/remove`, { method: 'POST', body: '{}' }), `${member.email} was removed.`);
  }

  function makeOwner(member) {
    if (!window.confirm(`Make ${member.email} the owner of ${household?.name}? The current owner becomes a regular member.`)) return;
    return act(() => request(`/api/admin/members/${member.id}/make-owner`, { method: 'POST', body: '{}' }), `${member.email} is now the owner.`);
  }

  async function saveSmtp(event) {
    event.preventDefault();
    setBusy(true); setError(''); setNotice('');
    try {
      await request('/api/admin/accounts/smtp', { method: 'PUT', body: JSON.stringify({ ...smtp, port: Number(smtp.port) }) });
      await loadStatus();
      setNotice('Email settings saved. Send a test email to check them.');
    } catch (e) {
      setError(e.message);
    } finally {
      setBusy(false);
    }
  }

  async function testSmtp() {
    setBusy(true); setError(''); setNotice('');
    try {
      const result = await request('/api/admin/accounts/smtp/test', { method: 'POST', body: JSON.stringify(testTo ? { to: testTo } : {}) });
      setNotice(`Test email sent to ${result.to}.`);
    } catch (e) {
      setError(e.message);
    } finally {
      setBusy(false);
    }
  }

  const change = setter => event => {
    const { name, value, type, checked } = event.target;
    setter(old => ({ ...old, [name]: type === 'checkbox' ? checked : value }));
  };

  const check = (ok, label, help) => (
    <li key={label}><strong>{ok ? '✓' : '•'} {label}</strong>{!ok && help ? <> — {help}</> : null}</li>
  );

  return <div className="page-stack">
    <section className="panel">
      <h2>Household logins</h2>
      <p>People sign in to MILLITOP TV with their email and password, then pick their profile. Each household has one owner, who can invite and remove people from Account in the app. Pairing codes still work for any device.</p>
      {error && <div role="alert" className="error">{error}</div>}
      {notice && <p role="status">{notice}</p>}
      {status && <ul className="households">
        {check(status.schemaReady, 'Database ready', 'run the account install step on the server (see the deploy notes).')}
        {check(status.serviceKeyConfigured, 'Supabase admin key', 'add the supabase_service_role_key secret. Until then invitees confirm by email and password resets are off.')}
        {check(Boolean(status.smtp?.enabled && status.smtp?.host), 'Email (SMTP)', 'add your SMTP settings below. Until then, copy invite links by hand.')}
      </ul>}
    </section>

    {status?.schemaReady && <section className="panel">
      <h2>People who can sign in</h2>
      <label>Household
        <select value={householdId} onChange={e => setHouseholdId(e.target.value)} disabled={busy}>
          {households.map(h => <option key={h.id} value={h.id}>{h.name}</option>)}
        </select>
      </label>

      {!members.length
        ? <p className="empty">Nobody can sign in to {household?.name ?? 'this household'} with email yet. Start by adding its owner.</p>
        : members.map(member => <article className="device-card" key={member.id}>
          <h4>{member.name ? `${member.name} · ` : ''}{member.email}</h4>
          <p>
            {member.role === 'owner' ? 'Owner' : 'Member'} · {statusLabel[member.status]}
            {member.status === 'active' ? ` · signed in on ${member.devices} device(s)` : ''}
            {member.status !== 'active' && member.emailError ? ` · email failed: ${member.emailError}` : ''}
          </p>
          {member.status !== 'active' && <button type="button" className="secondary" disabled={busy} onClick={() => resend(member)}>Send again</button>}
          {member.role !== 'owner' && <button type="button" className="secondary" disabled={busy} onClick={() => makeOwner(member)}>Make owner</button>}
          <button type="button" className="secondary" disabled={busy} onClick={() => remove(member)}>Remove</button>
        </article>)}

      {link?.url && <div className="device-card">
        <h4>Invite link for {link.email}</h4>
        {link.reason && <p>Email problem: {link.reason}</p>}
        <p><code style={{ wordBreak: 'break-all' }}>{link.url}</code></p>
        <button type="button" className="secondary" onClick={() => navigator.clipboard?.writeText(link.url).then(() => setNotice('Invite link copied.'))}>Copy link</button>
        <p>It works once, for 7 days. Anyone with the link can join this household, so send it only to {link.email}.</p>
      </div>}

      <h3>Add a person</h3>
      <form onSubmit={addPerson} className="web-app-form">
        <label>Email<input name="email" type="email" required maxLength={320} value={form.email} onChange={change(setForm)} disabled={busy}/></label>
        <label>Name (optional)<input name="name" maxLength={80} value={form.name} onChange={change(setForm)} disabled={busy}/></label>
        <label>Role
          <select name="role" value={form.role} onChange={change(setForm)} disabled={busy}>
            <option value="member">Member</option>
            <option value="owner">{hasOwner ? 'Owner (replaces the current owner)' : 'Owner'}</option>
          </select>
        </label>
        <button disabled={busy || !householdId}>{busy ? 'Sending…' : 'Send invite'}</button>
      </form>
    </section>}

    {status?.schemaReady && <section className="panel">
      <h2>Email</h2>
      <p>Invites and password resets are sent over SMTP. Use the same settings as Home Hub (Home Hub → Settings → Email).</p>
      {!smtpOpen && status.smtp
        ? <>
          <p>Sending from <strong>{status.smtp.fromName} &lt;{status.smtp.fromEmail}&gt;</strong> through {status.smtp.host}:{status.smtp.port} {status.smtp.enabled ? '' : '(turned off)'}</p>
          <button type="button" className="secondary" onClick={() => setSmtpOpen(true)}>Change email settings</button>
        </>
        : <form onSubmit={saveSmtp} className="web-app-form">
          <label>SMTP server<input name="host" required maxLength={253} value={smtp.host} onChange={change(setSmtp)} placeholder="smtp.office365.com" disabled={busy}/></label>
          <label>Port<input name="port" type="number" min="1" max="65535" required value={smtp.port} onChange={change(setSmtp)} disabled={busy}/></label>
          <label>Security
            <select name="security" value={smtp.security} onChange={change(setSmtp)} disabled={busy}>
              <option value="starttls">STARTTLS (usually port 587)</option>
              <option value="ssl">SSL/TLS (usually port 465)</option>
              <option value="none">None</option>
            </select>
          </label>
          <label>Username<input name="username" maxLength={320} value={smtp.username ?? ''} onChange={change(setSmtp)} autoComplete="off" disabled={busy}/></label>
          <label>Password<input name="password" type="password" maxLength={1024} value={smtp.password} onChange={change(setSmtp)} autoComplete="new-password" placeholder={status.smtp?.hasPassword ? 'Saved (leave blank to keep it)' : ''} disabled={busy}/></label>
          <label>From email<input name="fromEmail" type="email" required maxLength={320} value={smtp.fromEmail} onChange={change(setSmtp)} disabled={busy}/></label>
          <label>From name<input name="fromName" maxLength={80} value={smtp.fromName} onChange={change(setSmtp)} disabled={busy}/></label>
          <label>Reply-to (optional)<input name="replyTo" type="email" maxLength={320} value={smtp.replyTo} onChange={change(setSmtp)} disabled={busy}/></label>
          <label className="ack-option"><input name="enabled" type="checkbox" checked={smtp.enabled} onChange={change(setSmtp)} disabled={busy}/>Send emails</label>
          <button disabled={busy}>Save email settings</button>
          {status.smtp && <button type="button" className="secondary" disabled={busy} onClick={() => setSmtpOpen(false)}>Cancel</button>}
        </form>}
      {status.smtp && <form className="inline" onSubmit={e => { e.preventDefault(); testSmtp(); }}>
        <input type="email" aria-label="Send a test email to" placeholder="Send test to (defaults to you)" value={testTo} onChange={e => setTestTo(e.target.value)} disabled={busy}/>
        <button className="secondary" disabled={busy}>Send test email</button>
      </form>}
    </section>}
  </div>;
}
