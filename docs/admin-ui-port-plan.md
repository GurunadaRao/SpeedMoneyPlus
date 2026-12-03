# Admin app — UI port from the archive (action plan)

**Goal:** the admin console looks and feels like the archived product (`archive/SpeedMoney/sm-admin`), not a prototype.
**Scope:** UI only. Every screen keeps today's data layer (Riverpod providers → `/api/admin/*`). No archive data code
(Provider, direct Firestore reads, `sm_auth_core`) is brought over.

Source: 101 files, ~31,800 lines. Target today: 8,100 lines, 20 screens, 87 tests green.

---

## 1. What the archive is made of

| Layer | Archive files | What it gives |
| --- | --- | --- |
| Design tokens | `core/theme/app_tokens.dart`, `app_colors.dart`, `app_semantic_colors.dart`, `app_color_scheme.dart` | 4-dp spacing, M3 radius scale, sizes (56 CTA/field, 640/840 content widths), icon sizes, elevations, window size classes; emerald `#00785A` primary + navy `#0B2545` voice, semantic warning/danger/success tones |
| Typography | `app_text_theme.dart` + `assets/fonts/GoogleSans-*` | Google Sans, full M3 type scale + extras |
| Component themes | `app_component_themes.dart` (319), `app_theme.dart`, `app_motion.dart` | Buttons, fields, cards, chips, dialogs, nav, page transitions (fade-slide) |
| UI kit (`shared/ui`) | 22 widgets | `AdminPageHeader`, `AppCard`/`AppSectionCard`, `AppBadge`, `AppButton`, `AppTextField`, `AppDetailRow`/`AppKeyValue`, `AppSection`/`AppSectionHeader`/`AppSectionDivider`, `AppSkeleton*`, `AppStateView`/`AppEmptyState`/`AppErrorState`/`AppResultView`, `AppAlert`, `AppDialogs`, `AppBottomActionBar`, `AppUploadTile`, `CurrencyText`, `AppFadeSlide`/`AppPressable`, `BrandLogo` |
| Toasts | `core/utils/app_toast.dart` | Branded success/error/info toasts |
| Shell | `admin_shell.dart` (926) | Sidebar with header + profile row + section labels + nav tiles, drawer on phones, page header |
| Screens | 20 screens, 6 loan-stage screens, 20 panels/sections | see §2 |

## 2. Screen map (archive → current app)

| # | Archive screen (lines) | Current screen / route | Server API | Notes |
| --- | --- | --- | --- | --- |
| 1 | `admin_login_screen` (439) | `auth/login_screen` `/admin/login` | `/admin/auth/login` (+2FA) | keep 2FA step, restyle |
| 2 | `splash_screen` (88) | `splash/splash_screen` | – | |
| 3 | `admin_shell` (926) | `core/shell/admin_shell` | `/me`, `/overview` | sidebar header, profile row, section labels; header buttons already removed |
| 4 | `admin_overview_screen` (615) + `admin_home_screen` (855) | `console/overview_screen` `/admin/home` | `/overview`, `/analytics/kpis` | KPI cards, queues, recent activity |
| 5 | `admin_notifications_screen` (405) | `console/notifications_screen` | `/notifications` | |
| 6 | `admin_request_detail_screen` (767) + `customer_portal/stages/*` (6,166) + `horizontal_loan_stages_bar`, `send_back_button`, `resubmitted_banner`, `batch_return_dialog`, `kyc_documents_verification_panel` (634), `agreement_verification_panel` (1,016) | `loans/loan_detail_screen` `/admin/requests/:id` | `/loans/:id`, `/pii`, `/documents`, `/payments`, actions | **largest piece**: stage bar + per-stage pages (biodata, documents, bank, agreement, disbursement, audit trail) |
| 7 | loan queues inside `admin_home_screen` | `loans/loans_queue_screen` (5 status routes + all) | `/loans` | |
| 8 | `admin_products_screen` (575), `admin_create_product_screen` (238), `widgets/product_form/*` (1,097) | `catalog/products_screen`, `product_form_screen` | `/loan-products` | product cards; form split into section cards (basic info, logo, amounts, tenures, repayment) |
| 9 | `manage_loan_charges_screen` (688) | `catalog/charges_screen` | `/loan-charges` | |
| 10 | `admin_users_screen` (2,226), `admin_user_detail_screen` (652), `widgets/customer_dossier/*` (1,944), `erase_customer_flow` (173) | **new** `customers` feature | `/customers`, `/customers/:uid`, `/users/:uid/access`, `/users/:uid/erase` | list + dossier (identity, onboarding, employment, bank, loans, receipts) |
| 11 | `admin_profile_requests_screen` (363) | **new** | `/profile-edit-requests` (+approve/reject) | |
| 12 | `admin_agents_screen` (1,082), `admin_agent_detail_screen` (1,364), `admin_create_agent_screen` (687), `agent_dossier/agent_receipts_section` (564) | **new** `agents` feature (today only performance) | `/agents`, `/agents/:id/*`, `/handovers` | |
| 13 | `finance_reports_admin_screen` (860) | `accounting/accounting_screen` | `/accounting/*`, `/reports` | |
| 14 | `receipt_detail_screen` (248) | **new** | `/generated-documents/:id/download`, `/loans/:id/payments` | |
| 15 | audit (`common/audit`, `stage_audit_trail_screen`) | `audit/audit_screen` | `/audit` | |
| 16 | `admin_banners_screen` (524), `admin_banner_editor_screen` (351) | – | **none** | ⚠ needs a server module first (out of UI-only scope) |
| – | screens the archive never had | grievances, data requests, adjustments, payment reviews, risk, config, 2FA/staff security, agent performance | existing | restyled with the same kit for one consistent look |

## 3. Phases

Each phase ends with `flutter analyze` (No issues) + `flutter test` (all pass) + a phone check, and a `WORK_LOG` row.

| Phase | Work | Size |
| --- | --- | --- |
| **P0 Foundations** | Google Sans fonts + logos into `assets/`; port tokens, colors, semantic colors, color scheme, text theme, component themes, motion; `AppToast`. `AdminColors` becomes a thin alias of the new tokens so existing screens keep compiling | ~1.2k |
| **P1 UI kit** | Port the 22 `shared/ui` widgets into `core/ui/` (pure widgets, no data) + widget tests for the stateful ones | ~2.3k |
| **P2 Shell + auth** | Sidebar/drawer/profile row/section labels exactly as archive; login (keeps 2FA), splash, lock | ~1.5k |
| **P3 Home** | Overview dashboard + notifications | ~1.5k |
| **P4 Loans** | Queues; loan detail with horizontal stage bar and stage pages (biodata, documents + KYC panel, bank, agreement panel, disbursement, audit trail); send-back, batch return, resubmitted banner | ~8k |
| **P5 Catalogue** | Products list/cards, product form section cards, charges | ~2.6k |
| **P6 Customers** | List, dossier sections, access/erase flow, profile edit requests | ~4.5k |
| **P7 Agents** | List, detail (assignments, collections, receipts), create agent, handovers; merge with agent performance | ~3.7k |
| **P8 Finance & receipts** | Finance reports, receipt detail, adjustments, payment reviews | ~2k |
| **P9 Restyle the rest** | Grievances, data requests, risk, config, audit, security — same kit | ~1.5k |
| **P10 Polish** | Empty/loading/error states everywhere, motion, responsive pass (phone/tablet/desktop), accessibility labels | – |

## 4. Rules for the port

- Copy layout, spacing, colours, typography and component structure **exactly**; replace archive data calls with the
  existing providers. Where the archive shows a field the server does not return, leave it out (no fake data).
- `package:material_ui/material_ui.dart` imports, Riverpod only, `currencyFormatter` for money (AGENTS.md).
- One widget per concern; archive files over ~600 lines are split (sections → widgets).
- Permissions stay enforced through `PermissionGate` / nav permissions.

## 5. Decisions needed

1. **Home Banners** (§2 #16): add a server module (collection + admin CRUD + customer read) or drop the screen?
2. **Fonts:** ship Google Sans (archive) — confirm licence is fine for you (OFL text is included in the archive).

---

## 6. Status (live tracker — update after every module)

Mandate (2026-12-03): port **every** archive screen/tab, archive design, customer + admin connected end to end
(application → disbursement), no approval gates, per-module tests + report in `docs/reports/`, notify at the end.

| Module | Status | Report |
| --- | --- | --- |
| P0 design system (fonts, tokens, themes) | ✅ done | in WORK_LOG 2026-12-03 |
| P1 UI kit (`admin/lib/core/ui/`) | ✅ done | in WORK_LOG |
| Home banners: server + admin list/editor | ✅ done | `docs/reports/banners.md` |
| Home banners: customer carousel | ✅ done | `docs/reports/banners.md` |
| P2 shell (archive sidebar/profile row) + login + splash | ✅ done | `docs/reports/p2-shell-login.md` |
| P3 overview + notifications | ✅ dashboard done (notifications → P9) | `docs/reports/p3-dashboard.md` |
| P4 loans: queues + detail stages | ✅ done | `docs/reports/p4-loans.md` |
| P5 products + charges | ✅ list done (form section-cards follow-up) | `docs/reports/p5-products.md` |
| P6 customers + dossier + profile edit requests | ✅ done | `docs/reports/p6-customers.md` |
| P7 agents (list, detail, create, handovers) | ✅ done | `docs/reports/p7-agents.md` |
| P8 finance reports + receipts | ◐ accounting themed; archive restyle + receipt screen open | `docs/reports/e2e-application-to-disbursement.md` |
| P9 restyle remaining screens | ◐ theme applied; bespoke archive cards open | |
| E2E: customer apply → admin review → bank → agreement → disbursement (server suite + device run) | ✅ server 550/0, apps 114 + 68 (device run by hand pending) | `docs/reports/e2e-application-to-disbursement.md` |
| Final notification | ☐ | |

Dev stack: emulators `firebase emulators:start --only firestore,auth --project v-max-df646` (server/),
server `FIRESTORE_EMULATOR_HOST=127.0.0.1:8180 FIREBASE_AUTH_EMULATOR_HOST=127.0.0.1:9199 DEV_RELAX_LIMITS=true node --env-file-if-exists=.env src/server.js`,
`adb reverse tcp:8860/9199/8180`, apps `flutter run -d <device> --dart-define=USE_FIREBASE_EMULATOR=true`.
Admin seed (emulator only): admin@sm.in / Admin@1234 (super_admin). Test emulator: `npm run test:emu:iso` (ports 8181/9198/9152;
kill orphan java on 8181 if "port taken").
