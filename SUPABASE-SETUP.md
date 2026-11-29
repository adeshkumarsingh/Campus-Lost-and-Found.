# CampusFind account setup

This setup enables live accounts. University-scoped reports and claims require the campus report migration below. CCTV and rewards are separate workflows.

1. In the CampusFind Supabase project, open SQL Editor and run the complete migration in `supabase/migrations/202611290001_campus_accounts.sql`.
2. For the local test, set the Authentication URL configuration to allow `http://127.0.0.1:8000/login.html` as a redirect URL. Keep email confirmation enabled. Use a permitted project test email or configure SMTP before testing with other addresses.
3. For mobile and registration-number sign-in, deploy `supabase/functions/student-login/index.ts` as `student-login` with JWT verification disabled, as defined in `supabase/config.toml`. It is a public password sign-in endpoint and uses Supabase Auth to verify the password. The service key stays in the Edge Function environment. Configure appropriate limits for public launch.
4. Create or invite staff through Supabase Authentication. In SQL Editor, assign the official role to the intended verified account. Replace the example email and choose `main_admin` or `security_official`.

```sql
update public.campus_profiles as p
set role = 'main_admin'
from auth.users as u
where u.id = p.user_id
  and lower(u.email) = lower('staff@example.invalid')
  and u.email_confirmed_at is not null
returning p.role;
```

5. Run `python -m http.server 8000 --bind 127.0.0.1` from the project folder. Open `http://127.0.0.1:8000/signup.html` to test student signup, then use `login.html` and `admin-login.html` to check the two account types.

Public signup always creates a student profile. Database policies allow accounts to read only their own profile. Students enter mobile and registration details during signup. Email confirmation does not independently verify the mobile number or institution enrollment.

## University email requirement

Run the migration in `supabase/migrations/202611290002_university_email.sql` after the accounts migration. The migration adds the exact domain `name.university.in`. If you ran the earlier version with `university.in`, update only those two allowlist entries in SQL Editor.

```sql
begin;
insert into public.campus_email_domains (domain)
values ('name.university.in')
on conflict (domain) do nothing;
delete from public.campus_email_domains where domain = 'university.in';
commit;
```

Student accounts need a confirmed address on the configured university list. Staff can use regular email with the appropriate assigned role. Migration 009 enables regular email for Security Officers.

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
