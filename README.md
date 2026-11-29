# CampusFind

### Smart Campus Lost & Found Platform

**Find It. Return It. Earn Respect.**

CampusFind is a smart, campus-focused Lost & Found platform proposed for **TECH4SOCIETY 2026 – Round 1 (ED-05)**. It aims to make reporting, finding, verifying, and returning lost belongings easier, safer, and more transparent for students and university staff.

The central idea is simple: when someone loses an item, they should be able to report it quickly and find a possible match. When someone finds an item, CampusFind should make returning it secure, convenient, and rewarding.

> **Project scope:** CampusFind is focused on campus Lost & Found. It is not intended to become a general campus-management application.

---

## The Problem

On a college campus, belongings can be misplaced in classrooms, libraries, laboratories, cafeterias, playgrounds, hostels, and other common areas. The current process is often informal:

- Students may not know where to report a lost or found item.
- Lost-item information is scattered across groups, notice boards, and conversations.
- A person who finds an item may not know how to contact its owner safely.
- Owners may have difficulty proving that an item belongs to them.
- Valuable items and important documents need a more careful verification and handover process.
- A finder may feel that keeping a valuable item is more beneficial than returning it.

CampusFind proposes one official and organized place to manage this process.

## Goals

- Make lost and found reporting simple and accessible.
- Help users discover possible matches between lost and found reports.
- Keep item photos, videos, and ownership clues protected.
- Make ownership verification and physical handover an official process.
- Give finders a meaningful reason to return items.
- Provide status updates so users can follow the recovery process.
- Keep sensitive review processes restricted to authorized university officials.

---

## Key Features

The features below are divided into **implemented functionality** and the **proposed product roadmap**. A proposed feature should not be considered available until it has been developed, tested, and enabled by the university.

### 1. Student features

- **Student accounts:** Sign up and sign in through the configured authentication system.
- **Report a lost item:** Submit details such as item name, category, description, last-seen location, date, approximate time, and photo.
- **Report a found item:** Submit details of an item that has been found and coordinate its deposit with the campus Security Office.
- **Search found items:** Search items that have been received and confirmed by Security staff.
- **Submit a claim:** Claim a found item and provide private identifying details or proof of ownership.
- **Track activity:** Follow lost reports, found reports, claims, review requests, notifications, and rewards from the dashboard.
- **Watchlist:** Keep track of relevant lost-item listings and possible matches.
- **Profile management:** Manage account details supported by the application.

### 2. Security Officer features

- Review reports for the assigned campus.
- Handle finder callbacks and found-item deposit intake.
- Confirm physical receipt of found items before making them available in searchable custody listings.
- Review claims and verify ownership using details that are not exposed publicly.
- Record the verified handover of an item to its owner.
- Handle eligible university review requests, including manual CCTV review where campus policy and permissions allow.

### 3. Main Admin features

- Manage campus staff access and assign authorized Security Officers.
- Manage campus-level settings and contact information.
- View campus activity information.
- Configure reward and semester-recognition settings.
- Support priority handling for important-document reports.

### 4. Smart AI assistant — implemented

CampusFind includes a multilingual AI assistant powered by a Supabase Edge Function and the Gemini API.

Current capabilities:
- Accepts item descriptions in supported languages and extracts structured lost-item details to help populate the report form.
- Provides a conversational assistant with text and browser-supported voice interaction.
- Supports English, Hindi, Punjabi, Tamil, and Telugu language options in the AI service.
- Checks the signed-in user's student role before processing requests.
- Limits message length and conversation history, and does not claim to search live listings, submit claims, or complete actions in chat mode.

The assistant is a guidance and report-entry aid. It does not establish ownership, approve claims, or replace Security Officer verification. AI availability depends on correct Edge Function deployment, Gemini API configuration, quota, and browser speech support.

### 5. Smart item matching and notifications — proposed enhancements

The planned matching system may consider:

- Item name and category.
- Description and distinctive characteristics.
- Location where the item was lost or found.
- Date and approximate time.
- Photos, where image-based matching is available and approved.

The system could notify a user when a new found-item report appears to match their lost report. Matches should be presented as suggestions for review, not as confirmed identity.

### 6. Photo/video verification and item tracking — proposed

For cases where additional evidence is useful, CampusFind may support a controlled photo/video evidence workflow:

- A student or finder submits relevant media through an approved process.
- Authorized university officials review the submitted media.
- Media remains restricted to authorized officials and is not displayed publicly.
- The review result and item status can be recorded so the case can be tracked.
- Access should be limited and logged, with retention based on university policy.

This is intended for relevant cases, not every complaint. The university should define eligibility rules, acceptable evidence, access permissions, and retention periods before enabling it.

### 7. CCTV-assisted search — restricted proposed capability

CCTV assistance may help authorized officials investigate eligible reports when an item may have been lost in a camera-covered area.

Possible workflow:

1. The student submits the relevant location, date, and approximate time.
2. The request is screened under university rules.
3. An authorized Security Officer decides whether a review is justified.
4. If approved and footage is available, the officer reviews it through the university's CCTV system.
5. The officer records an appropriate outcome in CampusFind, and the student can track the request status.

**Privacy and limitations:**

- CCTV review is not required for every complaint.
- Requests should be limited to eligible and justified cases, such as important identity/academic documents, high-value belongings, or special circumstances defined by the university.
- Raw footage and live camera feeds must remain within the university's authorized CCTV system.
- Students must not receive unrestricted access to surveillance footage.
- Any future automated analysis must follow university approval, privacy safeguards, and applicable rules.
- Camera coverage, footage retention, and permissions can limit whether a review is possible.
- A CCTV review cannot guarantee that an item will be located.

The current repository supports a **manual, staff-managed review workflow**. It does not provide live CCTV access or automatic AI-based camera tracking.

### 8. Finder rewards and motivation

A successful Lost & Found platform also needs to encourage people to return items. CampusFind proposes positive recognition for honest finders.

Potential mechanisms include:

- **Finder points:** Award points after an authorized officer confirms a successful handover.
- **University-approved vouchers:** Allow eligible points to be redeemed only after the university approves the funding and redemption process.
- **Recognition:** Provide semester-based recognition or certificates for eligible finders.
- **Appreciation:** Show a record of successful returns and positive contribution.

The purpose is to make returning an item more rewarding and respected than keeping it. Rewards must never replace ownership verification or create an incentive to submit false reports.

**Implemented in the current project:** verified handovers can award 100 finder points, and semester recognition can be configured. Voucher redemption remains dependent on university approval and funding.

### 9. Secure ownership verification and handover — proposed enhancements

Possible future safeguards include:

- Private ownership questions that are not visible in public listings.
- Checking a unique identifying detail or proof before releasing an item.
- OTP-based confirmation or QR-assisted handover, if approved and implemented.
- A recorded handover status so both the student and Security Office can track completion.

An AI match, photo similarity, or public description must never be treated as sufficient proof of ownership on its own.

---

## Current Implementation vs. Roadmap

| Area | Current project status |
|---|---|
| Student authentication and profiles | Implemented using configured Supabase Auth |
| Lost and found reports | Implemented |
| Search and campus-scoped listings | Implemented |
| Claims and staff ownership verification | Implemented |
| Security Office deposit and handover workflow | Implemented |
| Dashboard, notifications, and watchlist | Implemented |
| Finder points (100 per verified return) | Implemented |
| Semester recognition configuration | Implemented |
| Voucher redemption | Configurable; keep disabled until university approval |
| Multilingual AI report assistance and conversational chat | Implemented through the campus-agent Edge Function; requires Gemini configuration |
| Voice interaction | Implemented in supported browsers; depends on browser speech APIs |
| AI-based automatic image matching | Not confirmed as implemented in the current repository |
| Automated CCTV object tracking or live CCTV access | Not implemented; CCTV requests are handled manually by authorized university staff |
| Student access to raw CCTV footage | Not provided |
| OTP/QR handover | Roadmap item unless separately implemented |
| Photo/video evidence upload and review | Subject to the controlled process and university policy; separate from the AI assistant |

## Official Workflow

The intended recovery process is:

1. **Report:** A student or finder submits the item details.
2. **Receive:** A found item is deposited with the campus Security Office.
3. **Verify listing:** Authorized staff confirm physical receipt before the item appears in searchable custody listings.
4. **Find a match:** A student searches or receives a possible match notification.
5. **Claim:** The student submits a claim with private ownership details.
6. **Verify ownership:** Security staff check the claim and evidence.
7. **Handover:** The item is returned and the handover is recorded.
8. **Recognize the finder:** Eligible points or recognition are credited after verified return.

This official process is intended to reduce false claims, protect belongings, and keep a clear record of recovery.

---

## Technology Stack

### Current repository

- **Frontend:** HTML5, CSS3, JavaScript
- **Backend services:** Supabase
- **Authentication:** Supabase Auth
- **Database:** Supabase PostgreSQL
- **File storage:** Supabase Storage with private item-photo storage
- **Server-side function:** Supabase Edge Function for student login aliases
- **Database security:** PostgreSQL Row Level Security (RLS), campus-scoped data access, and role-based permissions
- **Local database testing:** PGlite-based migration smoke test

The initial concept explored a Python/Flask and SQLite approach. The current repository has evolved to use Supabase for authentication, database, storage, and server-side functions. This README describes the current repository stack.

## User Roles

| Role | Responsibilities |
|---|---|
| Student | Create reports, search deposited items, submit claims, request eligible university reviews, and track activity/rewards |
| Security Officer | Handle deposits, callbacks, claim verification, handovers, and eligible manual review requests for the assigned campus |
| Main Admin | Manage staff access, campus settings, reward configuration, and campus activity |

Student records and staff access are scoped to the relevant campus. Public signup creates student accounts; official staff permissions must be assigned to verified accounts.

---

## Project Structure

The repository contains page files and supporting scripts for the student, staff, and administration workflows. A representative structure is:

```text
.
├── index.html
├── signup.html
├── login.html
├── reset-password.html
├── dashboard.html
├── staff.html
├── security-official-login.html
├── report-lost.html
├── report-found.html
├── search.html
├── lost-listings.html
├── claim.html
├── cctv-review.html
├── styles/
├── scripts/
├── supabase/
│   ├── migrations/
│   ├── functions/
│   └── releases/
├── tests/
└── tools/
```

The actual repository tree is the source of truth; this overview is representative.

## Getting Started

### Prerequisites

- Git
- Python 3
- A Supabase project
- A modern web browser

### 1. Clone the repository

```bash
git clone https://github.com/adeshkumarsingh/Campus-Lost-and-Found.
cd Campus-Lost-and-Found.
```

### 2. Configure Supabase

1. Create or open the Supabase project for CampusFind.
2. Configure the project URL and publishable/anon key in the frontend configuration file used by the project (for example, `scripts/supabase-config.js`).
3. Never put a Supabase `service_role` key or any other secret in browser JavaScript or commit it to Git.
4. Apply the database migrations in the order described in [`SUPABASE-SETUP.md`](SUPABASE-SETUP.md).
5. Configure university email domains and campus mappings.
6. Create or invite official accounts and assign the correct campus and role using the setup guide.
7. Deploy the `student-login` Edge Function if mobile-number or registration-number sign-in is required.
8. Configure email confirmation, password-reset redirect URLs, and production SMTP before production use.

Read [`SUPABASE-SETUP.md`](SUPABASE-SETUP.md) before applying database changes.

### 3. Run locally

From the project root:

```bash
python -m http.server 8000 --bind 127.0.0.1
```

Open `http://127.0.0.1:8000/` in your browser.

### 4. Build for deployment

```bash
python tools/build_site.py
```

Publish only the generated `dist` folder to an HTTPS static host. Complete the authenticated acceptance checks in `SUPABASE-SETUP.md` before making a campus deployment public.

---

## Security and Privacy Principles

- Keep the Supabase service-role key on the server only.
- Use Row Level Security and campus-scoped authorization for private records.
- Restrict official queues and review details to authorized staff.
- Keep raw CCTV footage inside the university's authorized CCTV system.
- Keep private ownership clues out of public listings.
- Do not place passwords, PINs, full identity-document numbers, or unnecessary sensitive data in report descriptions.
- Follow the masking instructions shown for document and ID-card photos.
- Use HTTPS and configure production authentication, email, and redirect settings.
- Define access, audit, and retention rules before enabling any photo/video or CCTV-related review.
- Do not treat AI suggestions or image similarity as proof of ownership.

## Testing

The setup guide includes acceptance checks for:

- Signed-out access restrictions.
- Student report creation and dashboard visibility.
- Security Officer deposit confirmation.
- Claim review and verified handover.
- Finder reward crediting.
- Separation of records between campuses.
- Manual CCTV review outcome and student notification.
- Voucher redemption controls.

A local database migration smoke test is documented as:

```bash
node tests/campus-db-smoke.cjs
```

It requires the PGlite dependency described by the project setup and uses fictional test data rather than modifying the hosted database.

## Limitations and Responsible Use

- Not every complaint qualifies for a CCTV or special evidence review.
- CCTV review is a manual university process. CampusFind records the request and staff-entered outcome; it does not connect to cameras, ingest footage, or provide students access to recordings.
- AI report assistance and chat depend on the deployed `campus-agent` Edge Function, Gemini API key/model configuration, quotas, and network availability.
- Browser voice features depend on browser speech-recognition and speech-synthesis support; typed interaction remains the fallback.
- AI-generated details and suggestions must be checked by the student. AI output is not proof of ownership and cannot authorize handover.
- Finder points are credited for verified returns. Voucher redemption requires university approval and funding.
- Real campus deployment requires correct campus configuration, staff authorization, privacy rules, production email settings, and operational approval.

## Future Roadmap

Potential future enhancements, subject to development, testing, and university approval:

- AI-based image matching between submitted lost and found item photos.
- More advanced matching and relevance ranking.
- Additional secure handover options such as OTP or QR verification.
- Controlled photo/video evidence submission and official review, if approved by the university.
- Further improvements to finder recognition and university-approved rewards.
- Carefully governed CCTV-assisted search workflows; manual university review remains the current model.

## Contributing

Suggestions and contributions are welcome.

1. Create a feature branch.
2. Keep the project focused on campus Lost & Found.
3. Preserve campus authorization, ownership verification, and privacy safeguards.
4. Test Student, Security Officer, and Main Admin workflows.
5. Update setup documentation when configuration or migrations change.
6. Submit a pull request describing the change and the tests performed.

---

## Project Motto

**Find It. Return It. Earn Respect.**
