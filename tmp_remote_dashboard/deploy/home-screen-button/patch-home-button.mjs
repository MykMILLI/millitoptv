// Adds a "Home Screen" button (back to the family Home Hub) to the tvadmin
// dashboard. Idempotent: running it twice changes nothing the second time.
// Usage: node patch-home-button.mjs <dashboard-dir> [home-screen-url]
import { readFileSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';

const dir = process.argv[2] || '.';
const url = process.argv[3] || 'https://hub.millitop.net/home-screen';
if (!/^https?:\/\/[^\s'"`]+$/.test(url)) { console.error('Bad URL'); process.exit(2); }
const mainPath = join(dir, 'web', 'main.jsx');
const cssPath = join(dir, 'web', 'style.css');
let src = readFileSync(mainPath, 'utf8');

if (src.includes('HOMEHUB_HOME_SCREEN_URL')) {
  console.log('main.jsx already has the Home Screen button; leaving it as is.');
} else {
  // 1) constant after the last import
  const lines = src.split('\n');
  let lastImport = -1;
  lines.forEach((l, i) => { if (/^import\s/.test(l)) lastImport = i; });
  if (lastImport < 0) { console.error('No import lines found in web/main.jsx; not patching.'); process.exit(3); }
  lines.splice(lastImport + 1, 0, '',
    '// Family Home Hub "home screen" (override at build time with VITE_HOMEHUB_HOME_SCREEN_URL).',
    `const HOMEHUB_HOME_SCREEN_URL = import.meta.env?.VITE_HOMEHUB_HOME_SCREEN_URL || '${url}';`);
  src = lines.join('\n');

  // 2) header button: insert right before the closing </header> of the workspace header
  const headerStart = src.indexOf('className="workspace-header"');
  const headerEnd = headerStart >= 0 ? src.indexOf('</header>', headerStart) : -1;
  if (headerEnd < 0) { console.error('Could not find the workspace header in web/main.jsx; not patching.'); process.exit(4); }
  const button = '<button className="secondary homehub-home-btn" onClick={()=>window.location.assign(HOMEHUB_HOME_SCREEN_URL)} title="Back to the family Home Screen">🏠 Home Screen</button>';
  // put it just before the header's last button (e.g. "Refresh summary"), else before </header>
  const lastButton = src.lastIndexOf('<button', headerEnd);
  const at = lastButton > headerStart ? lastButton : headerEnd;
  src = src.slice(0, at) + button + src.slice(at);

  // 3) link on the sign-in page (optional)
  const signIn = '<p>Authorized administrators only.</p>';
  if (src.includes(signIn)) {
    src = src.replace(signIn, `${signIn}\n          <p><a href={HOMEHUB_HOME_SCREEN_URL}>← Back to the family Home Screen</a></p>`);
  } else {
    console.log('Sign-in page text not found; skipped the sign-in link (header button still added).');
  }
  writeFileSync(mainPath, src);
  console.log('Patched web/main.jsx');
}

let css = readFileSync(cssPath, 'utf8');
if (!css.includes('.homehub-home-btn')) {
  css += '\n/* Home Hub button */\n.workspace-header{display:flex;align-items:center;gap:12px;flex-wrap:wrap}\n.workspace-header>div:first-child{flex:1 1 auto}\n@media(max-width:760px){.homehub-home-btn{font-size:12px;padding:10px}}\n';
  writeFileSync(cssPath, css);
  console.log('Patched web/style.css');
}
