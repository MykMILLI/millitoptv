// Read-only: checks why a browser may not offer "Install app" for each site.
// Run:  node tools/diagnose-install.mjs
// It fetches each page and its manifest WITHOUT cookies (like a browser does) and prints what it finds.
const SITES = {
  'Home Hub': 'https://hub.millitop.net/',
  'Mavae app': 'https://hub.millitop.net/mavae/app',
  'Drive': 'https://drive.millitop.net/',
  'TV dashboard': 'https://tvadmin.millitop.net/',
};
const get = async (url, opts = {}) => fetch(url, { redirect: 'manual', signal: AbortSignal.timeout(15000), ...opts });

for (const [name, page] of Object.entries(SITES)) {
  console.log(`\n=== ${name}  ${page}`);
  try {
    const res = await get(page);
    if (res.status >= 300 && res.status < 400) { console.log(`  page redirects (${res.status}) to ${res.headers.get('location')} when signed out - fine for a page, not for a manifest`); }
    const html = await (res.status < 300 ? res.text() : (await fetch(page, { signal: AbortSignal.timeout(15000) })).text());
    const tag = /<link[^>]+rel=["']manifest["'][^>]*>/i.exec(html)?.[0];
    if (!tag) { console.log('  PROBLEM: the page has no <link rel="manifest">'); continue; }
    const href = /href=["']([^"']*)["']/i.exec(tag)?.[1];
    console.log(`  manifest link: ${href || '(none - set by script)'}`);
    if (!href || href.startsWith('blob:')) { console.log('  PROBLEM: the manifest is built in the page (blob:). Chrome and Edge will not offer Install for that.'); continue; }
    const mUrl = new URL(href, page).href;
    const m = await get(mUrl);
    const type = m.headers.get('content-type') || '';
    console.log(`  manifest fetch: ${m.status} ${type}`);
    if (m.status !== 200) { console.log(`  PROBLEM: the manifest is not public (${m.status}${m.status >= 300 ? ' -> ' + m.headers.get('location') : ''}). Browsers fetch it without cookies.`); continue; }
    let json; try { json = JSON.parse(await m.text()); } catch { console.log('  PROBLEM: the manifest is not JSON (probably a login or app page)'); continue; }
    console.log(`  name=${json.name} display=${json.display} start_url=${json.start_url} scope=${json.scope} id=${json.id ?? '(none)'}`);
    let big = false, small = false;
    for (const icon of json.icons || []) {
      const r = await get(new URL(icon.src, mUrl).href);
      const ok = r.status === 200 && /image\//.test(r.headers.get('content-type') || '');
      console.log(`  icon ${icon.sizes} ${icon.type}: ${r.status} ${ok ? 'ok' : 'PROBLEM (missing or not an image)'}`);
      if (ok && /(^| )192x192/.test(icon.sizes)) small = true;
      if (ok && /(^| )512x512/.test(icon.sizes)) big = true;
    }
    if (!small || !big) console.log('  PROBLEM: needs working 192x192 and 512x512 icons');
    if (!/^(standalone|fullscreen|minimal-ui)$/.test(json.display || '')) console.log('  PROBLEM: display must be standalone, fullscreen or minimal-ui');
    if (!json.start_url) console.log('  PROBLEM: no start_url');
  } catch (e) { console.log(`  could not check: ${e.message}`); }
}
console.log('\nDone. Paste all of this to the agent.');
