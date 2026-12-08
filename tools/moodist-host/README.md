# Moodist inside the MILLITOP web app

Sleep Mode in the web app shows the family's own Moodist (https://sleep.millitop.net)
and saves each profile's mix, so the same mix is there every night on any device.

Three parts, in this order:

1. **Deploy the dashboard** (`.\ship.cmd`). It now serves
   `https://tvadmin.millitop.net/moodist-bridge.js` and lets the web app frame Moodist.
2. **Change the proxy for sleep.millitop.net** (Nginx Proxy Manager):
   Proxy Hosts > sleep.millitop.net > *Custom locations* > add location `/`, same
   scheme/host/port as the proxy host > gear icon > paste `npm-advanced.conf`. Save.
   (It has to be a custom location `/`, because NPM's normal "Advanced" box is
   overridden by the headers NPM sets on `/`.) Moodist is not modified.
3. **Check it** on millitop-host: `bash check-moodist.sh` prints `ALL GOOD` or what is wrong.

If sleep.millitop.net is not served by Nginx Proxy Manager, add the same directives
to whatever proxy serves it (they are plain nginx).

## What gets saved
Moodist keeps its settings in the browser. The bridge sends them to the web app,
which stores them with the profile (and uploads them with the profile sync).
When Sleep Mode opens, the saved mix is put back before Moodist starts.
Moodist opened directly at sleep.millitop.net is unchanged and unaffected.
