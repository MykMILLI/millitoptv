// Admin view of playback.diag.* events (see lib/services/playback_diagnostics.dart):
// the most recent playback sessions, newest first, with device and person.
//
//   GET /api/admin/playback/events?minutes=120&sinceId=123&device=<uuid>
export function registerPlaybackDiagnosticsRoutes(app, pool) {
  app.get('/api/admin/playback/events', async (req, res, next) => {
    try {
      const minutes = Math.min(7 * 24 * 60, Math.max(5, Number(req.query.minutes ?? 120) || 120));
      const sinceRaw = req.query.sinceId == null ? null : Number(req.query.sinceId);
      const sinceId = Number.isSafeInteger(sinceRaw) && sinceRaw >= 0 ? sinceRaw : null;
      const device = /^[0-9a-f-]{36}$/i.test(String(req.query.device ?? '')) ? String(req.query.device) : null;
      const result = await pool.query(
        `SELECT t.id, t.occurred_at, t.message, t.details, t.platform, t.app_version,
                t.device_id, d.name AS device_name, h.name AS household_name,
                m.email AS signed_in_email
           FROM millitop_tv.app_telemetry t
           LEFT JOIN millitop_tv.devices d ON d.id = t.device_id
           LEFT JOIN millitop_tv.households h ON h.id = d.household_id
           LEFT JOIN millitop_tv.device_sign_ins s ON s.device_id = t.device_id
           LEFT JOIN millitop_tv.household_members m ON m.id = s.member_id
          WHERE t.message LIKE 'playback.diag.%'
            AND t.occurred_at > now() - make_interval(mins => $1)
            AND ($2::bigint IS NULL OR t.id > $2::bigint)
            AND ($3::uuid IS NULL OR t.device_id = $3::uuid)
          ORDER BY t.id DESC
          LIMIT 1500`,
        [minutes, sinceId, device]
      );
      res.json({ events: result.rows, latestId: result.rows[0]?.id ?? sinceId });
    } catch (error) {
      next(error);
    }
  });
}
