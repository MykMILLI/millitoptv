import React, { useEffect, useMemo, useState } from 'react';

// Mavae's lessons: what each household taught her, suggestions waiting for
// approval, and who her trainers are.
const tabs = [['pending', 'Waiting for you'], ['active', 'What she knows'], ['rejected', 'Rejected']];
const when = value => (value ? new Date(value).toLocaleString([], { dateStyle: 'medium', timeStyle: 'short' }) : '');
const appLabel = { both: 'MILLITOP TV and Home Hub', tv: 'MILLITOP TV only', hub: 'Home Hub only' };

function LessonCard({ lesson, busy, act }) {
  const [draft, setDraft] = useState({ lesson: lesson.lesson, trigger: lesson.trigger_text ?? '', phrase: lesson.phrase ?? '', means: lesson.means ?? '', app: lesson.app });
  const [open, setOpen] = useState(lesson.source === 'noticed' && lesson.status === 'pending');
  const changed = draft.lesson !== lesson.lesson || draft.trigger !== (lesson.trigger_text ?? '') || draft.phrase !== (lesson.phrase ?? '') || draft.means !== (lesson.means ?? '') || draft.app !== lesson.app;
  const who = lesson.taught_by_name || lesson.taught_by_email || 'Someone';
  const set = key => e => setDraft(d => ({ ...d, [key]: e.target.value }));
  return <article className="device-card">
    <h4>{lesson.lesson}</h4>
    <p>
      {lesson.source === 'noticed' ? `Noticed: ${who} pressed Undo` : lesson.source === 'admin' ? 'Added on the dashboard' : `Taught by ${who}`}
      {' · '}{lesson.household_name} · {appLabel[lesson.app]} · {when(lesson.created_at)}
      {lesson.status === 'active' ? ` · used ${lesson.uses} time${lesson.uses === 1 ? '' : 's'}` : ''}
      {lesson.phrase ? ` · shortcut: “${lesson.phrase}” → ${lesson.means}` : ''}
    </p>
    {lesson.source === 'noticed' && lesson.status === 'pending' && <p><strong>Needs your words:</strong> rewrite this into what Mavae should do next time, then approve. Or reject it if the undo was just a slip.</p>}
    {open && <div className="web-app-form">
      {lesson.example && <details><summary>What was said</summary><pre style={{ whiteSpace: 'pre-wrap' }}>{lesson.example}</pre></details>}
      <label>Lesson (what Mavae should know or do)<textarea rows={2} maxLength={500} value={draft.lesson} onChange={set('lesson')} disabled={busy}/></label>
      <label>When it matters (words people say)<input maxLength={200} value={draft.trigger} onChange={set('trigger')} disabled={busy}/></label>
      <label>Shortcut: when someone says<input maxLength={80} placeholder="the big list" value={draft.phrase} onChange={set('phrase')} disabled={busy}/></label>
      <label>…they mean<input maxLength={200} placeholder="Costco" value={draft.means} onChange={set('means')} disabled={busy}/></label>
      <label>Use in<select value={draft.app} onChange={set('app')} disabled={busy}>
        {Object.entries(appLabel).map(([k, v]) => <option key={k} value={k}>{v}</option>)}
      </select></label>
    </div>}
    <div className="inline">
      {lesson.status !== 'active' && <button type="button" disabled={busy || !draft.lesson.trim()} onClick={() => act(lesson, 'approve', draft)}>{changed ? 'Save and approve' : 'Approve'}</button>}
      {lesson.status === 'active' && changed && <button type="button" disabled={busy || !draft.lesson.trim()} onClick={() => act(lesson, 'save', draft)}>Save changes</button>}
      <button type="button" className="secondary" onClick={() => setOpen(o => !o)}>{open ? 'Hide details' : 'Edit'}</button>
      {lesson.status === 'pending' && <button type="button" className="secondary" disabled={busy} onClick={() => act(lesson, 'reject')}>Reject</button>}
      {lesson.status === 'active' && <button type="button" className="secondary" disabled={busy} onClick={() => act(lesson, 'reject')}>Stop using this</button>}
      <button type="button" className="secondary" disabled={busy} onClick={() => act(lesson, 'delete')}>Delete</button>
    </div>
  </article>;
}

export default function MavaeLessonsPanel({ request, token }) {
  const [households, setHouseholds] = useState([]);
  const [household, setHousehold] = useState('');
  const [tab, setTab] = useState('pending');
  const [data, setData] = useState({ ready: true, lessons: [], counts: {}, trainers: [] });
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');
  const [notice, setNotice] = useState('');
  const [form, setForm] = useState({ lesson: '', trigger: '', phrase: '', means: '', app: 'both' });
  const [trainer, setTrainer] = useState('');

  async function load(status = tab) {
    const query = new URLSearchParams({ status });
    if (household) query.set('household', household);
    setData(await request(`/api/admin/mavae/lessons?${query}`));
  }

  useEffect(() => {
    request('/api/admin/households').then(list => {
      const rows = Array.isArray(list) ? list : (list.households ?? []);
      setHouseholds(rows);
    }).catch(e => setError(e.message));
  }, [token]);

  useEffect(() => { load().catch(e => setError(e.message)); }, [token, tab, household]);

  async function run(fn, message) {
    setBusy(true); setError(''); setNotice('');
    try {
      await fn();
      if (message) setNotice(message);
      await load();
    } catch (e) {
      setError(e.message);
    } finally {
      setBusy(false);
    }
  }

  const act = (lesson, action, draft) => {
    if (action === 'delete') {
      if (!window.confirm('Delete this lesson? Mavae will forget it.')) return;
      return run(() => request(`/api/admin/mavae/lessons/${lesson.id}/delete`, { method: 'POST', body: '{}' }), 'Deleted. Mavae has forgotten it.');
    }
    const body = { action, ...(draft ? { lesson: draft.lesson, trigger: draft.trigger, phrase: draft.phrase, means: draft.means, app: draft.app } : {}) };
    const message = action === 'approve' ? 'Approved. Mavae will use it from now on.' : action === 'reject' ? 'Rejected. Mavae won’t use it.' : 'Saved.';
    return run(() => request(`/api/admin/mavae/lessons/${lesson.id}`, { method: 'POST', body: JSON.stringify(body) }), message);
  };

  const addLesson = e => {
    e.preventDefault();
    run(async () => {
      await request('/api/admin/mavae/lessons', { method: 'POST', body: JSON.stringify({ household_id: household, ...form }) });
      setForm({ lesson: '', trigger: '', phrase: '', means: '', app: 'both' });
    }, 'Mavae learned it.');
  };

  const changeTrainer = (email, remove = false) => run(async () => {
    await request('/api/admin/mavae/trainers', { method: 'POST', body: JSON.stringify({ household_id: household, email, remove }) });
    if (!remove) setTrainer('');
  }, remove ? `${email} is no longer a trainer.` : `${email} can now teach Mavae directly.`);

  const householdName = useMemo(() => households.find(h => h.id === household)?.name, [households, household]);

  return <div className="page-stack">
    <section className="panel">
      <h2>Mavae's lessons</h2>
      <p>Mavae learns from the people she helps. When a <strong>trainer</strong> corrects her (“no, the big list is Costco”, “remember that Harley is allergic to peanuts”), she remembers it right away. Corrections from anyone else, and things she notices herself (like someone pressing Undo), wait here until you approve them. Trainers get an email when something new is waiting, and a reminder each day until it’s handled.</p>
      <p>Each household’s lessons stay with that household. Mavae never learns passwords, PINs or card numbers, and lessons can’t change what anyone is allowed to do.</p>
      {!data.ready && <div role="alert" className="error">Mavae’s lessons need two new database tables. Run the web deploy again (it applies account-schema.sql), or run account-schema.sql in the Supabase SQL Editor.</div>}
      {error && <div role="alert" className="error">{error}</div>}
      {notice && <p role="status">{notice}</p>}
      <label>Household
        <select value={household} onChange={e => setHousehold(e.target.value)} disabled={busy}>
          <option value="">All households</option>
          {households.map(h => <option key={h.id} value={h.id}>{h.name}</option>)}
        </select>
      </label>
      <div className="inline" role="tablist" aria-label="Lesson status">
        {tabs.map(([id, label]) => <button key={id} type="button" role="tab" aria-selected={tab === id} className={tab === id ? '' : 'secondary'} onClick={() => setTab(id)}>
          {label}{data.counts?.[id] ? ` (${data.counts[id]})` : ''}
        </button>)}
      </div>
      {tab === 'pending' && data.counts?.pending > 0 && <button type="button" className="secondary" disabled={busy} onClick={() => run(() => request('/api/admin/mavae/lessons-email', { method: 'POST', body: '{}' }), 'Reminder sent where one was due.')}>Email trainers about these now</button>}
    </section>

    <section className="panel">
      {data.lessons.length
        ? data.lessons.map(l => <LessonCard key={`${l.id}-${l.status}`} lesson={l} busy={busy} act={act}/>)
        : <p className="empty">{tab === 'pending' ? 'Nothing waiting. Nice!' : tab === 'active' ? 'Mavae hasn’t been taught anything yet. Correct her in the app, or add a lesson below.' : 'Nothing rejected.'}</p>}
    </section>

    <section className="panel">
      <h3>Teach Mavae something</h3>
      {!household && <p className="empty">Choose a household above first.</p>}
      {household && <form onSubmit={addLesson} className="web-app-form">
        <label>Lesson for {householdName}<textarea rows={2} maxLength={500} required placeholder="Friday is pizza night. Suggest a family movie after dinner." value={form.lesson} onChange={e => setForm(f => ({ ...f, lesson: e.target.value }))} disabled={busy}/></label>
        <label>When it matters (optional)<input maxLength={200} placeholder="friday, dinner, movie night" value={form.trigger} onChange={e => setForm(f => ({ ...f, trigger: e.target.value }))} disabled={busy}/></label>
        <label>Shortcut: when someone says (optional)<input maxLength={80} placeholder="the big list" value={form.phrase} onChange={e => setForm(f => ({ ...f, phrase: e.target.value }))} disabled={busy}/></label>
        <label>…they mean<input maxLength={200} placeholder="Costco" value={form.means} onChange={e => setForm(f => ({ ...f, means: e.target.value }))} disabled={busy}/></label>
        <label>Use in<select value={form.app} onChange={e => setForm(f => ({ ...f, app: e.target.value }))} disabled={busy}>
          {Object.entries(appLabel).map(([k, v]) => <option key={k} value={k}>{v}</option>)}
        </select></label>
        <button disabled={busy || !form.lesson.trim()}>Teach Mavae</button>
      </form>}
    </section>

    <section className="panel">
      <h3>Trainers</h3>
      <p>Trainers’ corrections apply right away, and they get the approval emails. Each household’s account owner is always a trainer, and so are Home Hub admins when they talk to Mavae in Home Hub. Add anyone else here, using the email they sign in with.</p>
      {data.trainers.length
        ? <ul className="households">{data.trainers.map(t => <li key={`${t.household_id}-${t.email}`}><span>{t.email} · {t.household_name}</span><span><button type="button" className="secondary" disabled={busy || !household} onClick={() => changeTrainer(t.email, true)}>Remove</button></span></li>)}</ul>
        : <p className="empty">No extra trainers yet{householdName ? ` for ${householdName}` : ''}.</p>}
      {household && <form className="inline" onSubmit={e => { e.preventDefault(); changeTrainer(trainer); }}>
        <input type="email" required maxLength={320} aria-label="Trainer email" placeholder="rachel@example.com" value={trainer} onChange={e => setTrainer(e.target.value)} disabled={busy}/>
        <button disabled={busy || !trainer}>Add trainer</button>
      </form>}
    </section>
  </div>;
}
