# SpeedMoney — UI States & Illustrations Action Plan

This document defines the standardized UI state taxonomy, the downloaded free illustration pack, a codebase audit across all three Flutter apps (`customer`, `agent`, `admin`), and a phased implementation plan aligned with `AGENTS.md` (SOLID, `flutter_riverpod`, `go_router`, `package:material_ui/material_ui.dart`).

---

## 1. Fintech UI State Taxonomy

In a lending platform, blank screens or generic errors create immediate user anxiety. Every non-happy-path state across `customer`, `agent`, and `admin` must map to one of the following **12 canonical UI states**:

| State ID | Category | When It Appears | Fintech UX Copy Rule | Primary Action |
|---|---|---|---|---|
| `empty` | Zero Data | No loans, no repayments, no handovers, no assigned portfolio | Explain what will appear here and how to start | Contextual CTA (e.g., *Explore Loan Products*) |
| `noResults` | Filtered Empty | Search query or status filter returns 0 matches | Echo the active filter; never imply data was lost | *Clear Filters* / *Reset Search* |
| `notFound` | 404 / Broken Link | Unknown GoRouter route, expired deep link, deleted loan/receipt ID | Keep app shell/chrome intact; avoid technical "404" jargon | *Go to Dashboard* |
| `offline` | Connectivity | No network / `SocketException` / timeout | Reassure that saved data/funds are safe; disable unsafe mutations | *Retry Connection* |
| `serverError` | API / 5xx Failure | Unexpected backend error or `5xx` response | Calm, non-alarming copy; avoid raw stack traces or codes | *Try Again* + *Contact Support* |
| `accessDenied` | 403 / AuthZ | Role mismatch, suspended account, expired/revoked session | Explain clearly without leaking internal security rules | *Sign In Again* / *Go Back* |
| `pendingReview` | Workflow Wait | Underwriting in review, KYC verification pending, handover awaiting approval | Set clear expectations on next steps and SLA | *View Status* / *Refresh* |
| `confirmed` | Success | Loan disbursed, payment settled, onboarding completed, handover accepted | Confirm reference ID / amount and next milestone | *Continue* / *View Receipt* |
| `maintenance` | Feature / System | Scheduled maintenance window or temporarily disabled feature flag | State expected availability window if known | *Check Again* |
| `emptyInbox` | Notifications | Zero notifications or unread messages | Confirm account is up to date | *Back to Home* |
| `emptyDocuments` | Documents / KYC | No generated statements, agreements, receipts, or uploaded KYC docs | Explain when documents are generated | *Apply / Upload* or *Refresh* |
| `emptySupport` | Support / Grievances | No open complaints or support tickets | Reassure support availability | *Raise a Complaint* |

---

## 2. Downloaded Illustration Pack (unDraw — Free Open License)

All 12 SVG illustrations have been downloaded from **unDraw** (`balazser/undraw-svg-collection`, open-source unDraw license — free for commercial use without attribution) into `docs/assets/illustrations/states/` and pre-tinted from unDraw's default `#6c63ff` to SpeedMoney's primary emerald `#00B074` (with CSS `var(...)` stripped so they render cleanly in `flutter_svg`).

| State ID | File | Size |
|---|---|---|
| `empty` | [empty.svg](file:///c:/Users/gurun/Documents/PROJECTS/active/speedmoney/docs/assets/illustrations/states/empty.svg) | 21.6 KB |
| `noResults` | [no-data.svg](file:///c:/Users/gurun/Documents/PROJECTS/active/speedmoney/docs/assets/illustrations/states/no-data.svg) | 2.7 KB |
| `notFound` | [page-not-found.svg](file:///c:/Users/gurun/Documents/PROJECTS/active/speedmoney/docs/assets/illustrations/states/page-not-found.svg) | 23.7 KB |
| `serverError` | [server-down.svg](file:///c:/Users/gurun/Documents/PROJECTS/active/speedmoney/docs/assets/illustrations/states/server-down.svg) | 6.8 KB |
| `offline` | [going-offline.svg](file:///c:/Users/gurun/Documents/PROJECTS/active/speedmoney/docs/assets/illustrations/states/going-offline.svg) | 3.3 KB |
| `accessDenied` | [access-denied.svg](file:///c:/Users/gurun/Documents/PROJECTS/active/speedmoney/docs/assets/illustrations/states/access-denied.svg) | 11.5 KB |
| `pendingReview` | [pending-approval.svg](file:///c:/Users/gurun/Documents/PROJECTS/active/speedmoney/docs/assets/illustrations/states/pending-approval.svg) | 9.0 KB |
| `confirmed` | [confirmed.svg](file:///c:/Users/gurun/Documents/PROJECTS/active/speedmoney/docs/assets/illustrations/states/confirmed.svg) | 3.3 KB |
| `maintenance` | [maintenance.svg](file:///c:/Users/gurun/Documents/PROJECTS/active/speedmoney/docs/assets/illustrations/states/maintenance.svg) | 9.4 KB |
| `emptyInbox` | [notify.svg](file:///c:/Users/gurun/Documents/PROJECTS/active/speedmoney/docs/assets/illustrations/states/notify.svg) | 4.1 KB |
| `emptyDocuments` | [documents.svg](file:///c:/Users/gurun/Documents/PROJECTS/active/speedmoney/docs/assets/illustrations/states/documents.svg) | 9.8 KB |
| `emptySupport` | [active-support.svg](file:///c:/Users/gurun/Documents/PROJECTS/active/speedmoney/docs/assets/illustrations/states/active-support.svg) | 11.9 KB |

---

## 3. Current Codebase Audit (3 Apps)

| App | Current State Widgets | Gaps Found |
|---|---|---|
| **`customer/`** | `EmptyState` in [loan_ui.dart](file:///c:/Users/gurun/Documents/PROJECTS/active/speedmoney/customer/lib/features/loans/presentation/widgets/loan_ui.dart#L385-L386) (icon-only, no illustration); used in `inbox_screens.dart`, `loan_screens.dart`, `apply_screen.dart`, `statement_screen.dart`, `help_screens.dart`, `onboarding_screen.dart` | No `flutter_svg` dependency; icon-only `EmptyState`; no `GoRouter` `errorBuilder` (404 page); no distinction between `offline` vs `serverError` vs `noResults`. |
| **`agent/`** | `EmptyState(String message)` in [agent_ui.dart](file:///c:/Users/gurun/Documents/PROJECTS/active/speedmoney/agent/lib/core/ui/agent_ui.dart#L83-L84) (text-only); used in `home_screen.dart`, `loan_screens.dart`, `account_screens.dart` | Text-only `EmptyState` (no icon, no illustration, no retry/CTA); no `GoRouter` `errorBuilder` (404 page); `errorText(e)` is raw text without recovery action. |
| **`admin/`** | `errorText(e)` in [async_view.dart](file:///c:/Users/gurun/Documents/PROJECTS/active/speedmoney/admin/lib/core/widgets/async_view.dart#L7) | No unified illustrated `EmptyState` or `AppStateView` widget; no `GoRouter` `errorBuilder` (404 page) for invalid entity/loan/user deep links. |

---

## 4. Phased Implementation Action Plan

### Phase 1 — Asset & Dependency Setup (All 3 Apps)
1. Copy `docs/assets/illustrations/states/*.svg` into each app's asset bundle:
   - `customer/assets/images/states/`
   - `agent/assets/images/states/`
   - `admin/assets/images/states/`
2. Add `flutter_svg` to `dependencies` and register `assets/images/states/` in `pubspec.yaml` for `customer/`, `agent/`, and `admin/`.
3. Run `flutter pub get` in all three apps.

### Phase 2 — Shared UI State Contract (SOLID / OCP)
Create a single-responsibility `AppStateView` widget (and `AppStateKind` enum) in each app's `core/widgets/` (or `core/ui/`):
- **Enum `AppStateKind`** maps each of the 12 states to its SVG asset path and fallback `IconData` (no `if/else` chains in screens — OCP via enum/map).
- **Widget `AppStateView`** (`StatelessWidget`):
  - Renders `RepaintBoundary` → `SvgPicture.asset(..., height: compact ? 110 : 150)` with graceful `placeholderBuilder` / fallback icon.
  - Displays `title`, reassuring `message`, optional primary `FilledButton` / `PrimaryPillButton` CTA, and optional secondary `TextButton` (e.g., *Contact Support* or *Go to Dashboard*).
  - Supports `compact: true` for inline cards/panels and full-screen layout for 404/offline/error views.
  - Keep existing `EmptyState` constructors working as thin wrappers around `AppStateView` during migration so no existing callers or tests break.

### Phase 3 — Per-App Integration

#### A. `customer/`
1. **`GoRouter` 404 Handler** ([app_router.dart](file:///c:/Users/gurun/Documents/PROJECTS/active/speedmoney/customer/lib/core/router/app_router.dart)): Add `errorBuilder` rendering `AppStateView(kind: AppStateKind.notFound, ...)` with a *Go to Dashboard* CTA.
2. **Error / Offline Mapping**: In `AsyncBody` ([loan_ui.dart](file:///c:/Users/gurun/Documents/PROJECTS/active/speedmoney/customer/lib/features/loans/presentation/widgets/loan_ui.dart)) and `onboarding_screen.dart`, map `ApiException(status: 0, code: 'NETWORK')` to `AppStateKind.offline` (`going-offline.svg`) and other errors to `AppStateKind.serverError` (`server-down.svg`).
3. **Domain-Specific Empty States**:
   - `inbox_screens.dart`: Notifications → `emptyInbox`, Documents → `emptyDocuments`, Rewards → `empty`.
   - `loan_screens.dart` & `statement_screen.dart`: No loans / nothing to repay / empty statement → `empty` / `emptyDocuments`.
   - `help_screens.dart`: No complaints → `emptySupport`, thread load error → `offline` / `serverError`.

#### B. `agent/`
1. **`GoRouter` 404 Handler** ([app_router.dart](file:///c:/Users/gurun/Documents/PROJECTS/active/speedmoney/agent/lib/core/router/app_router.dart)): Add `errorBuilder` with `AppStateKind.notFound`.
2. **Upgrade `EmptyState` in [agent_ui.dart](file:///c:/Users/gurun/Documents/PROJECTS/active/speedmoney/agent/lib/core/ui/agent_ui.dart)**: Replace plain text with `AppStateView` supporting optional `AppStateKind` and `onRetry`.
3. **Wire Screens**:
   - `home_screen.dart`: Nothing due today → `confirmed` or `empty` with positive copy.
   - `loan_screens.dart`: No assigned loans → `empty`; no visits logged → `emptyDocuments`.
   - `account_screens.dart`: No handovers → `empty`.
   - `collect_screen.dart`: QR load error → `serverError` (compact) with *Tap to Retry*.

#### C. `admin/`
1. **`GoRouter` 404 Handler** ([app_router.dart](file:///c:/Users/gurun/Documents/PROJECTS/active/speedmoney/admin/lib/core/router/app_router.dart)): Add `errorBuilder` with `AppStateKind.notFound` for invalid `/loans/:id`, `/users/:id`, or `/agents/:id` URLs.
2. **Upgrade `async_view.dart`** ([async_view.dart](file:///c:/Users/gurun/Documents/PROJECTS/active/speedmoney/admin/lib/core/widgets/async_view.dart)): Render `AppStateView(kind: AppStateKind.offline / serverError)` with a *Retry* button instead of raw error text.
3. **Queue & Table Empty States**: Add `AppStateKind.noResults` (*Clear Filters*) for filtered underwriting/disbursement/user tables and `AppStateKind.empty` for empty queues.

### Phase 4 — Verification
1. Run `flutter analyze` and `flutter test` across `customer/`, `agent/`, and `admin/` (per `AGENTS.md`).
2. Add widget tests for `AppStateView` (verifying SVG asset resolution, primary/secondary CTA callbacks, `compact` mode, and `GoRouter` `errorBuilder` 404 rendering).
3. Verify visual rendering at `320px` mobile width, `1280px` desktop width, and `1.5x` accessibility `textScaler` to ensure zero overflow.
