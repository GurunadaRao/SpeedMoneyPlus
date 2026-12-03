# SpeedMoney — Global Engineering Rules (`AGENTS.md`)

This document defines the mandatory architecture, SOLID implementation standards, security rules, and workflow logging conventions across all SpeedMoney modules (`customer`, `agent`, `admin`, and `server`).

---

## 1. Repository Structure

| Path | Purpose |
| --- | --- |
| `customer/` | Flutter app for SpeedMoney customers (`in.speedmoney.customer`) |
| `agent/` | Flutter app for field agents (`in.speedmoney.agent`) |
| `admin/` | Flutter console for admins & underwriting (`in.speedmoney.admin`) |
| `server/` | Node.js backend gateway & Firebase Admin integration |
| `docs/` | Brand assets, logos, and architecture documentation |
| `temp/` | Reference UI & component staging (not imported directly into production) |
| `work/` | Structured work logs in Markdown table format |

---

## 2. SOLID Principles Implementation Rules

All new code and refactors across Flutter (`customer`, `agent`, `admin`) and `server/` must adhere to **SOLID**:

1. **Single Responsibility Principle (SRP)**
   * Keep UI screens/widgets focused solely on rendering and user interaction.
   * Keep Riverpod `Notifier` / `Provider` classes focused on state orchestration, not raw HTTP/Firestore serialization.
   * Keep data sources (`*DataSource`) focused on external I/O (FirebaseAuth, Firestore, REST APIs) and repositories (`*Repository`) focused on coordinating data sources.
   * Split large widgets and functions into small, single-purpose units with shallow nesting and early returns.

2. **Open/Closed Principle (OCP)**
   * Extend behavior via composition, strategy/policy interfaces, and Riverpod provider overrides rather than modifying stable core abstractions.
   * Handle variants uniformly (e.g., mapping tables, sealed classes/enums, parameterized themes/routes) instead of adding sprawling `if/else` or `switch` chains for each new type.

3. **Liskov Substitution Principle (LSP)**
   * Any repository or service implementation (live Firebase, REST, or test fake/mock) must honor the exact contract, return types, nullability, and error semantics of its abstract interface.
   * Never throw unexpected exception types or silently change post-conditions in subclasses or implementations.

4. **Interface Segregation Principle (ISP)**
   * Define small, feature-scoped interfaces (e.g., `AuthRepository`, `LoanRepository`, `BiometricService`) instead of monolithic "god" services.
   * Screens and providers should depend only on the narrow providers/interfaces they actually use.

5. **Dependency Inversion Principle (DIP)**
   * High-level domain/state logic (`Notifier`, use cases) must depend on **abstract interfaces** injected via Riverpod `Provider`s — never instantiate `FirebaseAuth.instance`, `FirebaseFirestore.instance`, or HTTP clients directly inside UI widgets or business logic.
   * Inject dependencies through `firebaseAuthProvider`, `firestoreProvider`, and repository providers so implementations can be swapped or tested cleanly via `ProviderScope(overrides: [...])`.

---

## 3. Flutter & Finance App Standards

* **State Management**: Use `flutter_riverpod` (`NotifierProvider`, `StreamProvider`, `Provider`). Do not introduce a second state management library.
* **Routing**: Use `go_router` with centralized route constants (`AppRoutes`) and reactive auth/session-lock redirect guards.
* **Material Imports**: Use `package:material_ui/material_ui.dart` (required for Flutter `>=3.47.0` without deprecation warnings).
* **Configuration & Secrets**:
  * Load environment variables via `AppConfig` (`flutter_dotenv`) with safe fallbacks.
  * Never hardcode API keys, service account JSON, or `.env` secrets in source files or logs.
* **Finance Formatting & Security**:
  * Format all monetary values using `currencyFormatterProvider` (`₹` / `en_IN`).
  * Enforce session lock (`AppSessionNotifier.lockSession()` / `/lock`) and least-privilege Firestore rules.

---

## 4. Verification & Work Logging Rules

* **Mandatory Checks**: Every Flutter change must pass `flutter analyze` (`No issues found!`) and `flutter test` (`All tests passed!`) before completion.
* **Work Logging**: Log all completed tasks in `work/WORK_LOG.md` using the standard Markdown table format (Date, Scope/App, Task, Key Files/Outputs, Verification).
