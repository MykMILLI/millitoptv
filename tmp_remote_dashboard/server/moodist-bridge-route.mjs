import { readFileSync } from 'node:fs';

// Serves the small script the Moodist proxy adds to https://sleep.millitop.net
// so the MILLITOP web app can save each person's mix (see moodist-bridge.js).
const script = readFileSync(new URL('./moodist-bridge.js', import.meta.url), 'utf8');

export function registerMoodistBridgeRoute(app) {
  app.get('/moodist-bridge.js', (req, res) => {
    res.setHeader('Content-Type', 'application/javascript; charset=utf-8');
    res.setHeader('Cache-Control', 'public, max-age=300');
    res.setHeader('Cross-Origin-Resource-Policy', 'cross-origin');
    res.send(script);
  });
}
