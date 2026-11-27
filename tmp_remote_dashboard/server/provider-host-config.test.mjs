import test from 'node:test';
import assert from 'node:assert/strict';
import { normalizeProviderHost } from './provider-host-config.mjs';

test('preserves explicit HTTP scheme port and path case', () => {
  assert.equal(
    normalizeProviderHost('http://Provider.Example:8080/CaseSensitive/'),
    'http://provider.example:8080/CaseSensitive'
  );
});

test('preserves HTTPS', () => {
  assert.equal(
    normalizeProviderHost('https://Provider.Example/OtherPath/'),
    'https://provider.example/OtherPath'
  );
});

test('preserves legacy host format and path case', () => {
  assert.equal(
    normalizeProviderHost('Provider.Example:8443/CaseSensitive'),
    'provider.example:8443/CaseSensitive'
  );
});

test('normalizes root trailing slash', () => {
  assert.equal(
    normalizeProviderHost('https://provider.example/'),
    'https://provider.example'
  );
});

test('rejects invalid entries rather than silently discarding them', () => {
  for (const value of [
    '', null, 42,
    'ftp://provider.example',
    'https://user:pass@provider.example',
    'https://provider.example?password=secret',
    'https://provider.example#fragment',
    'https://provider.example?',
    'https://provider.example#',
    'https://provider.example/Bad Path',
    'https://provider.example\\path',
    'https://{host}',
  ]) {
    assert.throws(() => normalizeProviderHost(value), /Provider host/);
  }
});

test('errors do not echo submitted credentials', () => {
  assert.throws(
    () => normalizeProviderHost('https://user:private-password@provider.example'),
    error => {
      assert.equal(error.message.includes('private-password'), false);
      return true;
    }
  );
});