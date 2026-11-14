import { createHash } from 'node:crypto';
import { rateLimit } from 'express-rate-limit';
import { askOllama, askPerplexitySports } from './ai-provider.mjs';
import { askMavaePlan, validateMavaePlan } from './ai-planner.mjs';

export function validateMessages(body) {
  const messages = body?.messages;
  if (!Array.isArray(messages) || messages.length < 1 || messages.length > 8) return null;
  const result = [];
  let chars = 0;
  for (let i = 0; i < messages.length; i++) {
    const item = messages[i];
    const expectedRole = i % 2 === 0 ? 'user' : 'assistant';
    if (!item || item.role !== expectedRole || typeof item.text !== 'string') return null;
    const text = item.text.trim();
    if (!text || text.length > 4000) return null;
    chars += text.length;
    if (chars > 12000) return null;
    result.push({role: item.role, text});
  }
  if (result.at(-1).role !== 'user') return null;
  return result;
}

export function registerAiRoutes(app, pool, {
  provider = askOllama,
  planner = askMavaePlan,
  sportsProvider = askPerplexitySports,
  enabled = () => process.env.MILLITOP_AI_ENABLED === 'true'
} = {}) {
  const preAuthLimit = rateLimit({windowMs: 60000, limit: 30,
    standardHeaders: 'draft-8', legacyHeaders: false,
    message: {error: 'Too many AI requests. Try again later.'}});
  const deviceLimit = rateLimit({windowMs: 60000, limit: 6,
    keyGenerator: req => req.aiDevice.id,
    standardHeaders: 'draft-8', legacyHeaders: false,
    message: {error: 'AI request limit reached. Try again shortly.'}});
  // Instance-local concurrency limit. Revisit with shared quotas before scaling.
  let inFlight = 0;
  const activeDevices = new Set();

  async function authenticate(req, res, next) {
    const match = /^Bearer (mtv_[A-Za-z0-9_-]{43})$/.exec(req.get('authorization') ?? '');
    if (!match) return res.status(401).json({error: 'Device authentication required.'});
    try {
      // Same credential, device and household conditions as the supplied heartbeat.
      const result = await pool.query(`
        SELECT d.id, d.household_id
        FROM millitop_tv.device_credentials c
        JOIN millitop_tv.devices d ON d.id = c.device_id
        JOIN millitop_tv.households h ON h.id = d.household_id
        WHERE c.token_hash = $1
          AND c.revoked_at IS NULL
          AND (c.expires_at IS NULL OR c.expires_at > now())
          AND d.revoked_at IS NULL AND h.active = true
        LIMIT 1`, [createHash('sha256').update(match[1]).digest('hex')]);
      if (!result.rowCount) return res.status(401).json({error: 'Device credential is invalid or revoked.'});
      req.aiDevice = result.rows[0];
      next();
    } catch { return res.status(503).json({error: 'Device access could not be verified.'}); }
  }

  app.post('/api/device/ai/chat', preAuthLimit, authenticate, deviceLimit,
    async (req, res) => {
      res.set('Cache-Control', 'no-store');
      if (!enabled()) return res.status(503).json({error: 'MILLITOP AI is not enabled.'});
      const task = req.body?.task ?? 'chat';
      if (!['chat', 'plan'].includes(task)) {
        return res.status(400).json({error: 'Unsupported AI task.'});
      }
      const messages = validateMessages(req.body);
      if (!messages) return res.status(400).json({error: 'Invalid or oversized AI conversation.'});
      if (inFlight >= 1 || activeDevices.has(req.aiDevice.id)) {
        return res.status(429).json({error: 'AI is busy. Please try again shortly.'});
      }
      inFlight++;
      activeDevices.add(req.aiDevice.id);
      try {
        if (task === 'plan') {
          const plan = validateMavaePlan(await planner(messages));
          return res.json({plan, mode: 'local_plan', actionsEnabled: false});
        }
        const result = await provider(messages);
        return res.json({...result, mode: 'local_chat', actionsEnabled: false});
      } catch {
        // No request bodies, credentials, provider output or raw errors in logs.
        return res.status(502).json({error: 'AI could not complete this request. Please retry.'});
      } finally {
        inFlight--;
        activeDevices.delete(req.aiDevice.id);
      }
    });

  app.post('/api/device/ai/sports', preAuthLimit, authenticate, deviceLimit,
    async (req, res) => {
      res.set('Cache-Control', 'no-store');
      if (!enabled()) return res.status(503).json({error: 'MILLITOP AI is not enabled.'});
      const query = req.body?.query;
      const timeZone = req.body?.timeZone;
      if (typeof query !== 'string' || !query.trim() || query.length > 400) {
        return res.status(400).json({error: 'Sports query is required.'});
      }
      if (timeZone != null &&
          (typeof timeZone !== 'string' || timeZone.length > 120 || !/^[A-Za-z0-9_+\-/:]+$/.test(timeZone))) {
        return res.status(400).json({error: 'Invalid time zone.'});
      }
      if (inFlight >= 1 || activeDevices.has(req.aiDevice.id)) {
        return res.status(429).json({error: 'AI is busy. Please try again shortly.'});
      }
      inFlight++;
      activeDevices.add(req.aiDevice.id);
      try {
        const result = await sportsProvider(query.trim(), {timeZone: timeZone?.trim() || 'UTC'});
        if (typeof result?.summary !== 'string' ||
            !Array.isArray(result?.events) ||
            !Array.isArray(result?.sources)) {
          throw new Error('Invalid sports provider response');
        }
        return res.json({
          summary: result.summary.slice(0, 4000),
          events: result.events.slice(0, 12),
          sources: result.sources.slice(0, 20)
        });
      } catch (error) {
        const message = String(error?.message ?? '');
        if (message.includes('key file not configured') ||
            message.includes('Invalid AI key')) {
          return res.status(503).json({error: 'Sports lookup is not configured on this server.'});
        }
        return res.status(502).json({error: 'Sports lookup failed. Please retry.'});
      } finally {
        inFlight--;
        activeDevices.delete(req.aiDevice.id);
      }
    });
}
