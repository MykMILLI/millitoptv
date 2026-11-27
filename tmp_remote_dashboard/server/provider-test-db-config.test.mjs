import test from 'node:test';
import assert from 'node:assert/strict';
import { providerTestDbConfig } from './provider-test-db-config.mjs';

function fixture() {
  return {
    LIVE_TV_PROVIDER_REAL_DB_TEST: '1',
    TEST_DB_DISPOSABLE: 'YES',
    TEST_DB_HOST: '127.0.0.1',
    TEST_DB_PORT: '55432',
    TEST_DB_NAME: 'millitop_provider_test',
    TEST_DB_USER: 'test_user',
    TEST_DB_PASSWORD: 'fixture-only-password',
    DB_HOST: 'production.invalid',
    DB_NAME: 'postgres',
    DB_USER: 'application_user',
  };
}

test('disabled execution returns no connection configuration', () => {
  assert.equal(providerTestDbConfig({}), null);
  assert.equal(providerTestDbConfig({
    ...fixture(),
    LIVE_TV_PROVIDER_REAL_DB_TEST: '0',
  }), null);
});

test('application configuration alone cannot enable the test', () => {
  assert.throws(() => providerTestDbConfig({
    LIVE_TV_PROVIDER_REAL_DB_TEST: '1',
    DB_HOST: 'production.invalid',
    DB_PORT: '5432',
    DB_NAME: 'postgres',
    DB_USER: 'application_user',
    DB_PASSWORD: 'must-not-be-used',
  }), /refused/);
});

test('every dedicated configuration field is required', () => {
  for (const key of [
    'TEST_DB_DISPOSABLE', 'TEST_DB_HOST', 'TEST_DB_PORT',
    'TEST_DB_NAME', 'TEST_DB_USER', 'TEST_DB_PASSWORD',
  ]) {
    const env = fixture();
    delete env[key];
    assert.throws(() => providerTestDbConfig(env), /refused/, key);
  }
});

test('remote database targets are rejected', () => {
  for (const host of ['production.invalid', '192.168.1.20', '0.0.0.0']) {
    assert.throws(() => providerTestDbConfig({
      ...fixture(), TEST_DB_HOST: host,
    }), /refused/);
  }
});

test('ordinary database names are rejected', () => {
  for (const database of ['postgres', 'millitop_tv', '']) {
    assert.throws(() => providerTestDbConfig({
      ...fixture(), TEST_DB_NAME: database,
    }), /refused/);
  }
});

test('matching application database is rejected despite a host alias', () => {
  assert.throws(() => providerTestDbConfig({
    ...fixture(),
    DB_HOST: 'localhost',
    DB_NAME: 'millitop_provider_test',
  }), /refused/);
});

test('invalid ports are rejected', () => {
  for (const port of ['', '0', '65536', 'abc', '5432.5']) {
    assert.throws(() => providerTestDbConfig({
      ...fixture(), TEST_DB_PORT: port,
    }), /refused/);
  }
});

test('explicit separate local test configuration is accepted', () => {
  const config = providerTestDbConfig(fixture());
  assert.equal(config.host, '127.0.0.1');
  assert.equal(config.database, 'millitop_provider_test');
  assert.equal(config.port, 55432);
  assert.equal(config.user, 'test_user');
  assert.equal(config.password, 'fixture-only-password');
  assert.equal(config.ssl, false);
});

test('validation errors do not reveal credentials or host values', () => {
  const env = {
    ...fixture(),
    TEST_DB_HOST: 'private-target.invalid',
    TEST_DB_PASSWORD: 'sensitive-fixture-password',
    DB_PASSWORD: 'sensitive-application-password',
  };

  assert.throws(() => providerTestDbConfig(env), error => {
    for (const secret of [
      env.TEST_DB_HOST, env.TEST_DB_PASSWORD, env.DB_PASSWORD,
    ]) {
      assert.equal(error.message.includes(secret), false);
    }
    return true;
  });
});