// Homework due dates in Home Hub: a to-do on the student's own list and an entry on the family
// calendar. The dashboard talks to Home Hub with the bridge key Hub already shares with MILLITOP
// (the same way Drive's calendar does), and only for people who have Home Hub switched on.
//
//   const hub = createStudyHub({ bridgeKey: readBridgeKey, access: appAccess });
//   await hub.homework({ email, course, title, due, tz })  ->  { todo: true|false, calendar: true|false }

const EMAIL = /^[^\s@]{1,128}@[^\s@]{1,190}$/;

/** The date and time a moment falls on in a time zone ("2026-12-11", "19:00"). */
export function localParts(date, tz = 'America/New_York') {
  const parts = Object.fromEntries(new Intl.DateTimeFormat('en-CA', {
    timeZone: tz, year: 'numeric', month: '2-digit', day: '2-digit', hour: '2-digit', minute: '2-digit', hourCycle: 'h23'
  }).formatToParts(date).map(p => [p.type, p.value]));
  return { date: `${parts.year}-${parts.month}-${parts.day}`, time: `${parts.hour}:${parts.minute}` };
}

export function createStudyHub({
  bridgeKey, access = null, hubUrl = process.env.HOMEHUB_PUBLIC_URL ?? 'https://hub.millitop.net', fetchImpl = fetch, log = console
} = {}) {
  const hub = String(hubUrl).replace(/\/+$/, '');

  async function post(path, body) {
    const key = bridgeKey?.();
    if (!key) return false;
    try {
      const response = await fetchImpl(`${hub}${path}`, {
        method: 'POST', redirect: 'error', signal: AbortSignal.timeout(12000),
        headers: { 'content-type': 'application/json', 'x-hub-key': key, 'user-agent': 'MillitopDashboard-Study/1' },
        body: JSON.stringify(body)
      });
      if (!response.ok) {
        log.warn?.(`Study homework: Home Hub ${path} answered ${response.status}`);
        return false;
      }
      return true;
    } catch (error) {
      log.warn?.(`Study homework: Home Hub ${path} unavailable (${error?.message ?? error})`);
      return false;
    }
  }

  return {
    async homework({ email, course, title, due, tz = 'America/New_York' }) {
      const who = String(email ?? '').trim().toLowerCase();
      if (!EMAIL.test(who) || who.endsWith('.invalid')) return { todo: false, calendar: false };
      if (access && !(await access.allows(who, 'homehub'))) return { todo: false, calendar: false };
      const { date, time } = localParts(due, tz);
      const label = `${String(title).slice(0, 120)} (${String(course).slice(0, 60)})`.slice(0, 160);
      const notes = `Homework from Mavae's class "${String(course).slice(0, 120)}". Hand it in from Study in Drive (or tell Mavae it's done).`;
      const [todo, calendar] = await Promise.all([
        post('/api/bridge/todo/create', { email: who, title: label, due_date: date, due_time: time, notes }),
        post('/api/bridge/calendar/create', { email: who, title: `Due: ${label}`.slice(0, 160), start_date: date, start_time: time, end_time: time, link: '', notes, invitees: [] })
      ]);
      return { todo, calendar };
    }
  };
}
