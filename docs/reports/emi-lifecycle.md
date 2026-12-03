# Report — post-loan EMI lifecycle (2026-12-03)

Scope: admin-set EMI dates, the customer's "start this month / next month" choice, agent collection (full/partial,
cash/online/both), receipts, closure, branding "SpeedMoney Plus". Customer, admin, agent apps and server.

## What already existed (verified, unchanged)

| Piece | Where |
| --- | --- |
| One ledger function for every payment (online, agent cash, office) — atomic Firestore transaction, oldest instalment first, overpayment refused, duplicate reference refused, receipt queued in the same transaction | `server/src/loans/payments.service.js` `applyInTx` |
| Razorpay orders, signed webhook (exactly-once via `webhook_events`), checkout verification, nightly reconciliation, refunds | `payments.service.js`, `gateway.js`, `payments.webhook.js`, `refunds.service.js` |
| Agent collection: cash + online (Razorpay UPI QR / checkout) in one visit, idempotent per Idempotency-Key, cash-in-hand ledger, handover to office | `server/src/loans/agent.service.js` |
| Partial payment carry-forward: the unpaid rest of the instalment moves onto the next one | `finance/allocation.carryForward`, `payments.applyCarry` |
| Receipts (one per payment), payout certificate, closure certificate — generated, signed, stored, customer-downloadable | `documents/*`, customer Documents screen |
| Closure on the last paisa → loan CLOSED, agent assignment ended, customer's single-loan lock released (can apply again) | `payments.closeEffects` |

## What was added

| Area | Change |
| --- | --- |
| EMI dates (admin) | Lending policy `emiDates`: one day for monthly loans (default 5th), two days for every-15-days loans (default 5th & 20th). Days 1–28; the two days 10–18 apart. Admin console → Config → **EMI dates** (edit with reason; `config.manage`). |
| EMI start (customer) | Before signing, the agreement screen asks **"When should your EMIs start?"** — *This month* / *Next month*. The choice plus a copy of the office's EMI day(s) is stored on the loan (`emiPlan`), included in the Key Facts (so it is signed, `KFS` hash changes) and frozen at signing. Signing without it → `409 EMI_START_REQUIRED`. A later admin change never alters a signed loan. |
| Schedule | At payout the schedule is built on the signed EMI day(s): *this month* = the EMI day still **ahead** of the payout date in the payout month (EMI 15th, payout 12th → first EMI 15th; payout on/after the 15th → next month's 15th); *next month* = the EMI day of the following month. Every-15-days: alternates the two days. Restructures keep the same EMI day(s). Loans signed before this change keep the old rule (one period after payout). |
| Agent app — collect | Shows the EMI being collected (number, due date, amount left, total owed). **Full instalment** or **Partial** (amount below what is left; live "₹X moves to the next EMI (due …)"; disabled on the last EMI). Method **Cash / Online (Razorpay UPI QR) / Both** (cash part typed, online = remainder). Partial carries the rest forward for every method (fixes: cash-only partials could not carry before). Confirmation dialog; result shows cash receipt and online status (Waiting → Paid). Rules live in `collect_plan.dart`, unit-tested. |
| Agent app — customer info | Name, tap-to-call phone, **address** (new), nominee and referrer. Server returns the address; the view is audited (`borrowerAddress`). |
| Agent app — local testing | `--dart-define=USE_FIREBASE_EMULATOR=true` support (as admin/customer). |
| Branding | "SpeedMoney Plus" on every generated document (agreement, receipt, payout & closure certificates, page header/footer), the document verification page, the Razorpay UPI QR name, and SMS / WhatsApp / email texts. |

## Tests

| Suite | Result |
| --- | --- |
| Server `npm run test:emu:iso` | **563 pass / 0 fail / 1 skipped** (564). New: `emiDays.test.js` (this/next month, payout on the EMI day, year end, every-15-days, invalid plans, signed rule text); `loanAgreement` EMI-start flow (policy validation + permission, choice required before signing, choice changes the hash, frozen after signing, admin change doesn't touch a chosen plan, payout schedule on the signed day); disbursement + journey + agent address updated. |
| Customer `flutter test` | **84 passed**, analyze clean (EMI picker: required before signing, records the choice; ordinal days) |
| Admin `flutter test` | **127 passed**, analyze clean (EMI dates validation + edit dialog) |
| Agent `flutter test` | **27 passed**, analyze clean (16 new: full/partial payloads, method split, last-EMI rule, carry preview, error texts, address) |

## Notes / open

- **Secret in the apps:** `customer/.env`, `admin/.env` and `agent/.env` are bundled into the apps (pubspec assets) and contain `CLOUDINARY_API_SECRET` (+ key, cloud name). No app uses them (the server does all Cloudinary work). Remove those lines from the three app `.env` files and **rotate the Cloudinary API secret** before any build leaves this machine. (Not changed automatically — editing the secret files was blocked.)
- SMS texts changed to "SpeedMoney Plus": in India SMS templates must match the DLT-registered text before production sending.
- In-app texts still say "SpeedMoney" in places (sign-out prompt, "About SpeedMoney", network errors); documents and receipts are done.
- The agent collect screen uses the UPI QR flavour of Razorpay; the server also supports Razorpay checkout on the agent's phone (`onlineMode: 'checkout'`) if wanted later.
