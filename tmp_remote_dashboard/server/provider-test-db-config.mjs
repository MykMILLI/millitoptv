export function providerTestDbConfig(env = process.env) {
  if (env.LIVE_TV_PROVIDER_REAL_DB_TEST !== '1') {
    return null;
  }

  const fail = () => {
    throw new Error(
      'Real provider DB test refused: use a dedicated loopback test database ' +
      'named millitop_provider_test with separate TEST_DB_* settings and ' +
      'TEST_DB_DISPOSABLE=YES. Application database credentials are never used.'
    );
  };

  const host = String(env.TEST_DB_HOST ?? '').trim().toLowerCase();
  const database = String(env.TEST_DB_NAME ?? '').trim();
  const user = String(env.TEST_DB_USER ?? '').trim();
  const password = env.TEST_DB_PASSWORD;
  const portText = String(env.TEST_DB_PORT ?? '').trim();
  const port = Number(portText);

  if (env.TEST_DB_DISPOSABLE !== 'YES') fail();

  if (!['localhost', '127.0.0.1', '::1'].includes(host)) fail();
  if (database !== 'millitop_provider_test') fail();
  if (!user || typeof password !== 'string' || !password.length) fail();
  if (!/^\d+$/.test(portText) ||
      !Number.isInteger(port) || port < 1 || port > 65535) fail();

  // Conservatively reject the same database name even if host aliases differ.
  if (String(env.DB_NAME ?? '').trim() === database) fail();

  return {
    host,
    port,
    database,
    user,
    password,
    ssl: false,
    max: 16,
    connectionTimeoutMillis: 10000,
  };
}