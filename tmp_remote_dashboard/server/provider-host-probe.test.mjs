import test from 'node:test';
import assert from 'node:assert/strict';
import { EventEmitter } from 'node:events';
import {
  isPublicProbeIPv4,
  classifyProviderProbe,
  probeProviderHost,
} from './provider-host-probe.mjs';

test('private reserved and IPv6 destinations are rejected', () => {
  for (const address of [
    '127.0.0.1', '10.0.0.1', '169.254.169.254',
    '172.16.0.1', '192.168.1.1', '100.64.0.1',
    '192.0.2.1', '198.51.100.1', '203.0.113.1',
    '198.18.0.1', '224.0.0.1', '0.0.0.0', '::1',
  ]) {
    assert.equal(isPublicProbeIPv4(address), false, address);
  }
  assert.equal(isPublicProbeIPv4('8.8.8.8'), true);
});

test('generic HTTP success does not establish XC compatibility', () => {
  assert.equal(classifyProviderProbe(200, '<html>Welcome</html>').status, 'degraded');
  assert.equal(classifyProviderProbe(200, '{}').status, 'degraded');
});

test('recognized XC response establishes API availability only', () => {
  const result = classifyProviderProbe(200, '{"user_info":{"auth":0}}');
  assert.equal(result.status, 'online');
  assert.match(result.detail, /account and playback not verified/);
});

test('redirect is not described as online', () => {
  assert.equal(classifyProviderProbe(302, '').status, 'degraded');
});

test('private DNS result causes no network request', async () => {
  const result = await probeProviderHost('http://provider.example', {
    lookupFn: async () => [{ address: '127.0.0.1', family: 4 }],
    requestFn: () => { throw new Error('MUST NOT REQUEST'); },
  });
  assert.equal(result.status, 'offline');
  assert.match(result.detail, /blocked/);
});

test('any private IPv4 answer causes refusal', async () => {
  const result = await probeProviderHost('https://provider.example', {
    lookupFn: async () => [
      { address: '8.8.8.8', family: 4 },
      { address: '10.0.0.1', family: 4 },
    ],
    requestFn: () => { throw new Error('MUST NOT REQUEST'); },
  });
  assert.match(result.detail, /blocked/);
});

test('request preserves HTTP port path and pins validated address', async () => {
  let captured;
  const result = await probeProviderHost(
    'http://provider.example:8080/CaseSensitive/',
    {
      lookupFn: async () => [{ address: '8.8.8.8', family: 4 }],
      requestFn(options, callback) {
        captured = options;
        const req = new EventEmitter();
        req.end = () => queueMicrotask(() => {
          const res = new EventEmitter();
          res.statusCode = 200;
          res.destroy = () => {};
          callback(res);
          res.emit('data', Buffer.from('{"user_info":{"auth":0}}'));
          res.emit('end');
        });
        return req;
      },
    }
  );

  assert.equal(result.status, 'online');
  assert.equal(captured.protocol, 'http:');
  assert.equal(captured.port, '8080');
  assert.equal(captured.path, '/CaseSensitive/player_api.php');
  assert.equal(captured.path.includes('password'), false);

  captured.lookup('provider.example', {}, (error, address, family) => {
    assert.ifError(error);
    assert.equal(address, '8.8.8.8');
    assert.equal(family, 4);
  });
});

test('request failures return sanitized details', async () => {
  const result = await probeProviderHost('https://provider.example', {
    lookupFn: async () => { throw new Error('private-sensitive-value'); },
  });
  assert.equal(result.status, 'offline');
  assert.equal(result.detail.includes('private-sensitive-value'), false);
});