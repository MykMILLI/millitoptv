// Household sign-in emails (invites and password resets), sent over SMTP.
// Same workflow as Home Hub's member invites, branded for MILLITOP TV.
// SMTP settings come from the dashboard (Household logins > Email); the
// password is stored encrypted.
import { createCipheriv, createDecipheriv, hkdfSync, randomBytes } from 'node:crypto';
import { readFileSync } from 'node:fs';

export const INVITE_DAYS = 7;
export const RESET_HOURS = 2;

const escapeHtml = value =>
  String(value ?? '').replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' })[c]);

// ---------------------------------------------------------------- settings
export function loadMasterSecret({ env = process.env, read = readFileSync } = {}) {
  const explicit = env.ACCOUNT_SETTINGS_SECRET?.trim();
  if (explicit) return explicit;
  try {
    const value = read('/run/secrets/db_password', 'utf8').trim();
    if (value) return value;
  } catch {
    // fall through
  }
  throw new Error('Account settings secret unavailable: set ACCOUNT_SETTINGS_SECRET or mount db_password.');
}

export class SettingsSealer {
  constructor(master) {
    if (typeof master !== 'string' || master.length < 8) throw new Error('Settings secret is too short.');
    this.key = Buffer.from(hkdfSync('sha256', master, 'millitop-accounts-v1', 'settings', 32));
  }

  seal(value) {
    const iv = randomBytes(12);
    const cipher = createCipheriv('aes-256-gcm', this.key, iv);
    const body = Buffer.concat([cipher.update(JSON.stringify(value), 'utf8'), cipher.final()]);
    return Buffer.concat([iv, cipher.getAuthTag(), body]).toString('base64url');
  }

  open(text) {
    if (typeof text !== 'string' || text.length < 40 || !/^[A-Za-z0-9_-]+$/.test(text)) return null;
    try {
      const raw = Buffer.from(text, 'base64url');
      const decipher = createDecipheriv('aes-256-gcm', this.key, raw.subarray(0, 12));
      decipher.setAuthTag(raw.subarray(12, 28));
      return JSON.parse(Buffer.concat([decipher.update(raw.subarray(28)), decipher.final()]).toString('utf8'));
    } catch {
      return null;
    }
  }
}

export class AccountSettings {
  constructor(pool, sealer) {
    this.pool = pool;
    this.sealer = sealer;
  }

  async read(key) {
    const result = await this.pool.query(
      'SELECT value, secret_ct, updated_at FROM millitop_tv.account_settings WHERE key = $1',
      [key]
    );
    const row = result.rows[0];
    if (!row) return { value: null, secret: undefined };
    const value = { ...row.value, updatedAt: row.updated_at };
    let secret;
    if (row.secret_ct) {
      const opened = this.sealer.open(row.secret_ct);
      secret = opened?.secret;
      if (!opened) value.secretUnreadable = true;
    }
    return { value, secret };
  }

  /** secret: undefined keeps the stored one, null clears it. */
  async write(key, value, secret, adminId) {
    const keep = secret === undefined;
    const ct = keep || secret === null ? null : this.sealer.seal({ secret });
    await this.pool.query(
      `INSERT INTO millitop_tv.account_settings (key, value, secret_ct, updated_at, updated_by)
       VALUES ($1, $2::jsonb, $3, now(), $4)
       ON CONFLICT (key) DO UPDATE SET value = EXCLUDED.value,
         secret_ct = CASE WHEN $5 THEN millitop_tv.account_settings.secret_ct ELSE EXCLUDED.secret_ct END,
         updated_at = now(), updated_by = EXCLUDED.updated_by`,
      [key, JSON.stringify(value), ct, adminId ?? null, keep]
    );
  }

  async smtp() {
    const { value, secret } = await this.read('smtp');
    return value ? { ...value, password: secret } : null;
  }
}

/**
 * SMTP settings copied from Home Hub (tools/copy-homehub-email.ps1 writes
 * secrets/smtp.json on the dashboard server). Null when not copied yet.
 */
export function smtpFromFile({ read = readFileSync, path = '/run/secrets/smtp.json' } = {}) {
  let raw;
  try {
    raw = read(path, 'utf8');
  } catch {
    return null;
  }
  try {
    const value = JSON.parse(raw);
    if (!value || typeof value.host !== 'string' || !value.host.trim()) return null;
    const port = Number(value.port) || 587;
    const security = ['ssl', 'starttls', 'none'].includes(value.security)
      ? value.security
      : (port === 465 ? 'ssl' : 'starttls');
    return {
      enabled: value.enabled !== false,
      host: value.host.trim(),
      port,
      security,
      username: typeof value.username === 'string' && value.username.trim() ? value.username.trim() : null,
      password: typeof value.password === 'string' ? value.password : '',
      fromEmail: String(value.fromEmail ?? '').trim(),
      fromName: String(value.fromName ?? '').trim() || 'MILLITOP TV',
      replyTo: value.replyTo || null,
      source: String(value.source ?? 'Home Hub')
    };
  } catch {
    return null;
  }
}

// ---------------------------------------------------------------- emails
function layout({ eyebrow, heading, intro, steps, buttonLabel, link, note, footer, stepsTitle = 'Get started (about 1 minute)' }) {
  const stepsText = steps.map((step, i) => `  ${i + 1}. ${step}`);
  const text = [
    heading,
    '',
    intro,
    '',
    ...(steps.length ? [stepsTitle.toUpperCase(), ...stepsText, ''] : []),
    `${buttonLabel}: ${link}`,
    '',
    ...(note ? [note, ''] : []),
    footer,
    '',
    '- MILLITOP TV'
  ].join('\n');

  const stepsHtml = steps.map((step, i) =>
    `<tr><td style="vertical-align:top;padding:6px 12px 6px 0"><span style="display:inline-block;width:26px;height:26px;border-radius:13px;background:#8b5cf6;color:#fff;text-align:center;line-height:26px;font-weight:700;font-size:14px">${i + 1}</span></td>` +
    `<td style="padding:6px 0;color:#d9dbf2;font-size:15px;line-height:1.5">${escapeHtml(step)}</td></tr>`
  ).join('');

  const html = `<!doctype html>
<html><body style="margin:0;padding:0;background:#0b0c1f;font-family:Segoe UI,Arial,sans-serif;color:#e8e9f7">
<table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="background:#0b0c1f;padding:28px 12px">
<tr><td align="center">
<table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="max-width:560px;background:#15172e;border:1px solid #2a2d52;border-radius:18px;overflow:hidden">
<tr><td style="background:linear-gradient(135deg,#4c1d95,#8b5cf6 55%,#22d3ee);padding:26px 28px">
  <div style="font-size:13px;letter-spacing:.14em;text-transform:uppercase;color:#ede9fe;font-weight:800">MILLITOP TV</div>
  <div style="font-size:12px;letter-spacing:.06em;text-transform:uppercase;color:#ddd6fe;margin-top:2px">${escapeHtml(eyebrow)}</div>
  <div style="font-size:24px;font-weight:800;color:#ffffff;margin-top:10px;line-height:1.3">${escapeHtml(heading)}</div>
</td></tr>
<tr><td style="padding:24px 28px 6px">
  <div style="font-size:16px;color:#e8e9f7;line-height:1.5">${escapeHtml(intro)}</div>
  ${steps.length ? `<div style="font-size:16px;font-weight:700;color:#ffffff;margin:20px 0 6px">${escapeHtml(stepsTitle)}</div>
  <table role="presentation" cellpadding="0" cellspacing="0">${stepsHtml}</table>` : ''}
  <div style="text-align:center;margin:24px 0 8px">
    <a href="${escapeHtml(link)}" style="display:inline-block;background:#8b5cf6;color:#ffffff;text-decoration:none;font-weight:700;font-size:16px;padding:14px 28px;border-radius:12px">${escapeHtml(buttonLabel)}</a>
  </div>
  <div style="font-size:12px;color:#9a9cc0;text-align:center;word-break:break-all">Or copy this link: ${escapeHtml(link)}</div>
</td></tr>
${note ? `<tr><td style="padding:14px 28px 0"><div style="background:#1d2040;border:1px solid #2a2d52;border-radius:14px;padding:14px 16px;font-size:14px;color:#d9dbf2;line-height:1.5">${escapeHtml(note)}</div></td></tr>` : ''}
<tr><td style="padding:16px 28px 26px;font-size:13px;color:#9a9cc0;line-height:1.5">${escapeHtml(footer)}</td></tr>
</table>
</td></tr></table>
</body></html>`;
  return { text, html };
}

export function composeInvite({ name, householdName, invitedBy, inviteUrl, appUrl, owner = false }) {
  const who = name || 'there';
  const subject = owner
    ? `Your MILLITOP TV account for ${householdName} is ready`
    : `${invitedBy} invited you to MILLITOP TV`;
  const steps = [
    `Tap the "Join MILLITOP TV" button below (or copy the link into your browser). It works once, for ${INVITE_DAYS} days.`,
    'Check that the email shown is yours, then choose a password you will remember.',
    `Open MILLITOP TV on any TV, PC or phone (or go to ${appUrl}) and sign in with your email and password.`,
    'Pick your profile and start watching.'
  ];
  const { text, html } = layout({
    eyebrow: owner ? 'Your household account' : 'Household invite',
    heading: `Hi ${who}, you're invited!`,
    intro: owner
      ? `You are the owner of the ${householdName} household. Set your password to sign in on every device, and invite the rest of your household from Account in the app.`
      : `${invitedBy} added you to the ${householdName} household. You'll share the same profiles, channels, movies and shows.`,
    steps,
    buttonLabel: 'Join MILLITOP TV',
    link: inviteUrl,
    note: 'No more pairing codes: once your password is set, you can sign in on a new device in seconds.',
    footer: `Didn't expect this email? You can ignore it; nothing happens unless the link is used. Need help? Ask ${owner ? 'MILLITOP support' : invitedBy}.`
  });
  return { subject: `${subject}`, text, html };
}

/** Mavae has suggestions waiting for a trainer to approve or reject. */
export function composeLessonDigest({ household, pending, link }) {
  const fresh = pending.filter(p => !p.notified_at).length;
  const waiting = pending.length;
  const oldest = pending.reduce((a, p) => Math.min(a, new Date(p.created_at).getTime()), Date.now());
  const days = Math.floor((Date.now() - oldest) / 86400000);
  const shown = pending.slice(0, 8).map(p => {
    const who = p.taught_by_name || p.taught_by_email || 'someone';
    return p.source === 'noticed' ? `Noticed (${who} pressed Undo): ${p.lesson}` : `${who} taught: ${p.lesson}`;
  });
  if (pending.length > 8) shown.push(`…and ${pending.length - 8} more on the lessons page.`);
  const { text, html } = layout({
    eyebrow: "Mavae's lessons",
    heading: fresh ? `Mavae learned something new in ${household}` : `${waiting} of Mavae's lessons are still waiting`,
    intro: fresh
      ? `${fresh === 1 ? 'There is a new suggestion' : `There are ${fresh} new suggestions`} for Mavae from someone in ${household}. She won't use ${waiting === 1 ? 'it' : 'them'} until you approve.`
      : `These have been waiting${days >= 1 ? ` for ${days} day${days === 1 ? '' : 's'}` : ''}. Approve the good ones, fix the wording, or reject the rest so Mavae keeps learning the right things.`,
    steps: shown,
    stepsTitle: waiting === 1 ? 'Waiting for you' : `Waiting for you (${waiting})`,
    buttonLabel: 'Review lessons',
    link,
    note: "Only you and the household's trainers can approve lessons. Corrections from trainers apply right away and aren't listed here.",
    footer: "You'll get a reminder each day while suggestions are waiting."
  });
  return { subject: fresh ? `Mavae has ${fresh === 1 ? 'a new lesson' : `${fresh} new lessons`} for you to check` : `Reminder: ${waiting} Mavae lesson${waiting === 1 ? '' : 's'} waiting`, text, html };
}

export function composeReset({ name, resetUrl }) {
  const { text, html } = layout({
    eyebrow: 'Password reset',
    heading: `Hi ${name || 'there'}, let's get you back in`,
    intro: `Someone asked to reset the password for this MILLITOP TV account. The link works once, for ${RESET_HOURS} hours.`,
    steps: [],
    buttonLabel: 'Choose a new password',
    link: resetUrl,
    note: null,
    footer: "Didn't ask for this? Ignore this email; your password stays the same."
  });
  return { subject: 'Reset your MILLITOP TV password', text, html };
}

// ---------------------------------------------------------------- delivery
export class AccountMailer {
  constructor({ loadSmtp, importNodemailer = () => import('nodemailer') }) {
    this.loadSmtp = loadSmtp;
    this.importNodemailer = importNodemailer;
  }

  /** What the dashboard shows about email (never the password). */
  async describe() {
    const settings = await this.loadSmtp().catch(() => null);
    if (!settings?.host) return null;
    return {
      enabled: settings.enabled !== false,
      host: settings.host,
      port: settings.port,
      fromEmail: settings.fromEmail,
      fromName: settings.fromName,
      source: settings.source ?? 'Dashboard'
    };
  }

  async configured() {
    const settings = await this.loadSmtp().catch(() => null);
    return Boolean(settings?.enabled && settings?.host && settings?.fromEmail);
  }

  async transport() {
    const settings = await this.loadSmtp();
    if (!settings || !settings.enabled || !settings.host || !settings.fromEmail) {
      return { error: 'Email is not set up yet. Add SMTP details in the dashboard under Household logins > Email.' };
    }
    let nodemailer;
    try {
      nodemailer = (await this.importNodemailer()).default;
    } catch {
      return { error: 'The email library is not installed on the server (nodemailer).' };
    }
    const transporter = nodemailer.createTransport({
      host: settings.host,
      port: settings.port,
      secure: settings.security === 'ssl',
      requireTLS: settings.security === 'starttls',
      ignoreTLS: settings.security === 'none',
      auth: settings.username ? { user: settings.username, pass: settings.password ?? '' } : undefined,
      connectionTimeout: 15000,
      greetingTimeout: 15000,
      socketTimeout: 30000
    });
    return { transporter, settings };
  }

  async send({ to, subject, text, html }) {
    const { transporter, settings, error } = await this.transport();
    if (error) return { delivered: false, error };
    try {
      await transporter.sendMail({
        from: { name: settings.fromName || 'MILLITOP TV', address: settings.fromEmail },
        replyTo: settings.replyTo || undefined,
        to,
        subject,
        text,
        html
      });
      return { delivered: true };
    } catch (failure) {
      return { delivered: false, error: describeSmtpError(failure) };
    } finally {
      transporter.close?.();
    }
  }
}

export function describeSmtpError(error) {
  const code = String(error?.code ?? '');
  const response = String(error?.response ?? '').slice(0, 200);
  if (code === 'EAUTH') return `The SMTP server rejected the username or password.${response ? ` (${response})` : ''}`;
  if (['ECONNECTION', 'ESOCKET', 'ETIMEDOUT', 'ECONNREFUSED'].includes(code)) {
    return 'Could not connect to the SMTP server. Check the server name, port and security mode.';
  }
  if (code === 'EENVELOPE') return `The SMTP server refused the sender or recipient.${response ? ` (${response})` : ''}`;
  if (code === 'EDNS') return 'The SMTP server name could not be found.';
  return `Email could not be sent${code ? ` (${code})` : ''}.${response ? ` ${response}` : ''}`;
}
