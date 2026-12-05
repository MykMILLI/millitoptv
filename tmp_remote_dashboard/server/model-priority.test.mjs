import test from 'node:test';
import assert from 'node:assert/strict';

process.env.MAVAE_BACKGROUND_QUIET_MS = '1000';
const { inBackground, interactiveEnd, interactiveStart, modelCall, priorityState } = await import('./model-priority.mjs');
const { answeredAtHome } = await import('./hub-mavae-routes.mjs');
const sleep = ms => new Promise(r => setTimeout(r, ms));

test('someone talking to Mavae stops background writing, which waits for quiet and then starts again', async () => {
  let attempts = 0;
  const started = [];
  const job = inBackground(() => modelCall(signal => new Promise((resolve, reject) => {
    attempts++;
    started.push(Date.now());
    if (attempts === 1) signal.addEventListener('abort', () => reject(new Error('aborted')));
    else resolve(`written on try ${attempts}`);
  })));
  await sleep(50);
  assert.equal(priorityState().running, 1, 'the background answer is being written');
  interactiveStart();
  await sleep(300);
  assert.equal(attempts, 1, 'nothing new starts while she is answering a chat');
  const chatEnded = Date.now();
  interactiveEnd();
  assert.equal(await job, 'written on try 2');
  assert.ok(started[1] - chatEnded >= 950, 'it waited for a quiet moment after the chat');
});

test('a chat call is never held back', async () => {
  const before = priorityState().active;
  const reply = await modelCall(async signal => { assert.equal(signal, null); assert.equal(priorityState().active, before + 1); return 'hi'; });
  assert.equal(reply, 'hi');
  assert.equal(priorityState().active, before);
});

test('weather questions use the house weather Home Hub sends instead of a web search', () => {
  const home = { today: ["It's Friday, December 5, 1:40 AM.", 'Weather now in Columbus (from the Weather page): It is 31 degrees Fahrenheit with clear sky.'] };
  assert.equal(answeredAtHome("Hi Mavae, what's the weather like today?", home), true);
  assert.equal(answeredAtHome('Do I need a jacket?', home), true);
  assert.equal(answeredAtHome("what's the weather like today?", { today: [] }), false, 'no house weather: she still searches');
  assert.equal(answeredAtHome('who won the game tonight', home), false);
});
