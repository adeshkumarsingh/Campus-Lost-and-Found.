# CampusFind account setup

This guide is for a **fresh Supabase project**. Follow the migration order below before testing signup or login. Do not expose the Supabase service-role key in browser code or commit it to Git.

## 1. Apply database migrations in order

Open the Supabase project → SQL Editor and run each migration file from the repository in this order:

1. `202611290001_campus_accounts.sql`
2. `202611290002_university_email.sql`
3. `202611290003_campus_report_scope.sql`
4. `202611290004_lpu_campus.sql` (only if configuring the LPU campus)
5. `202611290005_edit_profile_mobile.sql`
6. `202611290006_report_date_limit.sql`
7. **Skip migration 007 on a fresh setup.** Migration 008 replaces its older form-based contact flow.
8. `202611290008_dashboard_found_item_contact.sql`
9. `202611290009_security_official_regular_email.sql`
10. `202611290010_security_report_overview.sql`
11. `202611290011_live_reviews_and_notifications.sql`
12. `202611290012_finder_rewards.sql`
13. `202611290013_campus_admin_controls.sql`
14. `202611290014_private_callback_details.sql`
15. `202611290015_two_staff_roles.sql`
16. `202611290016_security_cctv_reviews.sql`
17. `202611290017_linked_lost_report_recovery.sql`
18. `202611290018_report_followup_fixes.sql`
19. `202611290019_paginated_campus_search.sql`
20. `202611290020_manual_cctv_review.sql`
21. `202611290021_found_listing_photos.sql`
22. `202611290022_six_digit_report_ids.sql`
23. `202611290023_staff_report_numbers.sql`

Run migrations in order and stop if any migration reports an error; do not continue with later migrations until it is resolved. If a migration was already applied, do not blindly rerun it—check the project's migration history and the notes below first.

**Important:** Migration 002 creates `campus_email_domains`, which signup checks. Therefore both migrations 001 and 002 must be applied before testing student signup.

For the established live LPU project, use the dedicated release instructions under **Existing live CampusFind project** near the end of this guide instead of replaying the fresh-project sequence.

## 2. Configure university email domains

Migration 002 seeds the example domain `name.university.in`. Replace or supplement it with the exact domain(s) approved by your university before signup. Example:

```sql
insert into public.campus_email_domains (domain)
values ('your-university-domain.edu')
on conflict (domain) do nothing;
```

Use lowercase domain names only. Do not add a broad public email provider domain.

## 3. Configure authentication URLs

In Supabase Authentication → URL Configuration, add these local redirect URLs:

- `http://127.0.0.1:8000/login.html`
- `http://127.0.0.1:8000/reset-password.html`

Keep email confirmation enabled. Use an allowed project test email or configure SMTP before testing other addresses.

## 4. Deploy the student login Edge Function

For mobile and registration-number sign-in, deploy `supabase/functions/student-login/index.ts` as `student-login` with JWT verification disabled, as defined in `supabase/config.toml`. It is a public password sign-in endpoint and uses Supabase Auth to verify the password. The service key must remain in the Edge Function environment. Configure rate limits and abuse protection before public launch.

## 5. Create official staff accounts

Create or invite staff through Supabase Authentication, confirm their email, then assign the appropriate role and campus using the SQL examples later in this guide. Replace all example email addresses and campus slugs before running those statements. Never grant a student account an official role.

## 6. Run and test locally

From the project folder, run:

```bash
python -m http.server 8000 --bind 127.0.0.1
```

Open `http://127.0.0.1:8000/signup.html` only after migrations 001 and 002 are installed and the approved university domain is configured. Then test student signup/login and the separate official login using the acceptance checklist below.

Public signup always creates a student profile. Database policies allow accounts to read only their own profile. Students enter mobile and registration details during signup. Email confirmation does not independently verify the mobile number or institutional enrollment.

## University-scoped listings, reports and claims

Run `supabase/migrations/202611290003_campus_report_scope.sql` after the university email migration. This creates the first campus mapping, scoped report and claim functions, and a private photo bucket. Student records are scoped by verified email domain. Staff records are scoped by assigned campus. Security Officers with university accounts retain their verified-domain campus when they do not have an explicit assignment. Additional universities require an approved domain in `campus_email_domains`, a campus entry in `campus_groups`, and a matching entry in `campus_group_domains`. Several verified domains can map to one campus.

Main Admin accounts using regular email must be assigned a campus explicitly. In SQL Editor, replace the example address with the confirmed staff account:

```sql
insert into public.campus_staff_groups (user_id, campus)
select p.user_id, 'name-university'
from public.campus_profiles p join auth.users u on u.id = p.user_id
where lower(u.email) = lower('staff@example.invalid')
  and u.email_confirmed_at is not null
  and p.role = 'main_admin'
on conflict (user_id) do update set campus = excluded.campus;
```

Test with signed-out access, a verified student, a Security Officer from the same university, and a second university account when available. Browser-only sample reports are not imported.

For LPU accounts, run `supabase/migrations/202611290004_lpu_campus.sql` after the campus report migration. The `lpu.in` domain maps to its own campus, separate from `name.university.in`.

## Profile mobile changes

Run `supabase/migrations/202611290005_edit_profile_mobile.sql` in SQL Editor. This grants a signed-in, verified account permission to change only its own mobile number through the profile menu. It uses the existing unique number rule. The number is saved as an account detail and is not SMS-verified. For student alias sign-in, the deployed Student Login Edge Function reads the new number from the profile.

## Found-item drop-off and contact

Run `supabase/migrations/202611290008_dashboard_found_item_contact.sql` in SQL Editor after the campus reports migration. This replaces the form-based contact flow in migration 007. The student submits a found report normally, then opens My Reports → Found Reports in the dashboard to request a call on their own pending report. Only the same-university Security Officer queue can see the finder’s current mobile number for a requested, pending deposit.

Run migration 014 after 008 to remove the Security Office phone number from the student callback API. The student's dashboard shows only the callback request state. Authorized Security Officers can still see the finder’s number for the requested pending deposit.

## Security Officer with a regular email

Run `supabase/migrations/202611290009_security_official_regular_email.sql` after the campus report migration. Create or invite the Security Officer in Supabase Auth and confirm their email. Replace the example email with the confirmed official email and choose the correct campus slug before running this assignment:

```sql
with assigned as (
  update public.campus_profiles p
  set role = 'security_official'
  from auth.users u
  where u.id = p.user_id
    and lower(u.email) = lower('security.staff@example.invalid')
    and u.email_confirmed_at is not null
  returning p.user_id
)
insert into public.campus_staff_groups (user_id, campus)
select user_id, 'lpu' from assigned
on conflict (user_id) do update set campus = excluded.campus
returning campus;
```

A regular-email official without a campus assignment has no campus report access.

## Staff lost and found report overview

Run `supabase/migrations/202611290010_security_report_overview.sql` for the complete same-campus report overview, including returned found items. Until then, the staff page uses currently open lost listings, found items in custody and the Security Officer’s pending deposit queue where available. Reports saved in browser demo storage are kept separate from university records.

## Activate the core release

Apply the current migrations in numerical order for a fresh project. In the existing CampusFind project, the accounts, university domains, campus reports and LPU mapping were already installed. Run any unapplied migration on your project from this list:

- `005`: edit your own mobile number.
- `006`: reject a future incident date on the server.
- `008`: request a callback from a saved found report.
- `009`: enable confirmed personal email for security staff, with explicit campus assignment for a personal-address account.
- `010`: full authorized campus report overview.
- `011`: live CCTV review screening, university reference/outcome tracking, notifications and the lost-report watchlist.
- `012`: verified handover credits, staff-assisted finder registration, reward wallets, voucher use and semester recognition.
- `013`: Main Admin campus controls, activity statistics and priority document alerts to authorized staff.
- `014`: keep Security Office phone information out of student callback responses.
- `015`: retain Main Admin and Security Officer as the two staff roles, and suspend prior Appointed Admin staff access.

Migration 008 supersedes the old form-based migration 007. If 007 was never applied, skip it on the hosted project. Migration 008 creates the necessary database fields and the staff queue itself.

### Official configuration

Assign the Security Officer account to the relevant campus. The officer reviews eligible incidents manually in the university’s CCTV system and records the approved text outcome in CampusFind. There is no feed, upload or forwarding reference required. Previously forwarded requests can still be closed with an outcome.

Rewards accrue at 100 points per verified return. Enable redemption only after the university confirms how its ₹50 voucher will be funded and accepted.

```sql
insert into public.campus_reward_settings (campus, vouchers_enabled)
values ('lpu', true)
on conflict (campus) do update set vouchers_enabled = excluded.vouchers_enabled;
```

Use **Official Dashboard → Campus administration** as Main Admin to assign verified staff, enter the official phone, and configure semester dates and rewards. For SQL-based setup, use `campus_reward_semesters` for each campus. Set `certificates_enabled` only for a university-approved semester. Eligible top finders can print or save their certificate as PDF after the semester ends. Earned points determine the semester rank, while voucher redemption reduces available points.

### Authentication and hosting

Deploy the prepared `student-login` Edge Function to activate mobile and registration-number login. Set `verify_jwt = false` for this public sign-in endpoint so it can receive a password before a session exists. Supabase Auth verifies the password, and the private alias lookup only runs with the service role inside the function. Keep secrets on the server.

For email confirmation and password reset, configure a production SMTP supplier, then add the deployed URLs for `login.html` and `reset-password.html` to Authentication → URL Configuration. For testing locally, add both `http://127.0.0.1:8000/login.html` and `http://127.0.0.1:8000/reset-password.html`.

Run `python tools/build_site.py` and publish **only the dist folder** to an HTTPS static host. This excludes migrations and tests, and disables local demo mode in the published files. The Supabase publishable key is the only project key in the website. Wait until the live authenticated acceptance check passes before making the campus project public.

### Acceptance check

1. With a signed-out browser, verify Lost Listings and Search Items show no report data.
2. Sign in as a verified student. Create both report types and check them in My Reports.
3. In a separate browser profile, sign in as Security Officer for the same university. Confirm a deposit and check that the item becomes searchable.
4. Sign in as the owning student, submit a claim, and have the official verify physical proof and record the handover. Verify exactly 100 points accrue to the finder.
5. Sign in as a verified student in a different university and check that its listings and claims exclude the first university's records.
6. Submit a CCTV review as a student, record the manual review outcome from an assigned Security Officer account, and check the student's status and notification.
7. Confirm redemption is disabled until university approval. When enabled, test one redeem and reject a second use of the same code.

The local database smoke test runs every migration and tests these data paths against PostgreSQL via PGlite. Run `node tests/campus-db-smoke.cjs` with `@electric-sql/pglite` available, or pass the temporary test module's absolute path as the first argument. The smoke test uses fictional accounts and never changes your hosted database.

## Two staff roles

Run `supabase/migrations/202611290015_two_staff_roles.sql` after migration 009 and the base report migrations. It also upgrades university-review and admin functions if they are installed already. Run the current 011 and 013 files if those features are still pending. If you run older copies of migrations 009, 011 or 013 afterwards, rerun 015 so the role rules stay current.

Main Admin handles staff access, website settings, rewards and campus activity. Security Officer handles finder callbacks, deposit intake, physical ownership verification, handover and CCTV review requests.

Former Appointed Admin accounts are preserved with inactive staff access. The Main Admin can explicitly reinstate an eligible account as Security Officer through Staff Access. To designate a Main Admin, the project owner sets `role = 'main_admin', staff_active = true` on their verified profile and assigns the campus. No earlier Appointed Admin receives Main Admin permission automatically.

Run `supabase/migrations/202611290016_security_cctv_reviews.sql` after 011 and 015 to transfer the existing CCTV review queue to same-campus Security Officers. Main Admin does not have access to CCTV request details.

Run `supabase/migrations/202611290017_linked_lost_report_recovery.sql` to activate optional lost-report linking when the student claims a found item. Only the claimant’s own open lost report from the same campus can be linked. Security handover changes the linked report to Recovered and removes it from active listings and future watchlist matches.

Migration `018` enables callbacks for a finder when a Security Officer filed on their behalf, and lets a student close their own open lost report when no active claim is linked. Migration `019` filters and pages campus listings in PostgreSQL instead of searching only the newest 200 records.

### Existing live CampusFind project

For the established LPU project, run `supabase/releases/lpu-release.sql` in SQL Editor to apply the pending changes in one transaction. It assumes the core accounts, email domains, campus scope, LPU mapping, dashboard callback migration 008, and regular-email Security Officer setup are present. It preserves existing reports and verified accounts. The Edge Function and SMTP provider are configured separately; voucher issuance still needs university approval.

Run `supabase/migrations/202611290020_manual_cctv_review.sql` after the current release to allow Security Officers to close a review directly with a student-facing outcome.
