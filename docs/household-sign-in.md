# Household sign-in (email + password)

New devices open on **Sign in** instead of a pairing code. A successful sign-in
issues the same device credential a pairing code does, so profiles, sync,
Live TV, recordings and billing are unchanged. Pairing codes still work
("Use a pairing code instead"), and devices that are already paired stay
connected.

## How it works (like a Netflix account)
* Each household is one account with **one account owner** (the person who
  pays) and any number of **members**.
* Everyone signs in with their own email and password and gets the same
  profiles, channels, movies and shows. **Only the owner sees billing**;
  members see "Billing is handled by your account owner".
* The admin adds the owner in the dashboard: **Household logins → Add a person
  → Role: Owner**. The owner gets a branded invite email, sets a password at
  `https://tvadmin.millitop.net/join`, then signs in on any device.
* The owner invites and removes people in the app under **Account → Household
  logins**. Removing someone signs them out of every device they signed in on.
  Household profiles and data stay.
* The admin can also add, resend, remove or change the owner for any household.
* Invite links work once, for 7 days; only the newest link works. If email
  fails, the inviter sees the link to copy and send by text.
* "Forgot password?" on the sign-in screen emails a reset link (2 hours).

## One-time server setup
1. **Deploy**: `tools\web-deploy\build-and-deploy-web.ps1` installs the new
   files and creates the sign-in tables (new tables only; existing ones are
   not changed).
2. **Email**: copy Home Hub's working email settings over (nothing to type):
   `powershell -ExecutionPolicy Bypass -File tools\copy-homehub-email.ps1`
   It reads them from Home Hub on mfin-225 and saves `secrets/smtp.json` on
   the dashboard server. Then press **Send test email** on the dashboard's
   Household logins page. Re-run it if Home Hub's email settings change.
2b. **Database**: run `tmp_remote_dashboard/server/account-schema.sql` in the
   Supabase SQL Editor (http://192.168.1.161:8100). It only adds tables.
3. **Supabase admin key** (needed so accepted invites are created already
   confirmed, and for password resets). On the server, in the dashboard folder:
   * save the Supabase **service_role** key as
     `~/millitop-tv-dashboard/secrets/supabase_service_role_key` (the whole
     secrets folder is already shared with the dashboard);
   * restart: `docker restart millitop-tv-dashboard-dashboard-1`.
   The dashboard's Household logins page shows a checklist of all three.
