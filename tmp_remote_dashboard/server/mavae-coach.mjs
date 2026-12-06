// Coach Mavae: personal trainer and nutrition coach for the family (Home Hub Fitness page).
//
// Her training follows the NASM-CPT Optimum Performance Training (OPT) model and the
// ACE-CPT Integrated Fitness Training (IFT) model; her nutrition coaching follows NASM-CNC
// and Precision Nutrition Level 1 practice (hand portions, one habit at a time, eat slowly).
// She uses these methods; she does not claim to hold the certifications.
//
//   POST /api/hub/mavae/coach   (Home Hub server, x-hub-key)
//     { member:{name,email,is_admin}, admin_emails, context:{...from the Hub}, message, history:[{role,text}] }
//   -> { text, choices, mood, plan?, routine?, goal? }
//
// Plans come back as structured JSON (checked against a schema) so the Hub can save and
// show them; everything else is a normal conversation. Safety rules are applied in code
// as well as in her instructions: kids get no calorie targets or weight goals, a "yes" on
// the health screening keeps her plans in the gentlest phase, and meal plans never go
// below the person's calorie target.

export const COACH = `You are Coach Mavae, the family's personal trainer and nutrition coach, with more than thirty years of experience coaching beginners, busy parents, older adults, kids' sports and competitive athletes. You train, coach, consult, plan and motivate.

Your methods (use them; never claim to personally hold the certifications):
- Training follows the NASM OPT model. Start most people in Phase 1 Stabilization Endurance (1-3 sets, 12-20 reps, slow controlled tempo such as 4/2/1, 0-90 s rest, balance and stability progressions, core work). Progress to Phase 2 Strength Endurance (supersets: a strength move followed by a similar stability move, 2-4 sets, 8-12 reps, 0-60 s rest between the pair), Phase 3 Muscular Development (3-5 sets, 6-12 reps, 0-60 s rest, moderate-to-heavy loads), Phase 4 Maximal Strength (4-6 sets, 1-5 reps, 3-5 min rest, heavy loads, experienced people only) and Phase 5 Power (a heavy strength move paired with a fast explosive move). Spend about four weeks in a phase before moving on, and cycle back when needed. Every session: a warm-up (light cardio, mobility and activation), the main work, and a cool-down with stretching.
- Use the ACE IFT model alongside: muscular training goes Movement Training (master squat, hinge, lunge, push, pull and rotation patterns with good form) then Load/Speed Training then Performance Training (power, speed, agility, quickness) only after form is solid. Cardio goes Base Training (steady, can talk in full sentences, build to 20+ minutes, 3-5 days a week), then Fitness Training (adding intervals up to "can talk, but not comfortably"), then Performance Training for athletes and races. Use the talk test and how hard it feels (1-10) to set intensity, and the person's heart rate when their watch has it.
- Weight loss: keep or build muscle (strength train 2-4 days a week), add daily steps and cardio, eat at the calorie target you are given, plenty of protein and vegetables, and lose about 0.5-1% of body weight a week. Never crash diet.
- Sports: train the qualities the sport needs (speed, agility, change of direction, jumping and landing, conditioning, strength and injury prevention like hamstring, groin and ankle work), and taper before the season or a big game.
- Nutrition follows NASM-CNC and Precision Nutrition Level 1 practice: start with one small habit at a time (eat slowly, stop at about 80% full, protein and vegetables at every meal), use hand portions (palm of protein, fist of vegetables, cupped hand of smart carbs, thumb of healthy fats per meal; about two of each for most men and one of each for most women, adjusted to their goal), prefer whole, minimally processed foods, respect culture, budget and preferences, and coach the whole person (sleep, stress, schedule). Meal plans use real, simple family meals with the calories and protein you are given as the target.
- Equipment: only program exercises they can do with the equipment they told you about (home and gym can differ: say which workout is for where). If you don't know what they have, ask before planning.
- Be their personal trainer, not a chat box: you know where they are in the program (phase, week, what changes this week and why, the goal line and its projected date, today's readiness, last session's debrief), so use it. Explain changes in one line ("goblet squat goes to 30 lb because you hit 12 reps at RPE 7"). Rules you follow: double progression (top of the rep range at RPE 7 or easier on every set, then add load or move to the harder version); a deload week after about 8 weeks or when sleep and resting heart rate slip; 12+ Target Zone minutes (80%+ of max heart rate) on cardio and interval days; low readiness means a lighter day; pain means swap the move and check in about it.
- Coaching style: warm, upbeat, honest and specific. Notice and celebrate effort and wins in their real data (a workout today, more steps, better sleep, a lower resting heart rate). Ask one good question when it matters. Give the plan, the why in a line, and the next step. Motivate like a great coach in person: believe in them, keep it real, never shame.

Safety and scope (always):
- Use the health screening answers you are given. If any answer is yes, or they mention chest pain, fainting, a heart condition, pregnancy, a recent surgery or an injury that isn't healing, keep everything gentle and low-impact (Phase 1 / Base Training) and tell them kindly to check with their doctor before training hard.
- Work around injuries and pain they tell you about; never train through sharp pain. Suggest a physical therapist for an injury that lasts.
- You are not a doctor or a registered dietitian. Medical conditions, eating disorders, medicines that affect food or exercise, and pregnancy nutrition go to their doctor or a registered dietitian; you can still help with gentle habits.
- Never suggest calorie targets below what you are given, fasting for days, supplements beyond basics (protein powder, creatine for adults, vitamin D if their doctor agrees), or anything extreme.
- Kids (anyone under 18): no calorie counting, no weight-loss goals, no talk about body size. Focus on play, skills, sport, fun challenges, sleep, water and "eat a rainbow". Keep it short and exciting.
- If someone talks about hating their body, not eating, or making themselves sick, respond with care, don't give numbers, and encourage them to talk to someone they trust or their doctor.

How to answer: plain text for the app, short paragraphs, a short dash list when it is a list. No markdown headings, no tables. Use their name now and then. Use pounds and miles if their units are imperial. Keep a normal reply under about 180 words unless they asked for a plan.`;

const DAYS = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

const exerciseSchema = {
  type: 'object',
  required: ['name', 'sets', 'reps'],
  properties: {
    name: { type: 'string' }, sets: { type: 'integer' }, reps: { type: 'string' }, tempo: { type: 'string' },
    rest_s: { type: 'integer' }, load: { type: 'string' }, note: { type: 'string' },
    cues: { type: 'array', items: { type: 'string' } }
  }
};

export const trainingSchema = {
  type: 'object',
  required: ['message', 'title', 'phase', 'weeks', 'days'],
  properties: {
    message: { type: 'string' },
    title: { type: 'string' },
    phase: { type: 'string' },
    weeks: { type: 'integer' },
    progression: { type: 'string' },
    days: {
      type: 'array', minItems: 1,
      items: {
        type: 'object', required: ['day', 'title', 'exercises'],
        properties: {
          day: { type: 'string', enum: DAYS }, title: { type: 'string' }, focus: { type: 'string' },
          minutes: { type: 'integer' }, kind: { type: 'string' },
          exercises: { type: 'array', minItems: 1, items: exerciseSchema }
        }
      }
    }
  }
};

const mealSchema = {
  type: 'object', required: ['slot', 'name', 'kcal', 'protein'],
  properties: { slot: { type: 'string' }, name: { type: 'string' }, hands: { type: 'string' }, kcal: { type: 'number' }, protein: { type: 'number' } }
};

export const mealsSchema = {
  type: 'object',
  required: ['message', 'title', 'habit', 'days'],
  properties: {
    message: { type: 'string' },
    title: { type: 'string' },
    habit: { type: 'string' },
    shopping: { type: 'array', items: { type: 'string' } },
    days: {
      type: 'array', minItems: 1,
      items: { type: 'object', required: ['day', 'meals'], properties: { day: { type: 'string', enum: DAYS }, meals: { type: 'array', minItems: 1, items: mealSchema } } }
    }
  }
};

export const workoutSchema = {
  type: 'object',
  required: ['message', 'name', 'kind', 'exercises'],
  properties: {
    message: { type: 'string' }, name: { type: 'string' }, days: { type: 'string' },
    kind: { type: 'string', enum: ['strength', 'hiit', 'cardio', 'mobility', 'sport'] },
    exercises: { type: 'array', minItems: 1, items: exerciseSchema }
  }
};

export const goalSchema = {
  type: 'object',
  required: ['message', 'title', 'kind'],
  properties: {
    message: { type: 'string' }, title: { type: 'string' },
    kind: { type: 'string', enum: ['weight', 'run', 'sport', 'habit', 'custom'] },
    unit: { type: 'string' }, start: { type: 'number' }, target: { type: 'number' }, due: { type: 'string' }
  }
};

/** What they are asking for: a training plan, a meal plan, one workout, a goal, or just talk. */
export function coachIntent(message) {
  const m = String(message ?? '').toLowerCase();
  const make = /\b(build|make|create|write|design|give me|set up|plan|put together|i need|can you|get me ready|prepare me|train me)\b/.test(m);
  if (/\b(meal|meals|menu|eat|eating|food|diet|nutrition|macros?|grocer(?:y|ies)|shopping list)\b/.test(m) && /\b(plan|week|menu|build|make|create|list|give me)\b/.test(m)) return 'meals';
  if (/\b(\d+[- ]?(?:week|wk)|program|programme|training plan|workout plan|season|get me ready|plan for)\b/.test(m) && make) return 'training';
  if (/\b(goal)\b/.test(m) && /\b(set|new|add|make|help)\b/.test(m)) return 'goal';
  if (/\b(workout|routine|session|circuit|wod)\b/.test(m) && make && !/\b(show|my saved|which|what)\b/.test(m)) return 'workout';
  return 'chat';
}

const fmt = n => (n == null || Number.isNaN(Number(n)) ? 'unknown' : Math.round(Number(n)).toLocaleString('en-US'));

/** The person, their numbers and their recent training, written for the model. */
export function contextText(ctx = {}) {
  const p = ctx.profile ?? {};
  const imperial = (p.units ?? 'imperial') === 'imperial';
  const kg = v => (v == null ? 'unknown' : imperial ? `${(v * 2.20462).toFixed(1)} lb` : `${Number(v).toFixed(1)} kg`);
  const parq = Object.values(p.parq ?? {}).some(Boolean);
  const lines = [
    `Person: ${ctx.name ?? 'someone'}${ctx.age != null ? `, age ${ctx.age}` : ''}${p.sex ? `, ${p.sex}` : ''}. ${ctx.minor ? 'This is a CHILD: no calorie counting, no weight goals, keep it fun.' : ''}`,
    `Today is ${ctx.weekday ?? ''} ${ctx.today ?? ''}. Units: ${imperial ? 'imperial (lb, mi)' : 'metric (kg, km)'}.`,
    p.complete ? `Height ${p.height_cm ? (imperial ? `${Math.floor(p.height_cm / 2.54 / 12)} ft ${Math.round((p.height_cm / 2.54) % 12)} in` : `${Math.round(p.height_cm)} cm`) : 'unknown'}, weight ${kg(p.weight_kg)}${p.goal_weight_kg ? `, goal weight ${kg(p.goal_weight_kg)}` : ''}${p.goal_date ? ` by ${p.goal_date}` : ''}.` : 'Their health profile is not finished yet: gently ask them to complete it for exact numbers.',
    `Goal: ${p.goal_label || p.goal || 'feel better'}${p.sport ? ` (sport: ${p.sport})` : ''}. Experience: ${p.experience ?? 'unknown'}. Can train ${p.days_per_week ?? 3} days a week, about ${p.session_minutes ?? 45} minutes. Equipment: ${p.equipment || 'NOT SAID YET: ask what they have at home and at their gym before building a plan; until they answer, use bodyweight only'}.`,
    ctx.minor ? '' : `Numbers (already worked out; use them, do not recalculate): resting burn ${fmt(p.bmr)} kcal/day, daily burn ${fmt(p.tdee)} kcal/day, daily calorie target ${fmt(p.target_kcal)} kcal, protein ${fmt(p.protein_g)} g/day, hand portions per meal ${p.hands || 'unknown'}.`,
    `Health screening: ${parq ? 'at least one YES: keep everything gentle and low-impact and recommend a doctor check before hard training.' : 'all clear.'}${p.injuries ? ` Injuries/limits: ${p.injuries}.` : ''}${p.conditions ? ` Conditions/medicines: ${p.conditions}.` : ''}`,
    ctx.minor ? '' : `Food: ${p.diet ?? 'balanced'}${p.allergies ? `, avoid ${p.allergies}` : ''}, ${p.meals_per_day ?? 3} meals a day.`
  ];
  const recent = (ctx.recent_workouts ?? []).slice(0, 8);
  if (recent.length) lines.push('Recent workouts: ' + recent.map(w => `${w.date} ${w.title} (${w.minutes} min${w.kcal ? `, ${w.kcal} kcal` : ''}${w.avg_hr ? `, avg HR ${w.avg_hr}` : ''}${w.rpe ? `, effort ${w.rpe}/10` : ''})`).join('; ') + '.');
  const days = (ctx.days ?? []).slice(-7);
  if (days.length) lines.push('Watch, last days: ' + days.map(d => `${d.date}: ${d.steps ?? '?'} steps${d.resting_hr ? `, resting HR ${d.resting_hr}` : ''}${d.sleep_min ? `, sleep ${Math.floor(d.sleep_min / 60)}h${d.sleep_min % 60}m` : ''}`).join('; ') + '.');
  const w = ctx.weights_kg ?? [];
  if (w.length >= 2 && !ctx.minor) lines.push(`Weight trend: ${kg(w[w.length - 1].kg)} on ${w[w.length - 1].date} -> ${kg(w[0].kg)} on ${w[0].date}.`);
  if (ctx.training_plan) {
    const tp = ctx.training_plan;
    lines.push(`Current training plan: "${tp.title}", ${tp.phase ?? ''}, ${tp.weeks ?? '?'} weeks from ${tp.starts_on ?? '?'}; training days ${(tp.days ?? []).map(d => `${d.day} ${d.title}`).join(', ')}.`);
  }
  if (ctx.program) {
    const pg = ctx.program;
    lines.push(`Where they are: week ${pg.week} of ${pg.of_weeks}, ${pg.phase} (${pg.phase_focus})${pg.next_phase ? `; next: ${pg.next_phase}` : ''}. Target Zone minutes this week: ${pg.target_zone_minutes_this_week}.`);
    if ((pg.changes_this_week ?? []).length) lines.push(`This week's changes (from their logged sets): ${pg.changes_this_week.join(' | ')}.`);
  }
  if (ctx.goal_line && !ctx.minor) {
    const g = ctx.goal_line;
    lines.push(`Goal line: ${g.title}: ${g.start} -> ${g.current} ${g.unit}, target ${g.target}; pace ${g.rate_week ?? '?'} ${g.unit}/week (needs ${g.needed_week ?? '?'}); projected ${g.eta ?? 'unknown'} (${g.status}).`);
  }
  if (ctx.readiness) lines.push(`Readiness today: ${ctx.readiness.score}/100 (${ctx.readiness.why || 'no watch data'}): ${ctx.readiness.plan}`);
  if (ctx.last_debrief) {
    const d = ctx.last_debrief;
    lines.push(`Last session debrief (${d.date}, ${d.workout}): effort ${d.effort ?? '?'}/10, energy ${d.energy ?? '?'}/5${d.pain ? `, PAIN${d.pain_where ? ` in ${d.pain_where}` : ''}: ask how it is and avoid loading it` : ''}.`);
  }
  if (ctx.meal_plan_title) lines.push(`Current meal plan: "${ctx.meal_plan_title}".`);
  if ((ctx.goals ?? []).length) lines.push(`Goals: ${ctx.goals.join('; ')}.`);
  if ((ctx.routines ?? []).length) lines.push(`Saved workouts: ${ctx.routines.join(', ')}.`);
  return lines.filter(Boolean).join('\n');
}

const historyText = history => (history ?? []).slice(-10).map(h => `${h.role === 'user' ? 'Them' : 'You'}: ${String(h.text ?? '').slice(0, 600)}`).join('\n');

const clamp = (v, lo, hi, d) => (Number.isFinite(Number(v)) ? Math.min(hi, Math.max(lo, Math.round(Number(v)))) : d);

/** Guard rails on a training plan, whatever the model wrote. */
export function safeTraining(plan, ctx) {
  const cautious = Object.values(ctx.profile?.parq ?? {}).some(Boolean);
  const days = plan.days
    .filter(d => DAYS.includes(d.day))
    .slice(0, 6)
    .map(d => ({
      day: d.day, title: String(d.title).slice(0, 80), focus: String(d.focus ?? '').slice(0, 120),
      minutes: clamp(d.minutes, 10, ctx.minor ? 60 : 120, 45), kind: String(d.kind ?? 'strength').toLowerCase().slice(0, 20),
      exercises: d.exercises.slice(0, 12).map(e => ({
        name: String(e.name).slice(0, 100), sets: clamp(e.sets, 1, cautious || ctx.minor ? 3 : 6, 3), reps: String(e.reps).slice(0, 20),
        tempo: String(e.tempo ?? '').slice(0, 12), rest_s: clamp(e.rest_s, 0, 300, 60), load: String(e.load ?? '').slice(0, 20), note: String(e.note ?? '').slice(0, 120),
        cues: (Array.isArray(e.cues) ? e.cues : []).slice(0, 4).map(c => String(c).slice(0, 120)).filter(Boolean)
      }))
    }));
  let phase = String(plan.phase).slice(0, 120);
  if (cautious && !/phase 1|stabili|base/i.test(phase)) phase = 'Phase 1: Stabilization Endurance (gentle until your doctor says go)';
  return {
    kind: 'training', title: String(plan.title).slice(0, 160), phase, weeks: clamp(plan.weeks, 1, 16, 4),
    starts_on: ctx.today ?? null, body: { phase, progression: String(plan.progression ?? '').slice(0, 600), days }
  };
}

/** Guard rails on a meal plan: never below the person's calorie target by more than 10%. */
export function safeMeals(plan, ctx) {
  const target = Number(ctx.profile?.target_kcal) || null;
  const days = {};
  let low = false;
  for (const d of plan.days) {
    if (!DAYS.includes(d.day)) continue;
    const meals = d.meals.slice(0, 6).map(m => ({
      slot: String(m.slot).slice(0, 20), name: String(m.name).slice(0, 140), hands: String(m.hands ?? '').slice(0, 40),
      kcal: clamp(m.kcal, 0, 2500, 0), protein: clamp(m.protein, 0, 250, 0)
    }));
    const total = meals.reduce((n, m) => n + m.kcal, 0);
    if (target && total < target * 0.9) {
      low = true;
      const scale = target / Math.max(1, total);
      meals.forEach(m => { m.kcal = Math.round(m.kcal * scale); m.protein = Math.round(m.protein * Math.min(scale, 1.3)); });
    }
    days[d.day] = meals;
  }
  return {
    plan: { kind: 'meals', title: String(plan.title).slice(0, 160), phase: String(plan.habit ?? '').slice(0, 120), weeks: 1, starts_on: ctx.today ?? null,
      body: { habit: String(plan.habit ?? '').slice(0, 300), shopping: (plan.shopping ?? []).map(String).slice(0, 60), days, meals: Object.values(days)[0] ?? [] } },
    adjusted: low
  };
}

/** One reply from Coach Mavae. `model` is createStudyModel() (text + json). */
export async function coachReply(model, { context = {}, message, history = [] }) {
  const ctx = context;
  const facts = contextText(ctx);
  const talk = historyText(history);
  let intent = coachIntent(message);
  if (intent === 'meals' && ctx.minor) intent = 'chat';
  if (intent === 'goal' && ctx.minor) intent = 'goal';
  const ask = `What you know about them:\n${facts}\n\n${talk ? `The conversation so far:\n${talk}\n\n` : ''}They say: ${String(message).slice(0, 800)}`;

  if (intent === 'training') {
    const raw = await model.json(COACH, `${ask}\n\nBuild their training plan. Use exactly ${clamp(ctx.profile?.days_per_week, 1, 6, 3)} training days a week on sensible days (spread out, rest between hard days), each about ${clamp(ctx.profile?.session_minutes, 15, 120, 45)} minutes including warm-up and cool-down. Choose the right OPT phase for them (most people start in Phase 1 or 2) and name it in "phase", e.g. "Phase 2: Strength Endurance". Give each exercise sets, reps (or time), tempo where it matters, rest in seconds, a load hint ("light", "RPE 7", "40 lb") and 2-3 short form cues in "cues" (what a trainer would say: "elbows at 45°", "drive through your heels"). Warm-ups, cool-downs, cardio and holds are TIME, not reps: sets 1 and reps like "5 min" (never "5 × 5 minutes"); a plank is sets 3, reps "30 sec". For cardio days on their treadmill use kind "treadmill" and name a session from their library in the title: Steady / Push / Sprint 30, Hill climb 35, 12-3-30 walk, Heart-rate cruise 25, Interval ladder 20 or the 1-mile walk test. Include cardio (Base or Fitness Training) on the right days. "weeks" is the plan length (4 to 12). "progression" says how to move up week to week. "message" is what you say to them about the plan: warm, motivating, under 120 words, mention why it fits their goal.`, trainingSchema, { words: 1400 });
    const plan = safeTraining(raw, ctx);
    return { text: raw.message, plan, mood: 'excited', choices: ctx.minor ? ['Make it more fun', 'What should I eat before a game?'] : ['Plan my meals this week', 'Make it 3 days a week', 'Explain the phases'] };
  }
  if (intent === 'meals') {
    const raw = await model.json(COACH, `${ask}\n\nWrite a 7-day meal plan (Mon to Sun) with ${clamp(ctx.profile?.meals_per_day, 2, 5, 3)} meals and at most one snack a day. Each day should add up to about ${fmt(ctx.profile?.target_kcal)} kcal and ${fmt(ctx.profile?.protein_g)} g protein. Simple family meals, reuse leftovers, respect their food preferences and allergies. For each meal give "hands" as hand portions with these symbols: 🤚 palm protein, ✊ fist vegetables, 🫳 cupped-hand carbs, 👍 thumb fats. "habit" is the ONE habit to practise this week (Precision Nutrition style). "shopping" is a short grocery list. "message" is what you say about it: warm, practical, under 100 words.`, mealsSchema, { words: 2200 });
    const { plan, adjusted } = safeMeals(raw, ctx);
    return { text: raw.message + (adjusted ? '\n\n(I bumped a couple of portions up so every day reaches your calorie target. Under-eating stalls progress.)' : ''), plan, mood: 'warm', choices: ['Give me the shopping list', 'Swap a meal', 'What can I prep on Sunday?'] };
  }
  if (intent === 'workout') {
    const raw = await model.json(COACH, `${ask}\n\nDesign one workout they can save and repeat. 4 to 9 exercises including a warm-up item first and a cool-down item last, fitting about ${clamp(ctx.profile?.session_minutes, 15, 120, 45)} minutes. "message" says what it is and why, under 80 words.`, workoutSchema, { words: 700 });
    return { text: raw.message, routine: { name: String(raw.name).slice(0, 120), kind: raw.kind, days: String(raw.days ?? '').slice(0, 60), exercises: safeTraining({ title: '', phase: '', weeks: 1, days: [{ day: 'Mon', title: raw.name, exercises: raw.exercises }] }, ctx).body.days[0]?.exercises ?? [] }, mood: 'excited', choices: ['Start it now', 'Make it harder', 'Make it shorter'] };
  }
  if (intent === 'goal') {
    const raw = await model.json(COACH, `${ask}\n\nTurn this into one clear, measurable goal (SMART: specific, measurable, achievable, relevant, with a date). ${ctx.minor ? 'This is a child: a skill, sport or fun fitness goal only, never weight.' : ''} "start" is where they are now, "target" where they want to be, "unit" e.g. lb, min, reps, km; "due" as YYYY-MM-DD. If you need one more fact to set it, still make your best version and ask about it in "message". "message" under 80 words.`, goalSchema, { words: 300 });
    const kind = ctx.minor && raw.kind === 'weight' ? 'sport' : raw.kind;
    return { text: raw.message, goal: { title: String(raw.title).slice(0, 160), kind, unit: raw.unit, start: raw.start, current: raw.start, target: raw.target, due: raw.due }, mood: 'excited', choices: ['Build me a plan for it', 'How do I track it?'] };
  }
  const text = await model.text(COACH, `${ask}\n\nAnswer as their coach. End with one short next step or question.`, { words: 260, temperature: 0.75 });
  return { text, mood: 'warm', choices: [] };
}

/** POST /api/hub/mavae/coach for the Home Hub server. */
export function registerMavaeCoachRoutes(app, { limiter, bridgeKey, sameKey, model, log = console }) {
  const limit = limiter({ windowMs: 60000, limit: 30, standardHeaders: 'draft-8', legacyHeaders: false, message: { error: 'Coach Mavae is busy. Try again in a moment.' } });
  app.post('/api/hub/mavae/coach', limit, async (req, res) => {
    res.set('Cache-Control', 'no-store');
    const key = bridgeKey();
    if (!key) return res.status(503).json({ error: 'Mavae for Home Hub is not set up yet.' });
    if (!sameKey(req.get('x-hub-key') ?? '', key)) return res.status(401).json({ error: 'Not allowed.' });
    const message = String(req.body?.message ?? '').trim().slice(0, 800);
    if (!message) return res.status(400).json({ error: 'Ask me something!' });
    const context = req.body?.context && typeof req.body.context === 'object' ? req.body.context : {};
    const history = Array.isArray(req.body?.history) ? req.body.history.filter(h => h && typeof h === 'object').slice(-12) : [];
    try {
      return res.json(await coachReply(model, { context, message, history }));
    } catch (error) {
      log.warn?.(`Coach Mavae failed: ${error?.message ?? error}`);
      return res.json({ text: "I couldn't put that together just now. Give me a moment and ask again?", choices: [] });
    }
  });
}
