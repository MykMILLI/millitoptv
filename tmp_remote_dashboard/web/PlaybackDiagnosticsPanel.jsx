import React, { useEffect, useMemo, useRef, useState } from 'react';

// Live view of playback.diag.* events from the apps: one card per playback
// session, newest first, with a plain-language timeline.
const sec = ms => (ms == null ? '?' : `${(Number(ms) / 1000).toFixed(1)}s`);
const time = value => new Date(value).toLocaleTimeString([], { hour: '2-digit', minute: '2-digit', second: '2-digit' });

function describe(event) {
  const d = event.details ?? {};
  switch (event.message.replace('playback.diag.', '')) {
    case 'open': return { text: `Opened ${d.kind} · ${d.route === 'web-relay' ? 'through the dashboard relay' : 'directly from'} ${d.host || 'source'} (${d.format || '?'})` };
    case 'started': return { text: `Started playing after ${sec(d.startupMs)}`, bad: Number(d.startupMs) > 8000 };
    case 'buffering': return { text: `Paused to buffer for ${sec(d.durationMs)} (pause #${d.episode})`, bad: true };
    case 'sample': return {
      text: `${d.cacheSec ?? '?'}s buffered ahead · downloading ${d.downloadKbps ?? '?'} kbps · video needs ${d.videoKbps ?? '?'} kbps`,
      bad: d.low === true || d.low === 'true'
    };
    case 'mpv': return { text: `Player ${d.level}: [${d.module}] ${d.text}`, bad: d.level !== 'warn' };
    case 'ended': return { text: `Stream connection ended after ${sec(d.playedMs)} of playback`, bad: true };
    case 'error': return { text: `Player error: ${d.message}`, bad: true };
    case 'reconnect': return { text: `Reconnecting (try ${d.attempt}): ${d.reason}`, bad: true };
    case 'note': return { text: String(d.what ?? ''), bad: /gave up|fail/i.test(String(d.what ?? '')) };
    case 'summary': return {
      text: `Closed (${d.reason}): played ${sec(d.playedMs)}, ${d.bufferingEpisodes ?? 0} buffering pause(s) totalling ${sec(d.bufferingMs)}, ${d.reconnects ?? 0} reconnect(s), lowest buffer ${d.minCacheSec ?? '?'}s, average download ${d.avgDownloadKbps ?? '?'} kbps`
    };
    default: return { text: event.message };
  }
}

export default function PlaybackDiagnosticsPanel({ request, token }) {
  const [events, setEvents] = useState([]);
  const [minutes, setMinutes] = useState(120);
  const [live, setLive] = useState(true);
  const [onlyProblems, setOnlyProblems] = useState(false);
  const [error, setError] = useState('');
  const latest = useRef(null);

  async function load(reset = false) {
    const since = reset ? null : latest.current;
    const query = new URLSearchParams({ minutes: String(minutes) });
    if (since != null) query.set('sinceId', String(since));
    const result = await request(`/api/admin/playback/events?${query}`);
    latest.current = result.latestId ?? latest.current;
    setEvents(old => {
      const merged = reset ? result.events : [...result.events, ...old];
      const seen = new Set();
      return merged.filter(e => (seen.has(e.id) ? false : seen.add(e.id))).slice(0, 3000);
    });
  }

  useEffect(() => {
    latest.current = null;
    load(true).catch(e => setError(e.message));
  }, [token, minutes]);

  useEffect(() => {
    if (!live) return undefined;
    const timer = setInterval(() => load().catch(e => setError(e.message)), 3000);
    return () => clearInterval(timer);
  }, [live, minutes, token]);

  const sessions = useMemo(() => {
    const map = new Map();
    for (const event of events) {
      const key = `${event.device_id}|${event.details?.session ?? 'x'}`;
      if (!map.has(key)) map.set(key, []);
      map.get(key).push(event);
    }
    return [...map.values()].map(list => {
      const sorted = [...list].sort((a, b) => a.id - b.id);
      const first = sorted[0];
      const problems = sorted.filter(e => describe(e).bad).length;
      return { key: `${first.device_id}|${first.details?.session}`, events: sorted, first, last: sorted[sorted.length - 1], problems };
    }).sort((a, b) => b.last.id - a.last.id);
  }, [events]);

  const shown = onlyProblems ? sessions.filter(s => s.problems) : sessions;

  return <div className="page-stack">
    <section className="panel">
      <h2>Playback diagnostics</h2>
      <p>Every stream the apps open shows up here within a few seconds: how long it took to start, every buffering pause, how much video was stored up and how fast it was downloading, the player's own network messages, dropped connections and reconnects. Play something on the device you're testing (for example your phone on 5G) and watch it here.</p>
      {error && <div role="alert" className="error">{error}</div>}
      <form className="inline" onSubmit={e => e.preventDefault()}>
        <label>Show the last
          <select value={minutes} onChange={e => setMinutes(Number(e.target.value))}>
            <option value={30}>30 minutes</option>
            <option value={120}>2 hours</option>
            <option value={720}>12 hours</option>
            <option value={2880}>2 days</option>
          </select>
        </label>
        <label className="ack-option"><input type="checkbox" checked={live} onChange={e => setLive(e.target.checked)}/>Update live</label>
        <label className="ack-option"><input type="checkbox" checked={onlyProblems} onChange={e => setOnlyProblems(e.target.checked)}/>Only sessions with problems</label>
      </form>
      {!shown.length && <p className="empty">No playback yet in this period. Apps report playback after they update to the new version.</p>}
    </section>

    {shown.map(session => {
      const d = session.first.details ?? {};
      return <section className="panel" key={session.key}>
        <h3>{d.title || 'Untitled'} <small>· {d.kind}</small></h3>
        <p>
          {session.first.device_name || 'Unknown device'}
          {session.first.signed_in_email ? ` · ${session.first.signed_in_email}` : ''}
          {session.first.household_name ? ` · ${session.first.household_name}` : ''}
          {` · ${session.first.platform || d.platform || ''} ${session.first.app_version || ''}`}
          {' · '}<strong style={{ color: session.problems ? '#f87171' : '#4ade80' }}>{session.problems ? `${session.problems} problem event(s)` : 'smooth so far'}</strong>
        </p>
        <table className="diag-table" style={{ width: '100%', borderCollapse: 'collapse', fontSize: 14 }}>
          <tbody>
            {session.events.map(event => {
              const { text, bad } = describe(event);
              return <tr key={event.id} style={{ color: bad ? '#fca5a5' : undefined, borderTop: '1px solid rgba(255,255,255,.08)' }}>
                <td style={{ padding: '4px 10px 4px 0', whiteSpace: 'nowrap', verticalAlign: 'top' }}>{time(event.occurred_at)}</td>
                <td style={{ padding: '4px 0', wordBreak: 'break-word' }}>{text}</td>
              </tr>;
            })}
          </tbody>
        </table>
      </section>;
    })}
  </div>;
}
