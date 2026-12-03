# SpeedMoney — Complete Module Inventory

Here are all the modules the platform needs, organized by domain. ✅ = designed (Phases 1–3). 🔲 = **not yet designed** — these are the gaps.

---

## A. Identity & Access (Phase 1 ✅)

| # | Module | Status |
|---|---|---|
| A1 | Auth (phone/email OTP, register) | ✅ |
| A2 | Account onboarding FSM | ✅ |
| A3 | Profile edit lock + admin grants | ✅ |
| A4 | Device binding & heartbeat | ✅ |
| A5 | RBAC (custom claims) | ✅ (in PRD) |
| A6 | **Admin authentication hardening** (2FA, session policy) | 🔲 |
| A7 | **Agent authentication** (separate flow?) | 🔲 |

---

## B. Loan Lifecycle (Phase 2 ✅)

| # | Module | Status |
|---|---|---|
| B1 | Loan products (admin CRUD) | ✅ |
| B2 | Loan application + nominee + referral | ✅ |
| B3 | 11-stage lifecycle FSM | ✅ |
| B4 | Bi-directional returns | ✅ |
| B5 | EMI engine (flat rate) | ✅ |
| B6 | E-sign (OTP-based) | ✅ (legal validity ⚠️) |
| B7 | Disbursement (2-step) | ✅ |
| B8 | **Cooling-off period** | 🔲 |
| B9 | **Loan restructuring / rescheduling** | 🔲 |
| B10 | **Top-up loans** (existing customer, additional loan) | 🔲 |
| B11 | **Loan transfer / assignment to another lender** | 🔲 |
| B12 | **Prepayment / foreclosure** (early closure) | 🔲 |
| B13 | **Partial prepayment** (reduce tenure/EMI) | 🔲 |
| B14 | **Waiver / write-off** (admin) | 🔲 |

---

## C. Payments & Collections (Phases 2–3 ✅)

| # | Module | Status |
|---|---|---|
| C1 | Razorpay online payments | ✅ |
| C2 | Agent collections (cash/proof/UPI) | ✅ |
| C3 | Ledger (oldest-first allocation) | ✅ |
| C4 | Receipts (secure, anti-forgery) | ✅ |
| C5 | Handovers & reversals | ✅ |
| C6 | **Auto-debit / NACH mandate** | 🔲 |
| C7 | **Standing instructions / SIP-style** | 🔲 |
| C8 | **Refunds** (overpayment, cancellation) | 🔲 |
| C9 | **Penalty / late fee engine** | 🔲 |
| C10 | **Bounce handling** (failed auto-debit) | 🔲 |
| C11 | **Payment reminders** (pre-due) | 🔲 (partially in notifications) |
| C12 | **Reconciliation with bank statements** | 🔲 (only Razorpay reconciliation designed) |

---

## D. Documents & Compliance (Phase 3 ✅ partial)

| # | Module | Status |
|---|---|---|
| D1 | Server-side PDF generation (Puppeteer) | ✅ |
| D2 | Receipt security (watermark, QR, HMAC) | ✅ |
| D3 | Document pipeline (inject→store→retrieve) | ✅ |
| D4 | **KFS generation** (RBI-prescribed format) | 🔲 |
| D5 | **Loan agreement legal template** (CA-validated) | 🔲 |
| D6 | **Cooling-off notice** | 🔲 |
| D7 | **Grievance Redressal Officer page/document** | 🔲 |
| D8 | **Regulatory reporting exports** (RBI inspections) | 🔲 |
| D9 | **Credit bureau reporting** (CIBIL/Experian/CRIF) | 🔲 |
| D10 | **Data localisation enforcement** | 🔲 |
| D11 | **Consent architecture** (DPDP — purpose-specific, withdrawable) | 🔲 |
| D12 | **Data Subject Access Request (DSAR)** handling | 🔲 |
| D13 | **Retention & purge scheduler** (statutory) | 🔲 |

---

## E. Customer App (Phases 1–2 ✅ partial)

| # | Module | Status |
|---|---|---|
| E1 | Onboarding screens | ✅ |
| E2 | Product catalog | ✅ |
| E3 | Loan application | ✅ |
| E4 | KYC upload | ✅ |
| E5 | EMI screen + payments | ✅ |
| E6 | Profile + edit requests | ✅ |
| E7 | Notifications inbox | ✅ |
| E8 | **Support / help center / chatbot** | 🔲 |
| E9 | **Grievance submission** | 🔲 |
| E10 | **Loan statements** (periodic PDF) | 🔲 |
| E11 | **Foreclosure / prepayment request** | 🔲 |
| E12 | **Referral rewards** (Phase 2 deferred) | 🔲 |
| E13 | **Credit score display** (bureau pull) | 🔲 |
| E14 | **Financial literacy / disclosures** | 🔲 |
| E15 | **App settings** (language, notifications prefs) | 🔲 |
| E16 | **Multi-language support** (Hindi, regional) | 🔲 |

---

## F. Admin Portal (Phase 3 ✅ partial)

| # | Module | Status |
|---|---|---|
| F1 | Loan underwriting queue | ✅ |
| F2 | KYC/bank verification | ✅ |
| F3 | Returns management | ✅ |
| F4 | Disbursement | ✅ |
| F5 | Agent management + assignment | ✅ |
| F6 | User management (erase/suspend/delete) | ✅ |
| F7 | Product management | ✅ |
| F8 | Entity-wise navigation | ✅ |
| F9 | KPI dashboards | ✅ |
| F10 | **Complaint/grievance management** | 🔲 |
| F11 | **Collection strategy config** (reminder cadence, penalty rules) | 🔲 |
| F12 | **Waiver/write-off approval workflow** | 🔲 |
| F13 | **Restructuring workflow** | 🔲 |
| F14 | **Audit log viewer** (searchable, exportable) | 🔲 |
| F15 | **Role-based admin permissions** (super-admin, underwriter, finance, collections) | 🔲 |
| F16 | **Regulatory report generation** | 🔲 |
| F17 | **System health / job monitoring** | 🔲 |
| F18 | **Config management** (app_config, lending limits, feature flags) | 🔲 |
| F19 | **Bulk operations** (bulk assign, bulk notify) | 🔲 |
| F20 | **Reports builder** (custom queries, export) | 🔲 |

---

## G. Agent App (Phases 2–3 ✅ partial)

| # | Module | Status |
|---|---|---|
| G1 | Portfolio (overdue-first) | ✅ |
| G2 | Collections (cash/proof/UPI) | ✅ |
| G3 | Handovers | ✅ |
| G4 | **Visit logging** (field visit notes, GPS, photo) | 🔲 |
| G5 | **Follow-up scheduling** (promise-to-pay) | 🔲 |
| G6 | **Customer contact history** | 🔲 |
| G7 | **Route optimization** | 🔲 |
| G8 | **Daily targets / performance** | 🔲 |
| G9 | **Offline mode** (sync when online) | 🔲 |
| G10 | **Conduct guidelines** (Fair Practices Code) | 🔲 |

---

## H. Notifications & Communication (Phase 3 ✅ partial)

| # | Module | Status |
|---|---|---|
| H1 | FCM matrix + triggers | ✅ |
| H2 | In-app inbox | ✅ |
| H3 | **Template management** (admin-editable message templates) | 🔲 |
| H4 | **Communication preferences** (per channel, per category) | 🔲 |
| H5 | **Email notifications** (SMTP/SendGrid) | 🔲 |
| H6 | **WhatsApp Business API** | 🔲 |
| H7 | **IVR / voice call** (for overdue) | 🔲 |
| H8 | **Notification delivery tracking** (sent/delivered/read) | 🔲 |
| H9 | **DND compliance** (TRAI regulations) | 🔲 |

---

## I. Risk & Fraud (not designed)

| # | Module | Status |
|---|---|---|
| I1 | **Credit bureau integration** (CIBIL/Experian/CRIF pull) | 🔲 |
| I2 | **Fraud detection** (velocity checks, device fingerprint anomalies) | 🔲 |
| I3 | **AML/KYC screening** (sanctions, PEP lists) | 🔲 |
| I4 | **Duplicate application detection** (cross-account) | 🔲 |
| I5 | **Risk scoring model** (underwriting rules engine) | 🔲 |
| I6 | **Watchlist / blacklist management** | 🔲 |
| I7 | **Chargeback / dispute handling** | 🔲 |

---

## J. Accounting & Finance (not designed)

| # | Module | Status |
|---|---|---|
| J1 | **General ledger** (double-entry accounting) | 🔲 |
| J2 | **Chart of accounts** | 🔲 |
| J3 | **Interest accrual** (daily/monthly) | 🔲 |
| J4 | **NPA classification** (standard/substandard/doubtful/loss) | 🔲 |
| J5 | **Provisioning calculation** | 🔲 |
| J6 | **P&L / balance sheet reports** | 🔲 |
| J7 | **TDS/GST handling** | 🔲 |
| J8 | **Investor/lender reporting** (if funded) | 🔲 |

---

## K. Operations & Infrastructure (not designed)

| # | Module | Status |
|---|---|---|
| K1 | **Admin activity audit** (who did what, when) | ✅ (audit_events) |
| K2 | **System monitoring** (uptime, error rates, alerts) | 🔲 |
| K3 | **Job scheduling dashboard** (scan status, retry queue) | 🔲 |
| K4 | **Feature flags** (gradual rollout) | 🔲 |
| K5 | **API versioning strategy** | 🔲 |
| K6 | **Backup & disaster recovery** | 🔲 |
| K7 | **Environment management** (dev/staging/prod) | 🔲 |
| K8 | **CI/CD pipeline** | 🔲 |
| K9 | **Load testing** | 🔲 |
| K10 | **Data migration tools** | 🔲 |
| K11 | **Secret rotation automation** | 🔲 |
| K12 | **Cost monitoring & alerts** | 🔲 |
| K13 | **SLA monitoring** (uptime, latency) | 🔲 |

---

## L. Analytics & Reporting (Phase 3 ✅ partial)

| # | Module | Status |
|---|---|---|
| L1 | KPI dashboards (8 KPIs) | ✅ |
| L2 | **Cohort analysis** (vintage performance) | 🔲 |
| L3 | **Funnel analysis** (apply → disburse drop-off) | 🔲 |
| L4 | **Agent performance analytics** | 🔲 |
| L5 | **Collection efficiency analytics** | 🔲 |
| L6 | **Product performance analytics** | 🔲 |
| L7 | **Custom report builder** | 🔲 |
| L8 | **Data warehouse / BI export** | 🔲 |

---

## M. Legal & Compliance (not designed)

| # | Module | Status |
|---|---|---|
| M1 | **RBI digital lending compliance checklist** | 🔲 |
| M2 | **DPDP consent + DSAR** | 🔲 |
| M3 | **IT Act e-sign validity** (CA integration) | 🔲 |
| M4 | **Fair Practices Code** (recovery conduct) | 🔲 |
| M5 | **Grievance Redressal Officer** | 🔲 |
| M6 | **Cooling-off period** | 🔲 |
| M7 | **Data localisation** | 🔲 |
| M8 | **Credit bureau reporting** | 🔲 |
| M9 | **KFS in RBI format** | 🔲 |
| M10 | **LSP agreement management** | 🔲 |
| M11 | **Terms of service / privacy policy versioning** | 🔲 |
| M12 | **Regulatory change management** | 🔲 |

---

## Summary count

| Domain | Designed | Not designed |
|---|---|---|
| Identity | 5 | 2 |
| Loan lifecycle | 7 | 7 |
| Payments | 5 | 7 |
| Documents/compliance | 3 | 10 |
| Customer app | 7 | 9 |
| Admin | 9 | 11 |
| Agent | 3 | 7 |
| Notifications | 2 | 7 |
| Risk/fraud | 0 | 7 |
| Accounting | 0 | 8 |
| Ops/infra | 1 | 12 |
| Analytics | 1 | 7 |
| Legal/compliance | 0 | 12 |
| **Total** | **~43** | **~106** |

---

## Priority Order (Next to Design)

**P0 — blocks launch:**
1. **M1–M8 Legal/compliance** (RBI + DPDP + e-sign validity + cooling-off + GRO)
2. **I1 Credit bureau integration** (you cannot underwrite without it)
3. **J1–J5 Accounting** (NPA, provisioning, interest accrual — required for RBI reporting)
4. **C6 NACH auto-debit** (most EMI collection is auto-debit in India)
5. **C9 Penalty/late fee engine**

**P1 — needed for operations:**
6. **F10–F19 Admin operations** (complaints, waivers, restructuring, RBAC, config)
7. **H3–H9 Communication** (templates, email, WhatsApp, DND)
8. **I2–I5 Risk/fraud** (velocity, AML, risk scoring)
9. **D4–D5 KFS + agreement templates** (legal)

**P2 — scale and polish:**
10. **L2–L8 Analytics** (cohorts, funnels, BI)
11. **G4–G10 Agent app** (visit logging, offline, routes)
12. **K2–K13 Ops/infra** (monitoring, CI/CD, DR)

---

**Assessment:** Phases 1–3 cover roughly **30% of a production lending platform**. The functional loan flow is solid, but **compliance, risk, accounting, and collections automation** — the modules that determine whether the platform can legally operate and stay solvent — are almost entirely undesigned.
