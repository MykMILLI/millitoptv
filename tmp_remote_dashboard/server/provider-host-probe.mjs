import { lookup } from 'node:dns/promises';
import http from 'node:http';
import https from 'node:https';
import { isIP } from 'node:net';
import { normalizeProviderHost } from './provider-host-config.mjs';

export function isPublicProbeIPv4(address) {
  if (isIP(address) !== 4) return false;
  const [a, b, c] = address.split('.').map(Number);
  if (
    a === 0 || a === 10 || a === 127 || a >= 224 ||
    (a === 100 && b >= 64 && b <= 127) ||
    (a === 169 && b === 254) ||
    (a === 172 && b >= 16 && b <= 31) ||
    (a === 192 && b === 168) ||
    (a === 192 && b === 0 && c === 0) ||
    (a === 192 && b === 0 && c === 2) ||
    (a === 192 && b === 88 && c === 99) ||
    (a === 198 && (b === 18 || b === 19)) ||
    (a === 198 && b === 51 && c === 100) ||
    (a === 203 && b === 0 && c === 113)
  ) return false;
  return true;
}

export function classifyProviderProbe(httpStatus, text) {
  let body;
  try { body = JSON.parse(text); } catch {}

  const object = value =>
    value !== null && typeof value === 'object' && !Array.isArray(value);

  const recognized = object(body) && (
    (object(body.user_info) &&
      Object.hasOwn(body.user_info, 'auth')) ||
    (object(body.server_info) &&
      ['url', 'port', 'server_protocol'].some(
        key => Object.hasOwn(body.server_info, key)
      ))
  );

  if (httpStatus >= 200 && httpStatus < 300 && recognized) {
    return {
      status: 'online',
      httpStatus,
      detail: 'XC-compatible API responded; account and playback not verified.',
    };
  }

  return {
    status: 'degraded',
    httpStatus,
    detail: httpStatus >= 300 && httpStatus < 400
      ? 'Host responded with a redirect; redirect not followed.'
      : 'Host responded; XC compatibility and account not verified.',
  };
}

export async function probeProviderHost(
  value,
  { lookupFn = lookup, requestFn, timeoutMs = 7000 } = {},
) {
  const controller = new AbortController();
  let timer;

  const work = async () => {
    const normalized = normalizeProviderHost(value);
    const target = new URL(
      normalized.includes('://') ? normalized : `https://${normalized}`
    );

    const literal = isIP(target.hostname);
    const addresses = literal
      ? [{ address: target.hostname, family: literal }]
      : await lookupFn(target.hostname, { family: 4, all: true });

    if (controller.signal.aborted) throw new Error('timeout');

    if (!addresses.length ||
        addresses.some(item => !isPublicProbeIPv4(item.address))) {
      return {
        status: 'offline',
        httpStatus: null,
        detail: 'Check blocked: a public IPv4 destination is required.',
      };
    }

    const address = addresses[0].address;
    const pathname =
      `${target.pathname.replace(/\/+$/, '')}/player_api.php`;
    const send = requestFn ??
      (target.protocol === 'https:' ? https.request : http.request);

    return await new Promise((resolve, reject) => {
      const req = send({
        protocol: target.protocol,
        hostname: target.hostname,
        port: target.port || undefined,
        method: 'GET',
        path: pathname,
        agent: false,
        signal: controller.signal,
        headers: { accept: 'application/json' },
        lookup(_hostname, options, callback) {
          if (options?.all) {
            callback(null, [{ address, family: 4 }]);
          } else {
            callback(null, address, 4);
          }
        },
      }, res => {
        const status = res.statusCode ?? 0;
        const chunks = [];
        let bytes = 0;

        if (status >= 300 && status < 400) {
          resolve(classifyProviderProbe(status, ''));
          res.destroy();
          return;
        }

        res.on('data', chunk => {
          const buffer = Buffer.isBuffer(chunk) ? chunk : Buffer.from(chunk);
          bytes += buffer.length;
          if (bytes > 16384) {
            resolve({
              status: 'degraded',
              httpStatus: status,
              detail: 'Host responded; API check exceeded its response limit.',
            });
            res.destroy();
            return;
          }
          chunks.push(buffer);
        });
        res.on('end', () => {
          resolve(classifyProviderProbe(
            status, Buffer.concat(chunks).toString('utf8')
          ));
        });
        res.on('error', reject);
      });
      req.on('error', reject);
      req.end();
    });
  };

  const deadline = new Promise((_, reject) => {
    timer = setTimeout(() => {
      controller.abort();
      reject(new Error('timeout'));
    }, timeoutMs);
  });

  try {
    return await Promise.race([work(), deadline]);
  } catch {
    return {
      status: 'offline',
      httpStatus: null,
      detail: 'Check failed: DNS, connection, TLS, or timeout.',
    };
  } finally {
    clearTimeout(timer);
  }
}