import React, { useEffect, useMemo, useState } from 'react';

// Mavae's journal: proof that what the family watches (MILLITOP TV) and does
// (Home Hub) is reaching her, so she can learn routines from it.
const when = value => (value ? new Date(value).toLocaleString([], { weekday: 'short', month: 'short', day: 'numeric', hour: 'numeric', minute: '2-digit' }) : '—');
const ago = value => {
  if (!value) return 'never';
  const min = Math.round((Date.now() - new Date(value).getTime()) / 60000);
  if (min < 1) return 'just now';
  if (min < 60) return `${min} min ago`;
  if (min < 48 * 60) return `${Math.round(min / 60)} h ago`;
  return `${Math.round(min / 1440)} days ago`;
};
const length = (start, end) => {
  if (!end) return 'watching now';
  const min = Math.round((new Date(end) - new Date(start)) / 60000);
  return min < 1 ? 'under a minute' : min < 60 ? `${min} min` : `${(min / 60).toFixed(1)} h`;
};
const kindLabel = kind => ({
  'watch.channel': 'Live TV', 'watch.movie': 'Movie', 'watch.series': 'Series', 'watch.episode': 'Episode',
  'shopping.add': 'Added to shopping', 'shopping.update': 'Shopping list changed', 'shopping.remove': 'Removed from shopping',
  'chore.add': 'New chore', 'chore.claim': 'Claimed a chore', 'chore.done': 'Finished a chore', 'chore.update': 'Chore changed',
  'memo.add': 'New memo', 'memo.ack': 'Read a memo', 'memo.done': 'Memo done',
  'star.give': 'Gold star', 'star.poster': 'Star on the poster', 'star.reward': 'Reward request',
  'calendar.add': 'Calendar event', 'calendar.update': 'Calendar changed', 'calendar.remove': 'Calendar event removed',
  'reminder.add': 'Reminder', 'meal.add': 'Meal planned',
}[kind] ?? kind);
const statusText = {
  ok: ['ok', 'Arriving'],
  quiet: ['warn', 'Nothing in 2 days'],
  waiting: ['warn', 'Waiting for the first entry'],
};

function Status({ label, state, last, hint }) {
  const [tone, text] = statusText[state] ?? statusText.waiting;
  return <article className="device-card">
    <h4>{label}</h4>
    <p><strong className={tone === 'ok' ? 'ok' : 'warning'}>{tone === 'ok' ? '✓ ' : '• '}{text}</strong> · last entry {ago(last)}</p>
    {state !== 'ok' && <p className="empty">{hint}</p>}
  </article>;
}

export default function MavaeJournalPanel({ request, token }) {
  const [data, setData] = useState(null);
  const [household, setHousehold] = useState('');
  const [days, setDays] = useState(7);
  const [error, setError] = useState('');
  const [loading, setLoading] = useState(false);
  const tz = useMemo(() => { try { return Intl.DateTimeFormat().resolvedOptions().timeZone || 'UTC'; } catch { return 'UTC'; } }, []);

  async function load() {
    setLoading(true); setError('');
    try {
      const query = new URLSearchParams({ days: String(days), tz });
      if (household) query.set('household', household);
      const next = await request(`/api/admin/mavae/journal?${query}`);
      setData(next);
      if (!household && next.household) setHousehold(next.household);
    } catch (e) {
      setError(e.message);
    } finally {
      setLoading(false);
    }
  }
  useEffect(() => { load(); }, [token, household, days]);
  useEffect(() => { const t = setInterval(load, 60000); return () => clearInterval(t); }, [token, household, days]);

  const h = data?.health;
  const daysList = useMemo(() => {
    const out = new Map();
    for (const row of h?.perDay ?? []) {
      const d = out.get(row.day) ?? { day: row.day, tv: 0, hub: 0 };
      d[row.app] = row.n;
      out.set(row.day, d);
    }
    return [...out.values()];
  }, [h]);
  const peak = Math.max(1, ...daysList.map(d => d.tv + d.hub));

  return <div className="page-stack">
    <section className="panel">
      <h2>Mavae's journal</h2>
      <p>What each household watches in MILLITOP TV and does in Home Hub. Mavae uses this to notice routines (the same channel at the same time, chores on the same day) and suggest them on the Mavae's lessons page for you to approve. Kept about a year. No passwords, messages, money or camera data.</p>
      {error && <div role="alert" className="error">{error}</div>}
      <div className="inline">
        <label>Household <select value={household} onChange={e => setHousehold(e.target.value)}>
          {(data?.households ?? []).map(x => <option key={x.id} value={x.id}>{x.name} ({x.week} this week)</option>)}
        </select></label>
        <label>Show <select value={days} onChange={e => setDays(Number(e.target.value))}>
          {[1, 7, 14, 30].map(n => <option key={n} value={n}>{n === 1 ? 'last day' : `last ${n} days`}</option>)}
        </select></label>
        <button type="button" className="secondary" disabled={loading} onClick={load}>{loading ? 'Loading…' : 'Refresh'}</button>
      </div>
    </section>

    {h && <>
      <section className="panel">
        <h3>Is it working?</h3>
        <div className="device-grid">
          <Status label="MILLITOP TV" state={h.status.tv} last={h.totals.lastTv}
            hint="Play any Live TV channel or movie on a TV that's signed in to this household. It should show up here within a few seconds." />
          <Status label="Home Hub" state={h.status.hub} last={h.totals.lastHub}
            hint="Only for households with Home Hub turned on. Add a shopping item or finish a chore in Home Hub; it shows up within a minute. If nothing arrives, check Home Hub's bridge key (tools\setup-homehub-bridge.ps1)." />
          <article className="device-card">
            <h4>Ready to spot routines?</h4>
            <p><strong>{h.totals.daysOfHistory} day{h.totals.daysOfHistory === 1 ? '' : 's'}</strong> of history · {h.totals.allTime} entries</p>
            <p className="empty">{h.readyForRoutines ? 'Enough history for Mavae to look for weekly patterns.' : `Mavae needs about 3 weeks to tell a habit from a one-off (${Math.max(0, 21 - h.totals.daysOfHistory)} days to go).`}</p>
          </article>
        </div>
      </section>

      <section className="panel">
        <h3>Entries per day</h3>
        {daysList.length ? <ul className="households">
          {daysList.map(d => <li key={d.day}>
            <span style={{ minWidth: '7rem' }}>{new Date(`${d.day}T12:00:00`).toLocaleDateString([], { weekday: 'short', month: 'short', day: 'numeric' })}</span>
            <span style={{ flex: 1, display: 'flex', alignItems: 'center', gap: '.5rem' }}>
              <span aria-hidden="true" style={{ display: 'inline-block', height: '.7rem', width: `${(d.tv / peak) * 60}%`, background: 'var(--accent, #4f7cff)', borderRadius: 3 }} />
              <span aria-hidden="true" style={{ display: 'inline-block', height: '.7rem', width: `${(d.hub / peak) * 60}%`, background: 'var(--ok, #2f9e6a)', borderRadius: 3 }} />
              <span>{d.tv} TV · {d.hub} Home Hub</span>
            </span>
          </li>)}
        </ul> : <p className="empty">Nothing yet in this period.</p>}
      </section>

      <section className="panel">
        <h3>TVs</h3>
        {h.devices.length ? <ul className="households">
          {h.devices.map(d => <li key={d.device_id}>
            <span><strong>{d.device_name || 'Unnamed TV'}</strong></span>
            <span>{d.ended_at ? `Last: ${d.title ?? '—'} (${d.who ?? 'unknown profile'}), ${ago(d.started_at)}` : `Now: ${d.title ?? '—'} (${d.who ?? 'unknown profile'}) since ${when(d.started_at)}`}</span>
          </li>)}
        </ul> : <p className="empty">No TV has played anything since the journal started.</p>}
        {h.people.length > 0 && <>
          <h4>Watching by profile ({h.days === 1 ? 'last day' : `last ${h.days} days`})</h4>
          <ul className="households">{h.people.map(p => <li key={p.who}><span>{p.who}</span><span>{p.hours ?? 0} h · {p.tunes} tune{p.tunes === 1 ? '' : 's'}</span></li>)}</ul>
        </>}
      </section>

      {h.hub.length > 0 && <section className="panel">
        <h3>Home Hub activity</h3>
        <ul className="households">{h.hub.map(k => <li key={k.kind}><span>{kindLabel(k.kind)}</span><span>{k.n} · last {ago(k.last_at)}</span></li>)}</ul>
      </section>}

      <section className="panel">
        <h3>Latest entries</h3>
        {h.recent.length ? <div style={{ overflowX: 'auto' }}><table>
          <thead><tr><th>When</th><th>Who</th><th>What</th><th>Where</th><th>How long</th></tr></thead>
          <tbody>{h.recent.map(r => <tr key={r.id}>
            <td>{when(r.started_at)}</td>
            <td>{r.who ?? '—'}</td>
            <td>{kindLabel(r.kind)}{r.title ? `: ${r.title}` : ''}</td>
            <td>{r.app === 'tv' ? (r.device_name ?? 'TV') : 'Home Hub'}</td>
            <td>{r.app === 'tv' ? `${length(r.started_at, r.ended_at)}${r.details?.unclosed ? ' (app closed)' : ''}` : ''}</td>
          </tr>)}</tbody>
        </table></div> : <p className="empty">Nothing yet. Play a channel on a TV to see the first entry.</p>}
      </section>
    </>}
  </div>;
}
