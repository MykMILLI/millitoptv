// Mavae's model runs one request at a time on the AI server. People talking to
// her come first: background writing (class syllabi, lesson plans, stories
// written ahead) waits until chat has been quiet for a moment, and a background
// answer already being written is stopped (and redone later) the moment
// someone asks her something.
//
//   inBackground(() => study.build(...))              everything inside is background work
//   const out = await modelCall(signal => fetch(...))  in background work: waits, and retries if cut short
//   app.use(chatPaths, interactiveRequests)           chat routes count as someone talking
import { AsyncLocalStorage } from 'node:async_hooks';

const context = new AsyncLocalStorage();
const running = new Set();
let active = 0;
let lastActive = 0;

export const QUIET_MS = Math.max(1000, Number(process.env.MAVAE_BACKGROUND_QUIET_MS) || 8000);

export class Preempted extends Error {
  constructor() { super('Background model work paused: someone is talking to Mavae.'); this.name = 'Preempted'; }
}

/** Runs `fn` (and everything it starts) as background model work. */
export const inBackground = fn => context.run({ background: true }, fn);
export const isBackground = () => context.getStore()?.background === true;

/** Someone started talking to Mavae: background answers in progress stop now. */
export function interactiveStart() {
  active++;
  lastActive = Date.now();
  for (const controller of running) controller.abort(new Preempted());
}

export function interactiveEnd() {
  active = Math.max(0, active - 1);
  lastActive = Date.now();
}

/** Counts a chat request as "someone is talking" from its start until it is answered or dropped. */
export function interactiveRequests(_req, res, next) {
  interactiveStart();
  let ended = false;
  const end = () => { if (!ended) { ended = true; interactiveEnd(); } };
  res.on('finish', end);
  res.on('close', end);
  next();
}

const sleep = ms => new Promise(resolve => setTimeout(resolve, ms));

async function waitForQuiet() {
  for (;;) {
    const wait = active > 0 ? 500 : QUIET_MS - (Date.now() - lastActive);
    if (wait <= 0) return;
    await sleep(Math.min(wait, 2000));
  }
}

/**
 * One call to the model. Background work waits for quiet and is retried if a
 * chat cuts it short; anything else counts as someone talking to Mavae.
 * `call(signal)` must pass `signal` to its fetch.
 */
export async function modelCall(call) {
  if (!isBackground()) {
    interactiveStart();
    try { return await call(null); } finally { interactiveEnd(); }
  }
  for (;;) {
    await waitForQuiet();
    const controller = new AbortController();
    running.add(controller);
    try {
      return await call(controller.signal);
    } catch (error) {
      if (controller.signal.reason instanceof Preempted) continue;
      throw error;
    } finally {
      running.delete(controller);
    }
  }
}

/** For tests. */
export const priorityState = () => ({ active, running: running.size, lastActive });
