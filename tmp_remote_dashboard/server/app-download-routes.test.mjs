import test from 'node:test';
import assert from 'node:assert/strict';
import { newestPerPlatform, registerAppDownloadRoutes } from './app-download-routes.mjs';

const names = [
  'Millitop-TV-2.1.0-build-99-universal-aaaa1111.apk',
  'Millitop-TV-2.1.0-build-153-universal-2ad0b41285e0.apk',
  'Millitop-TV-2.1.0-build-153-source.zip',
  'Millitop-TV-2.1.0-build-142-windows-x64.exe',
  'Millitop-TV-2.1.0-build-142-windows-x64.exe.release.json',
  'Millitop-TV-2.0.1-build-300-windows-x64.exe',
  'notes.txt'
];

test('picks the newest build per platform and ignores other files', () => {
  const best = newestPerPlatform(names);
  assert.equal(best.android.name, 'Millitop-TV-2.1.0-build-153-universal-2ad0b41285e0.apk');
  assert.equal(best.windows.name, 'Millitop-TV-2.1.0-build-142-windows-x64.exe');
  assert.equal(best.windows.version, '2.1.0');
});

function fakeApp() {
  const routes = {};
  return { routes, get: (path, handler) => { routes[path] = handler; } };
}
function fakeRes() {
  const res = { headers: {}, setHeader(k, v) { this.headers[k] = v; }, status(code) { this.code = code; return this; }, json(body) { this.body = body; return this; }, redirect(code, to) { this.code = code; this.to = to; return this; } };
  return res;
}

test('redirects to the newest file and answers 404 when none is published', async () => {
  const app = fakeApp();
  registerAppDownloadRoutes(app, { dir: '/r', readNames: async () => names, size: async () => 5 });
  const res = fakeRes();
  await app.routes['/api/app-download/:platform']({ params: { platform: 'windows' } }, res);
  assert.equal(res.code, 302);
  assert.equal(res.to, '/downloads/Millitop-TV-2.1.0-build-142-windows-x64.exe');

  const none = fakeApp();
  registerAppDownloadRoutes(none, { dir: '/r', readNames: async () => [], size: async () => 0 });
  const res2 = fakeRes();
  await none.routes['/api/app-download/:platform']({ params: { platform: 'android' } }, res2);
  assert.equal(res2.code, 404);
  const res3 = fakeRes();
  await none.routes['/api/app-download/:platform']({ params: { platform: 'ios' } }, res3);
  assert.equal(res3.code, 404);
});
