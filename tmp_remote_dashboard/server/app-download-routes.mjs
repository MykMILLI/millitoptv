// "Download the app" for the web app: stable addresses that always point at
// the newest installer in the releases folder, so the button never needs
// updating after a release.
//
//   GET /api/app-download            -> what is available (JSON)
//   GET /api/app-download/windows    -> redirect to the newest Windows installer
//   GET /api/app-download/android    -> redirect to the newest Android APK
import { readdir, stat } from 'node:fs/promises';

const NAME = /^Millitop-TV-(\d+)\.(\d+)\.(\d+)-build-(\d+)-(.+)$/;

const KINDS = {
  windows: { label: 'Windows', match: rest => /windows-x64\.exe$/i.test(rest) },
  android: { label: 'Android', match: rest => /universal-[0-9a-f]+\.apk$/i.test(rest) }
};

function newer(a, b) {
  for (let i = 0; i < a.length; i += 1) {
    if (a[i] !== b[i]) return a[i] > b[i];
  }
  return false;
}

/** The newest file per platform from a list of file names (pure, for tests). */
export function newestPerPlatform(names) {
  const best = {};
  for (const name of names) {
    const m = NAME.exec(name);
    if (!m) continue;
    const rest = m[5];
    const rank = [Number(m[1]), Number(m[2]), Number(m[3]), Number(m[4])];
    for (const [platform, kind] of Object.entries(KINDS)) {
      if (!kind.match(rest)) continue;
      const current = best[platform];
      if (!current || newer(rank, current.rank)) {
        best[platform] = { name, rank, version: `${rank[0]}.${rank[1]}.${rank[2]}`, build: rank[3] };
      }
    }
  }
  return best;
}

export function registerAppDownloadRoutes(app, { dir = process.env.RELEASES_DIR || '/releases', readNames = d => readdir(d), size = async p => (await stat(p)).size } = {}) {
  async function list() {
    let names = [];
    try { names = await readNames(dir); } catch { return {}; }
    return newestPerPlatform(names);
  }
  app.get('/api/app-download', async (req, res) => {
    const found = await list();
    const out = [];
    for (const [platform, hit] of Object.entries(found)) {
      let bytes = null;
      try { bytes = await size(`${dir}/${hit.name}`); } catch { /* size is optional */ }
      out.push({ platform, label: KINDS[platform].label, version: hit.version, build: hit.build, url: `/downloads/${encodeURIComponent(hit.name)}`, sizeBytes: bytes });
    }
    res.setHeader('Cache-Control', 'no-cache');
    res.json({ downloads: out });
  });
  app.get('/api/app-download/:platform', async (req, res) => {
    const platform = String(req.params.platform || '').toLowerCase();
    if (!KINDS[platform]) return res.status(404).json({ error: 'Unknown platform. Use windows or android.' });
    const hit = (await list())[platform];
    if (!hit) return res.status(404).json({ error: `No ${KINDS[platform].label} download has been published yet.` });
    res.setHeader('Cache-Control', 'no-cache');
    res.redirect(302, `/downloads/${encodeURIComponent(hit.name)}`);
  });
}
