# Household sign-in (email + password)

New devices open on **Sign in** instead of a pairing code. A successful sign-in
issues the same device credential a pairing code does, so profiles, sync,
Live TV, recordings and billing are unchanged. Pairing codes still work
("Use a pairing code instead"), and devices that are already paired stay
connected.

## Who can sign in
* Each household has **one owner** and any number of **members**.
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
2. **Email**: in the dashboard, **Household logins → Email**, enter the SMTP
   settings Home Hub uses (Home Hub → Settings → Email), save, then
   **Send test email**.
3. **Supabase admin key** (needed so accepted invites are created already
   confirmed, and for password resets). On the server, in the dashboard folder:
   * save the Supabase **service_role** key (Supabase → Project settings → API)
     to a file next to the existing `supabase_public_key` secret, named
     `supabase_service_role_key`, readable only by you (`chmod 600`);
   * in the compose file, add it under the top-level `secrets:` the same way
     `supabase_public_key` is defined, and add `- supabase_service_role_key`
     to the dashboard service's `secrets:` list;
   * restart: `docker compose up -d dashboard`.
   The dashboard's Household logins page shows a checklist of all three.
