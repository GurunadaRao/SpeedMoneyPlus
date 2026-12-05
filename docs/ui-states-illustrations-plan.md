# SpeedMoney — Revised UI State PNG Illustrations Action Plan

**Scope:** `customer/`, `agent/`, and `admin/` (reflecting the latest screen removals and `admin/lib/core/ui/app_state_view.dart`).

---

## 1. Repository Audit: Current PNGs & State Widgets

### 1.1 Existing PNG Assets
- **`customer/assets/images/illustrations/`**: Contains only auth/onboarding (`register_mobile.png`, `register_otp.png`, `register_identity.png`, `register_biometric.png`, `register_security.png`) and product/home assets (`product_art_1..4.png`, `product_badge_1..4.png`, `autopay_phone.png`, `reference_people.png`).
- **`agent/assets/images/`** & **`admin/assets/images/`**: Contain only app icons and brand logos (`app_icon.png`, `app_logo.png`, `admin_logo.png`, `LOGO.png`).
- **Gap**: **0 null/empty/error/404/offline state PNGs** are currently placed in any of the three apps (`docs/assets/illustrations/states/` only holds the earlier SVG drafts).

### 1.2 Current State-Handling Architecture
| App | Existing State Widget | Current Rendering | Key Gaps |
|---|---|---|---|
| **`admin/`** | `AppStateView` ([app_state_view.dart](file:///c:/Users/gurun/Documents/PROJECTS/active/speedmoney/admin/lib/core/ui/app_state_view.dart)), `AppEmptyState` / `AppErrorState` ([app_empty_state.dart](file:///c:/Users/gurun/Documents/PROJECTS/active/speedmoney/admin/lib/core/ui/app_empty_state.dart)) | Icon-only (`AppStateKind { empty, error, offline, notFound }`) | No PNG illustration slot; no `noResults` / `emptyInbox` / `accessDenied` kinds; no `GoRouter` `errorBuilder` (404). |
| **`customer/`** | `EmptyState` & `AsyncBody` ([loan_ui.dart](file:///c:/Users/gurun/Documents/PROJECTS/active/speedmoney/customer/lib/features/loans/presentation/widgets/loan_ui.dart#L366-L405)) | Icon-only; all `AsyncBody` errors map to `LucideIcons.wifiOff` | No PNG support; no `offline` vs `serverError` split; no `GoRouter` `errorBuilder` (404). *(Note: `RewardsScreen`, `help_screens.dart`, and `privacy_screens.dart` were removed.)* |
| **`agent/`** | `EmptyState(String message)` & `AsyncBody` ([agent_ui.dart](file:///c:/Users/gurun/Documents/PROJECTS/active/speedmoney/agent/lib/core/ui/agent_ui.dart#L205-L240)) | Plain text-only `EmptyState`; raw `errorText` + `TextButton` | No illustration or icon; no `offline` vs `serverError` split; no `GoRouter` `errorBuilder` (404). |

---

## 2. Target PNG Asset Pack (`assets/images/states/`)

Place the generated transparent-background PNGs in `assets/images/states/` in **each** app (`customer/`, `agent/`, `admin/`) and declare `- assets/images/states/` in each `pubspec.yaml`.

| State Key | File Name | Used For | Target Dimensions / Size |
|---|---|---|---|
| `empty` | `state_empty.png` | Zero-data lists (no loans, no products, no handovers, no requests) | 360×360 px (`<= 50 KB`) |
| `noResults` | `state_no_results.png` | Search/filter returned 0 matches | 360×360 px (`<= 50 KB`) |
| `notFound` | `state_404.png` | `GoRouter` `errorBuilder` (404), missing product/loan/customer ID | 360×360 px (`<= 50 KB`) |
| `offline` | `state_offline.png` | Network unreachable / timeout (`status == 0` / `NETWORK`) | 360×360 px (`<= 50 KB`) |
| `serverError` | `state_error.png` | `5xx` / unexpected API failure | 360×360 px (`<= 50 KB`) |
| `accessDenied` | `state_access_denied.png` | `403` / suspended / unauthorized action | 360×360 px (`<= 50 KB`) |
| `emptyInbox` | `state_empty_inbox.png` | Notifications inbox empty | 360×360 px (`<= 50 KB`) |
| `emptyDocuments` | `state_empty_docs.png` | Statements, loan documents, notary docs, visit history empty | 360×360 px (`<= 50 KB`) |
| `confirmed` | `state_success.png` | Nothing due today / all collections settled / task complete | 360×360 px (`<= 50 KB`) |

---

## 3. Low-Latency & Zero-Highlight Rendering Standard

Every state illustration widget across all 3 apps must follow these rules:

1. **Zero-Latency Display**:
   - **Pre-warm at startup**: In each app's `SplashScreen` (`initState` → `addPostFrameCallback`), call `precacheImage(AssetImage(path), context)` for the core state PNGs (`state_empty.png`, `state_offline.png`, `state_error.png`, `state_404.png`). When any screen transitions to an empty or error state, the bitmap is already decoded in Flutter's `ImageCache` (**0 ms decode delay**).
   - **Bounded decode size**: Pass `cacheWidth: (displaySize * MediaQuery.devicePixelRatioOf(context)).round()` (capped at `512`) to `Image.asset(...)` to prevent oversized GPU texture uploads.
   - **No network/spinner wrapper**: Local PNGs render synchronously once cached; use `gaplessPlayback: true` so state switches never flicker a blank frame.
   - **Raster isolation**: Wrap `Image.asset` in `RepaintBoundary` and use `filterQuality: FilterQuality.medium`.
2. **Zero Highlight / Zero Ripple / Clean Blending**:
   - **Non-interactive image**: Never wrap the PNG in `InkWell`, `GestureDetector`, `InkResponse`, or `Material` with tap handlers. Only the CTA button below the text is tappable.
   - **No focus/selection highlight**: Wrap the decorative illustration in `ExcludeFocus(child: ...)` so keyboard/tab focus or `SelectionArea` never draws a highlight box around the PNG.
   - **Transparent PNGs**: Export PNGs with alpha transparency so they sit cleanly on `AppColors.background` / `surface` without a mismatched rectangular background box.
   - **Fixed-height slot**: Reserve `SizedBox(height: compact ? 104 : 148)` around the image with an `errorBuilder` falling back to the semantic `Icon` so missing assets never cause layout shifts.

---

## 4. Screen-by-Screen Mapping Across All 3 Apps

### 4.1 Customer App (`customer/`)
1. **Router 404** ([app_router.dart](file:///c:/Users/gurun/Documents/PROJECTS/active/speedmoney/customer/lib/core/router/app_router.dart)): Add `errorBuilder` → `AppStateView.notFound` (`state_404.png`, CTA: *Go to Dashboard*).
2. **Shared `AsyncBody` & `EmptyState`** ([loan_ui.dart](file:///c:/Users/gurun/Documents/PROJECTS/active/speedmoney/customer/lib/features/loans/presentation/widgets/loan_ui.dart)):
   - Map `ApiException` with `status == 0` / `code == 'NETWORK'` → `state_offline.png`; other errors → `state_error.png`.
   - Upgrade `EmptyState` to accept `stateKind` (`state_empty.png` default) and render the low-latency PNG above `title` + `message`.
3. **Screen-by-Screen**:
   - `CustomerDashboardScreen` / `LoanProductsGrid`: Empty products → `state_empty.png` (compact).
   - `ProductsScreen` (`loan_screens.dart`): No products → `state_empty.png`.
   - `LoansScreen` (`loan_screens.dart`): No loans → `state_empty.png` (CTA: *Apply for a Loan*).
   - `RepaymentsScreen` (`loan_screens.dart`): Nothing to repay → `state_empty.png`.
   - `ApplyScreen` (`apply_screen.dart`): Product unavailable / blocked → `state_empty.png` / `state_access_denied.png`.
   - `StatementScreen` (`statement_screen.dart`): Nothing yet → `state_empty_docs.png`.
   - `NotificationsScreen` (`inbox_screens.dart`): No notifications → `state_empty_inbox.png`.
   - `LoanDocumentsScreen` (`inbox_screens.dart`): No documents → `state_empty_docs.png`.
   - `OnboardingScreen` (`onboarding_screen.dart`): Load error → `state_offline.png` / `state_error.png`.

### 4.2 Agent App (`agent/`)
1. **Router 404** ([app_router.dart](file:///c:/Users/gurun/Documents/PROJECTS/active/speedmoney/agent/lib/core/router/app_router.dart)): Add `errorBuilder` → `AppStateView.notFound` (`state_404.png`, CTA: *Go to Home*).
2. **Shared `EmptyState` & `AsyncBody`** ([agent_ui.dart](file:///c:/Users/gurun/Documents/PROJECTS/active/speedmoney/agent/lib/core/ui/agent_ui.dart)):
   - Replace text-only `EmptyState` with illustrated `AppStateView` (preserving `EmptyState(String message)` compatibility).
   - Upgrade `AsyncBody` error branch to distinguish `offline` (`state_offline.png`) vs `serverError` (`state_error.png`) with a *Try again* button.
3. **Screen-by-Screen**:
   - `HomeScreen` (`home_screen.dart`): Follow-ups empty → `state_success.png` (compact: *"Nothing is due. Nice work."*).
   - `FollowUpsScreen` (`home_screen.dart`): Empty → `state_success.png`.
   - `LoansScreen` (`loan_screens.dart`): No assigned loans → `state_empty.png`.
   - `HistoryScreen` (`loan_screens.dart`): No visits logged → `state_empty_docs.png` (compact).
   - `CollectScreen` (`collect_screen.dart`): Nothing left to collect → `state_success.png`; QR load failure → `state_error.png` (compact).
   - `HandoversScreen` (`account_screens.dart`): No handovers yet → `state_empty.png`.

### 4.3 Admin App (`admin/`)
1. **Router 404 & Missing Entity** ([app_router.dart](file:///c:/Users/gurun/Documents/PROJECTS/active/speedmoney/admin/lib/core/router/app_router.dart)):
   - Add `GoRouter.errorBuilder` → `AppStateView.notFound` (`state_404.png`).
   - Update `_ProductEditPage` `"That product was not found."` to `AppStateView.notFound`.
2. **Upgrade `AppStateView`** ([app_state_view.dart](file:///c:/Users/gurun/Documents/PROJECTS/active/speedmoney/admin/lib/core/ui/app_state_view.dart)):
   - Extend `AppStateKind` with `noResults`, `emptyInbox`, `emptyDocuments`, `accessDenied`.
   - Render the corresponding PNG (`136px` height, `gaplessPlayback: true`, `cacheWidth`, `ExcludeFocus`, `RepaintBoundary`) with `Icon(icon)` as `errorBuilder` fallback.
3. **Active Admin Screens** *(note: `Customer service`, `Money corrections`, `Risk & finance`, `Two-factor Sign-in`, and `Staff Security` were removed from the drawer in `feature_nav.dart`)*:
   - `OverviewScreen`: Work queue/repayments load errors → `AppStateView.error` / `offline`.
   - `NotificationsScreen`: Empty → `state_empty_inbox.png`.
   - `LoansQueueScreen`: Empty queue → `state_empty.png`; filtered empty → `state_no_results.png`.
   - `CustomersScreen`: No customers match → `state_no_results.png`.
   - `ProfileRequestsScreen`: No requests → `state_empty.png`.
   - `ProductsScreen` & `ChargesScreen`: Empty → `state_empty.png`.
   - `AgentsScreen` & `HandoversScreen`: Empty → `state_empty.png`.
   - `AgentPerformanceScreen`: `"Choose an agent."` prompt → `state_empty.png` (compact).
   - `BannersScreen`: Empty → `state_empty.png`.
   - `AuditScreen`: No matching events → `state_no_results.png`.
   - `NotarySection` (`loan_detail_screen.dart`): No notary docs → `state_empty_docs.png` (compact).

---

## 5. Implementation Phases & Verification

1. **Phase 1 — Asset Placement**: Copy/generate the 9 transparent PNGs into `customer/assets/images/states/`, `agent/assets/images/states/`, and `admin/assets/images/states/`, and declare `- assets/images/states/` in all three `pubspec.yaml` files.
2. **Phase 2 — Precache & Core Widget**: Add `StateImagePreloader` (`precacheImage` in `SplashScreen`) and update/create `AppStateView` in all 3 apps with `gaplessPlayback: true`, `cacheWidth`, `RepaintBoundary`, and `ExcludeFocus`.
3. **Phase 3 — Screen & Router Wiring**: Wire `GoRouter.errorBuilder` (404), `AsyncBody` (`offline` vs `serverError`), and screen-level empty/filtered states per Section 4.
4. **Phase 4 — Verification**:
   - Run `flutter analyze` (`No issues found!`) and `flutter test` (`All tests passed!`) in `customer/`, `agent/`, and `admin/`.
   - Add widget tests verifying: (a) each `AppStateKind` resolves its PNG asset path, (b) `errorBuilder` falls back to `Icon` cleanly, (c) no `InkWell`/`Material` highlight wraps the image, and (d) zero overflow at `320px` width and `1.5x` `textScaler`.
