import React, { useEffect, useState } from 'react';

// Service controls per household: lock a household out when a bill is unpaid
// (they can still open Account to pay) and switch on the optional extras.
// Everything is saved in the database and reaches each device within about a minute.
const LABELS = { music: 'Music', youtube: 'YouTube', podcasts: 'Podcasts' };

export default function HouseholdControlsPanel({ request, token, households }) {
  const [rows, setRows] = useState([]);
  const [features, setFeatures] = useState(Object.keys(LABELS));
  const [reasons, setReasons] = useState({});
  const [busy, setBusy] = useState('');
  const [error, setError] = useState('');
  const [notice, setNotice] = useState('');

  async function load() {
    const r = await request('/api/admin/household-controls');
    setRows(r.households);
    setFeatures(r.features ?? Object.keys(LABELS));
    setReasons(Object.fromEntries(r.households.map(h => [h.id, h.reason ?? ''])));
  }
  useEffect(() => { load().catch(e => setError(e.message)); }, [token, households?.length]);

  async function save(row, patch, message) {
    setBusy(row.id); setError(''); setNotice('');
    try {
      await request(`/api/admin/households/${row.id}/controls`, { method: 'PUT', body: JSON.stringify(patch) });
      await load();
      setNotice(message);
    } catch (e) { setError(e.message); } finally { setBusy(''); }
  }

  const lock = row => {
    if (!window.confirm(`Lock ${row.name} out of MILLITOP TV? They can still open Account to pay.`)) return;
    save(row, { locked: true, reason: reasons[row.id] ?? '' }, `${row.name} is locked. Their devices pick it up within about a minute.`);
  };

  return <div className="page-stack">
    <section className="panel">
      <h2>Service controls</h2>
      <p>Lock a household out when a bill goes unpaid, and choose which extras each household gets. A locked household can still open <strong>Account</strong> to pay, then everything comes back on its own once you unlock them. Extras are off until you switch them on.</p>
      {error && <div role="alert" className="error">{error}</div>}
      {notice && <p role="status">{notice}</p>}
    </section>
    {rows.map(row => <section className="panel" key={row.id}>
      <h3>{row.name}{row.locked ? ' · LOCKED' : ''}</h3>
      {row.locked
        ? <>
            <p role="status"><strong>Locked{row.lockedAt ? ` since ${new Date(row.lockedAt).toLocaleString()}` : ''}.</strong> They see: “{row.reason}”</p>
            <button type="button" disabled={busy === row.id} onClick={() => save(row, { locked: false }, `${row.name} is unlocked.`)}>Unlock {row.name}</button>
          </>
        : <>
            <label>Message they will see
              <input type="text" maxLength={300} value={reasons[row.id] ?? ''} placeholder="Leave blank for the standard past-due message"
                onChange={e => setReasons({ ...reasons, [row.id]: e.target.value })}/>
            </label>
            <p><button type="button" className="danger" disabled={busy === row.id} onClick={() => lock(row)}>Lock {row.name}</button></p>
          </>}
      <h4>Extras</h4>
      <div style={{ display: 'flex', flexWrap: 'wrap', gap: 16 }}>
        {features.map(name => <label key={name} style={{ display: 'flex', gap: 8, alignItems: 'center' }}>
          <input type="checkbox" checked={Boolean(row.features?.[name])} disabled={busy === row.id}
            onChange={e => save(row, { features: { [name]: e.target.checked } }, `${LABELS[name] ?? name} is ${e.target.checked ? 'on' : 'off'} for ${row.name}.`)}/>
          {LABELS[name] ?? name}
        </label>)}
      </div>
      {row.updatedAt && <p><small>Last changed {new Date(row.updatedAt).toLocaleString()}{row.updatedBy ? ` by ${row.updatedBy}` : ''}</small></p>}
    </section>)}
    {!rows.length && !error && <section className="panel"><p>No households yet.</p></section>}
  </div>;
}
