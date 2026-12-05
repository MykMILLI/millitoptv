import React, { useEffect, useMemo, useState } from 'react';

// Who may use which MILLITOP app. Each person's access is saved in their MILLITOP account, so one
// sign-in works across every app they're allowed (Home Hub, MILLITOP TV, Drive, Mavae). A household
// can give apps automatically to new people; nobody else gets anything until it's switched on here.
const HUB = [['', 'Off'], ['basic', 'Basic'], ['admin', 'Admin']];
const DRIVE = [['', 'Off'], ['user', 'On (own folder)'], ['admin', 'Admin (all files)']];
const NONE = 'none';

function AppPicker({ apps, onChange, disabled, kidHint }) {
  const set = (app, value) => onChange({ ...apps, [app]: value || undefined });
  return <div style={{ display: 'flex', flexWrap: 'wrap', gap: 12, alignItems: 'center' }}>
    <label>Home Hub <select value={apps.homehub ?? ''} disabled={disabled} onChange={e => set('homehub', e.target.value)}>
      {HUB.map(([v, l]) => <option key={v} value={v}>{l}</option>)}
    </select></label>
    <label><input type="checkbox" checked={Boolean(apps.millitoptv)} disabled={disabled} onChange={e => set('millitoptv', e.target.checked)}/> MILLITOP TV</label>
    <label title={kidHint ? 'Children get no Drive unless you switch it on' : ''}>Drive <select value={apps.drive ?? ''} disabled={disabled} onChange={e => set('drive', e.target.value)}>
      {DRIVE.map(([v, l]) => <option key={v} value={v}>{l}</option>)}
    </select></label>
    <label><input type="checkbox" checked={Boolean(apps.mavae)} disabled={disabled} onChange={e => set('mavae', e.target.checked)}/> Mavae</label>
  </div>;
}

const clean = apps => Object.fromEntries(Object.entries(apps ?? {}).filter(([, v]) => v !== undefined && v !== '' && v !== false));
const summary = apps => {
  const a = clean(apps);
  const parts = [a.homehub && `Home Hub ${a.homehub === 'admin' ? 'Admin' : 'Basic'}`, a.millitoptv && 'TV', a.drive && `Drive${a.drive === 'admin' ? ' Admin' : ''}`, a.mavae && 'Mavae'].filter(Boolean);
  return parts.length ? parts.join(' · ') : 'No apps';
};

export default function AppAccessPanel({ request, token, households }) {
  const [users, setUsers] = useState([]);
  const [edits, setEdits] = useState({});
  const [householdId, setHouseholdId] = useState('');
  const [policy, setPolicy] = useState(null);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');
  const [notice, setNotice] = useState('');

  const names = useMemo(() => Object.fromEntries(households.map(h => [h.id, h.name])), [households]);

  async function load() {
    const r = await request('/api/admin/access');
    setUsers(r.users);
    setEdits({});
  }
  useEffect(() => { load().catch(e => setError(e.message)); }, [token]);
  useEffect(() => { if (!householdId && households.length) setHouseholdId(households[0].id); }, [households]);
  useEffect(() => {
    setPolicy(null);
    if (householdId) request(`/api/admin/households/${householdId}/app-policy`).then(setPolicy).catch(e => setError(e.message));
  }, [householdId, token]);

  async function act(work, message) {
    setBusy(true); setError(''); setNotice('');
    try { await work(); setNotice(message); } catch (e) { setError(e.message); } finally { setBusy(false); }
  }

  const save = u => act(async () => {
    await request(`/api/admin/access/${u.id}`, { method: 'PUT', body: JSON.stringify({ apps: clean(edits[u.id]) }) });
    await load();
  }, `Saved ${u.email}. It applies the next time they sign in to each app.`);

  const savePolicy = () => act(async () => {
    setPolicy(await request(`/api/admin/households/${householdId}/app-policy`, { method: 'PUT', body: JSON.stringify(policy) }));
  }, `Saved what new people in ${names[householdId] ?? 'this household'} get.`);

  const groups = useMemo(() => {
    const by = new Map();
    for (const u of users) {
      const key = u.household_id ?? NONE;
      if (!by.has(key)) by.set(key, []);
      by.get(key).push(u);
    }
    return [...by.entries()].sort(([a], [b]) => (a === NONE) - (b === NONE));
  }, [users]);

  return <div className="page-stack">
    <section className="panel">
      <h2>App access</h2>
      <p>Choose who can use <strong>Home Hub</strong>, <strong>MILLITOP TV</strong>, <strong>Drive</strong> and <strong>Mavae</strong>. One MILLITOP sign-in opens every app a person is allowed. Being in a MILLITOP TV household doesn't give anything else on its own: apps come from a household's automatic defaults (below) or from switching them on here.</p>
      {error && <div role="alert" className="error">{error}</div>}
      {notice && <p role="status">{notice}</p>}
    </section>

    <section className="panel">
      <h3>What new people in a household get automatically</h3>
      <label>Household
        <select value={householdId} onChange={e => setHouseholdId(e.target.value)} disabled={busy}>
          {households.map(h => <option key={h.id} value={h.id}>{h.name}</option>)}
        </select>
      </label>
      {policy && <>
        <label style={{ display: 'flex', gap: 8, alignItems: 'center', margin: '10px 0' }}>
          <input type="checkbox" checked={policy.auto} disabled={busy} onChange={e => setPolicy({ ...policy, auto: e.target.checked })}/>
          <span>Give new people in this household apps automatically</span>
        </label>
        {policy.auto && <>
          <h4>Adults</h4>
          <AppPicker apps={policy.adult} disabled={busy} onChange={adult => setPolicy({ ...policy, adult: clean(adult) })}/>
          <h4>Children</h4>
          <AppPicker apps={policy.child} disabled={busy} kidHint onChange={child => setPolicy({ ...policy, child: clean(child) })}/>
        </>}
        <label style={{ display: 'flex', gap: 8, alignItems: 'center', margin: '10px 0' }}>
          <input type="checkbox" checked={policy.devices_mavae} disabled={busy} onChange={e => setPolicy({ ...policy, devices_mavae: e.target.checked })}/>
          <span>Mavae on this household's TVs (TV profiles aren't MILLITOP accounts, so this is per household)</span>
        </label>
        <button type="button" disabled={busy} onClick={savePolicy}>Save household defaults</button>
      </>}
    </section>

    {groups.map(([key, list]) => <section className="panel" key={key}>
      <h3>{key === NONE ? 'Not in a household' : names[key] ?? 'Household'}</h3>
      {list.map(u => {
        const editing = edits[u.id];
        return <article className="device-card" key={u.id}>
          <h4>{u.name ? `${u.name} · ` : ''}{u.email}{u.child ? ' · child' : ''}</h4>
          {!editing && <>
            <p>{u.apps ? summary(u.apps) : 'Nothing decided yet (gets the household defaults at first sign-in, if any)'}{u.source === 'default' ? ' · household default' : ''}</p>
            <button type="button" className="secondary" disabled={busy} onClick={() => setEdits({ ...edits, [u.id]: { ...(u.apps ?? {}) } })}>Change</button>
          </>}
          {editing && <>
            <AppPicker apps={editing} disabled={busy} kidHint={u.child} onChange={apps => setEdits({ ...edits, [u.id]: apps })}/>
            <p>
              <button type="button" disabled={busy} onClick={() => save(u)}>Save</button>{' '}
              <button type="button" className="secondary" disabled={busy} onClick={() => setEdits({ ...edits, [u.id]: undefined })}>Cancel</button>
            </p>
          </>}
        </article>;
      })}
    </section>)}
  </div>;
}
