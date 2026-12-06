import assert from 'node:assert/strict';
import test from 'node:test';
import { coachIntent, coachReply, contextText, registerMavaeCoachRoutes, safeMeals, safeTraining } from './mavae-coach.mjs';
import { scriptedModel } from './mavae-study-model.mjs';

const adult = {
  name: 'Mykal', age: 40, minor: false, today: '2026-12-07', weekday: 'Mon',
  profile: { complete: true, units: 'imperial', sex: 'male', height_cm: 180, weight_kg: 100, goal_weight_kg: 90, goal: 'lose_fat', goal_label: 'Lose 22 lb',
    bmr: 1925, tdee: 2647, target_kcal: 2100, protein_g: 158, hands: '🤚🤚 ✊✊ 🫳 👍👍', days_per_week: 3, session_minutes: 45, experience: 'regular', parq: { 0: false }, diet: 'balanced', meals_per_day: 3 },
  recent_workouts: [{ date: '2026-12-05', title: 'Evening run', minutes: 34, kcal: 412, avg_hr: 151 }],
  days: [{ date: '2026-12-05', steps: 9412, resting_hr: 58, sleep_min: 432 }],
};
const ex = (name, extra = {}) => ({ name, sets: 3, reps: '12', tempo: '4/2/1', rest_s: 60, ...extra });

test('intent: plans, meals, workouts, goals and chat', () => {
  assert.equal(coachIntent('Build me a 12-week plan'), 'training');
  assert.equal(coachIntent('Get me ready for soccer season'), 'training');
  assert.equal(coachIntent('Plan my meals this week'), 'meals');
  assert.equal(coachIntent('Make me a 20 minute HIIT workout'), 'workout');
  assert.equal(coachIntent('Help me set a new goal'), 'goal');
  assert.equal(coachIntent("I'm sore, what should I do today?"), 'chat');
  assert.equal(coachIntent('Show me my saved workouts'), 'chat');
});

test('context gives her the numbers and the safety picture', () => {
  const text = contextText(adult);
  assert.match(text, /daily calorie target 2,100 kcal/);
  assert.match(text, /goal weight 198\.4 lb/);
  assert.match(text, /all clear/);
  assert.match(text, /Evening run \(34 min/);
  const kid = contextText({ ...adult, minor: true, profile: { ...adult.profile, parq: { 5: true } } });
  assert.match(kid, /CHILD/);
  assert.doesNotMatch(kid, /calorie target/);
  assert.match(kid, /at least one YES/);
});

test('a training plan is checked and saved in the shape the Hub expects', async () => {
  const model = scriptedModel([{ message: 'Here we go!', title: 'Fat loss 12 weeks', phase: 'Phase 2: Strength Endurance', weeks: 40, progression: 'Add a set',
    days: [{ day: 'Mon', title: 'Full body A', minutes: 45, exercises: [ex('Goblet squat', { sets: 9 })] }] }]);
  const r = await coachReply(model, { context: adult, message: 'Build me a 12-week plan' });
  assert.equal(r.text, 'Here we go!');
  assert.equal(r.plan.kind, 'training');
  assert.equal(r.plan.weeks, 16);                 // clamped
  assert.equal(r.plan.body.days[0].exercises[0].sets, 6);
  assert.match(model.calls[0].system, /NASM OPT model/);
  assert.match(model.calls[0].prompt, /exactly 3 training days/);
});

test('a day that is not a weekday is dropped', () => {
  const plan = safeTraining({ title: 'P', phase: 'Phase 1', weeks: 4, days: [{ day: 'Mon', title: 'A', exercises: [ex('Squat')] }, { day: 'Funday', title: 'B', exercises: [ex('Lunge')] }] }, adult);
  assert.deepEqual(plan.body.days.map(d => d.day), ['Mon']);
});

test('a yes on the health screening keeps the plan gentle', () => {
  const plan = safeTraining({ title: 'P', phase: 'Phase 4: Maximal Strength', weeks: 4, days: [{ day: 'Mon', title: 'Heavy', exercises: [ex('Deadlift', { sets: 6 })] }] },
    { ...adult, profile: { ...adult.profile, parq: { 0: true } } });
  assert.match(plan.phase, /Phase 1/);
  assert.equal(plan.body.days[0].exercises[0].sets, 3);
});

test('meal plans never fall short of the calorie target', () => {
  const { plan, adjusted } = safeMeals({ title: 'Week 1', habit: 'Eat slowly', days: [{ day: 'Mon', meals: [{ slot: 'Lunch', name: 'Salad', kcal: 900, protein: 40 }, { slot: 'Dinner', name: 'Fish', kcal: 600, protein: 40 }] }] }, adult);
  assert.ok(adjusted);
  assert.ok(plan.body.days.Mon.reduce((n, m) => n + m.kcal, 0) >= 2090);
  assert.equal(plan.kind, 'meals');
});

test('kids never get a meal plan or a weight goal', async () => {
  const kid = { ...adult, name: 'Avery', age: 10, minor: true };
  const chat = scriptedModel(['Fuel up with a banana and water before your game!']);
  const r = await coachReply(chat, { context: kid, message: 'Plan my meals this week' });
  assert.equal(r.plan, undefined);
  assert.equal(chat.calls[0].kind, 'text');
  const goal = scriptedModel([{ message: 'Go!', title: 'Lose 5 lb', kind: 'weight', unit: 'lb', start: 70, target: 65 }]);
  const g = await coachReply(goal, { context: kid, message: 'Help me set a new goal' });
  assert.equal(g.goal.kind, 'sport');
});

test('route checks the Hub key', async () => {
  const routes = {};
  const app = { post: (path, _limit, fn) => { routes[path] = fn; } };
  registerMavaeCoachRoutes(app, { limiter: () => null, bridgeKey: () => 'k'.repeat(30), sameKey: (a, b) => a === b, model: scriptedModel(['Nice work today!']) });
  const call = async (key, body) => {
    const out = {};
    const res = { set() {}, status(c) { out.code = c; return this; }, json(b) { out.body = b; return this; } };
    await routes['/api/hub/mavae/coach']({ get: () => key, body }, res);
    return out;
  };
  assert.equal((await call('nope', { message: 'hi' })).code, 401);
  const ok = await call('k'.repeat(30), { message: 'How am I doing?', context: adult });
  assert.equal(ok.body.text, 'Nice work today!');
});
