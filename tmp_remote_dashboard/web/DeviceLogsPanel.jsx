import React, { useEffect, useMemo, useRef, useState } from 'react';

// Device logs: every device that reported lately (what it is, crashes, errors, how smooth its screens are),
// and the full log of the one you pick, live, with each crash's stack.
const when = value => {
  const d = new Date(value);
  const today = new Date().toDateString() === d.toDateString();
  return today ? d.toLocaleTimeString([], { hour: '2-digit', minute: '2-digit', second: '2-digit' })
    : d.toLocaleString([], { month: 'short', day: 'numeric', hour: '2-digit', minute: '2-digit' });
};
const ago = value => {
  const s = Math.max(0, (Date.now() - new Date(value).getTime()) / 1000);
  if (s < 90) return 'just now';
  if (s < 5400) return `${Math.round(s / 60)} min ago`;
  if (s < 129600) return `${Math.round(s / 3600)} h ago`;
  return `${Math.round(s / 86400)} days ago`;
};
const COLORS = { error: '#f87171', warn: '#fbbf24', info: '#cbd5e1', debug: '#64748b' };

function health(device) {
  if (device.crashes) return { text: `${device.crashes} crash${device.crashes > 1 ? 'es' : ''}`, color: '#f87171' };
  if (device.janky_minutes && device.janky_minutes * 4 >= device.perf_minutes) return { text: 'often choppy', color: '#fbbf24' };
  if (device.errors) return { text: `${device.errors} error${device.errors > 1 ? 's' : ''}`, color: '#fbbf24' };
  return { text: 'healthy', color: '#4ade80' };
}

function Event({ event }) {
  const [open, setOpen] = useState(event.level === 'error' && /^Previous run/.test(event.message));
  const details = { ...(event.details ?? {}) };
  const stack = details.stack;
  delete details.stack;
  const hasMore = stack || event.error || event.hint || Object.keys(details).length;
  return <tr style={{ borderTop: '1px solid rgba(255,255,255,.08)', color: COLORS[event.level] }}>
    <td style={{ padding: '5px 10px 5px 0', whiteSpace: 'nowrap', verticalAlign: 'top' }}>{when(event.occurred_at)}</td>
    <td style={{ padding: '5px 10px 5px 0', whiteSpace: 'nowrap', verticalAlign: 'top', textTransform: 'uppercase', fontSize: 12 }}>{event.level} · {event.category}</td>
    <td style={{ padding: '5px 0', wordBreak: 'break-word' }}>
      <div style={{ cursor: hasMore ? 'pointer' : 'default' }} onClick={() => hasMore && setOpen(!open)}>
        {event.message}{hasMore ? <small style={{ opacity: .6 }}> {open ? '▾' : '▸'}</small> : null}
      </div>
      {open && <div style={{ color: '#e2e8f0', marginTop: 6 }}>
        {event.error && <div><strong>Error:</strong> {event.error}</div>}
        {event.hint && <div><strong>Likely fix:</strong> {event.hint}</div>}
        {Object.keys(details).length > 0 && <div style={{ fontSize: 13, opacity: .85, marginTop: 4 }}>
          {Object.entries(details).map(([k, v]) => <span key={k} style={{ marginRight: 14 }}>{k}: <code>{typeof v === 'object' ? JSON.stringify(v) : String(v)}</code></span>)}
        </div>}
        {stack && <pre style={{ whiteSpace: 'pre-wrap', fontSize: 12, background: 'rgba(0,0,0,.35)', padding: 10, borderRadius: 8, maxHeight: 360, overflow: 'auto', marginTop: 6 }}>{stack}</pre>}
        <div style={{ fontSize: 12, opacity: .6, marginTop: 4 }}>{event.platform} {event.app_version} · session {event.session_id}</div>
      </div>}
    </td>
  </tr>;
}

export default function DeviceLogsPanel({ request, token }) {
  const [days, setDays] = useState(7);
  const [devices, setDevices] = useState([]);
  const [picked, setPicked] = useState(null);
  const [events, setEvents] = useState([]);
  const [level, setLevel] = useState('info');
  const [category, setCategory] = useState('');
  const [search, setSearch] = useState('');
  const [live, setLive] = useState(true);
  const [more, setMore] = useState(false);
  const [error, setError] = useState('');
  const newest = useRef(null);

  async function loadDevices() {
    const result = await request(`/api/admin/telemetry/devices?days=${days}`);
    setDevices(result.devices ?? []);
    setPicked(old => old ?? result.devices?.[0]?.id ?? null);
  }

  function query(extra) {
    const q = new URLSearchParams({ level, limit: '200', ...extra });
    if (category) q.set('category', category);
    if (search.trim()) q.set('q', search.trim());
    return `/api/admin/telemetry/devices/${picked}/events?${q}`;
  }

  async function loadEvents() {
    if (!picked) return;
    const result = await request(query({}));
    const list = result.events ?? [];
    newest.current = list[0]?.id ?? null;
    setEvents(list);
    setMore(list.length >= 200);
  }

  async function olderEvents() {
    const oldest = events[events.length - 1]?.id;
    if (!oldest) return;
    const list = (await request(query({ before: String(oldest) }))).events ?? [];
    setEvents(old => [...old, ...list]);
    setMore(list.length >= 200);
  }

  async function newerEvents() {
    if (!picked || newest.current == null) return loadEvents();
    const list = (await request(query({ since: String(newest.current) }))).events ?? [];
    if (list.length) {
      newest.current = list[0].id;
      setEvents(old => [...list, ...old].slice(0, 5000));
    }
  }

  useEffect(() => { loadDevices().catch(e => setError(e.message)); }, [token, days]);
  useEffect(() => { loadEvents().catch(e => setError(e.message)); }, [token, picked, level, category]);
  useEffect(() => {
    if (!live) return undefined;
    const timer = setInterval(() => {
      newerEvents().catch(e => setError(e.message));
      loadDevices().catch(() => {});
    }, 4000);
    return () => clearInterval(timer);
  }, [live, token, picked, level, category, search, days]);

  const device = useMemo(() => devices.find(d => d.id === picked), [devices, picked]);
  const hw = device?.hardware ?? {};

  return <div className="page-stack">
    <section className="panel">
      <h2>Device logs</h2>
      <p>Everything the apps log (from info up), on every device: crashes with where they happened, freezes, errors, and how smooth each screen is (late frames and memory, once a minute while the screen is moving). Pick a device to see its full log; it updates live.</p>
      {error && <div role="alert" className="error">{error}</div>}
      <form className="inline" onSubmit={e => e.preventDefault()}>
        <label>Devices seen in the last
          <select value={days} onChange={e => setDays(Number(e.target.value))}>
            <option value={1}>day</option><option value={7}>7 days</option><option value={30}>30 days</option><option value={90}>90 days</option>
          </select>
        </label>
      </form>
      {!devices.length && <p className="empty">No device has reported yet. Devices send logs after they update to the new app version.</p>}
      <table style={{ width: '100%', borderCollapse: 'collapse', fontSize: 14, marginTop: 10 }}>
        <tbody>
          {devices.map(d => {
            const h = health(d);
            return <tr key={d.id} onClick={() => setPicked(d.id)} style={{ cursor: 'pointer', borderTop: '1px solid rgba(255,255,255,.08)', background: d.id === picked ? 'rgba(99,102,241,.18)' : undefined }}>
              <td style={{ padding: '7px 10px 7px 6px' }}><strong>{d.name || 'Unnamed device'}</strong><br/><small style={{ opacity: .7 }}>{d.model || d.platform || ''}</small></td>
              <td style={{ padding: '7px 10px' }}>{d.platform} {d.app_version}</td>
              <td style={{ padding: '7px 10px', color: h.color }}>{h.text}</td>
              <td style={{ padding: '7px 10px' }}>{d.perf_minutes ? `${d.avg_slow_pct ?? 0}% late frames${d.peak_memory_mb ? ` · up to ${d.peak_memory_mb} MB` : ''}` : '—'}</td>
              <td style={{ padding: '7px 10px', whiteSpace: 'nowrap' }}>{ago(d.last_seen)}</td>
            </tr>;
          })}
        </tbody>
      </table>
    </section>

    {device && <section className="panel">
      <h3>{device.name || 'Unnamed device'} <small>· {device.model || device.platform}</small></h3>
      <p style={{ opacity: .85 }}>
        {[hw.android && `Android ${hw.android}`, hw.ramMb && `${Math.round(hw.ramMb / 1024 * 10) / 10} GB memory`, hw.cores && `${hw.cores} cores`,
          hw.screen, hw.lowRamDevice ? 'low-memory device' : null, device.app_version && `app ${device.app_version}`].filter(Boolean).join(' · ')}
        {` · ${device.crashes} crash(es), ${device.errors} error(s), ${device.warnings} warning(s), ${device.janky_minutes} choppy minute(s) in ${days} day(s)`}
      </p>
      <form className="inline" onSubmit={e => { e.preventDefault(); loadEvents().catch(err => setError(err.message)); }}>
        <label>Show
          <select value={level} onChange={e => setLevel(e.target.value)}>
            <option value="info">everything</option><option value="warn">warnings and errors</option><option value="error">errors and crashes</option>
          </select>
        </label>
        <label>Area
          <select value={category} onChange={e => setCategory(e.target.value)}>
            <option value="">all</option>
            {['app', 'playback', 'perf', 'catalog', 'jellyfin', 'network', 'sync', 'dvr', 'nav', 'audit', 'analytics'].map(c => <option key={c} value={c}>{c}</option>)}
          </select>
        </label>
        <label>Find <input value={search} onChange={e => setSearch(e.target.value)} placeholder="crash, timeout, a title…"/></label>
        <button type="submit">Search</button>
        <label className="ack-option"><input type="checkbox" checked={live} onChange={e => setLive(e.target.checked)}/>Update live</label>
      </form>
      {!events.length && <p className="empty">Nothing logged that matches.</p>}
      <table style={{ width: '100%', borderCollapse: 'collapse', fontSize: 14, marginTop: 8 }}>
        <tbody>{events.map(event => <Event key={event.id} event={event}/>)}</tbody>
      </table>
      {more && <button type="button" onClick={() => olderEvents().catch(e => setError(e.message))} style={{ marginTop: 10 }}>Show older</button>}
    </section>}
  </div>;
}
