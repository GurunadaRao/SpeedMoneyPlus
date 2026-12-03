# Report — End to end: application → disbursement (customer app ↔ server ↔ admin app)

**Date:** 2026-12-03 · **Server suite:** 550 pass / 0 fail / 1 skipped (emulators) · **Admin:** 114 tests · **Customer:** 68 tests

| # | Step | Customer app screen | Server | Admin app screen / action |
| --- | --- | --- | --- | --- |
| 1 | Sign up | Register (mobile OTP → email OTP → password) | `/api/auth/*` | — |
| 2 | Onboarding | Details → Address → Biometric → Finalize | `/api/onboarding/*` | Customers → User Master Ledger / Dossier |
| 3 | Product | Home carousel (banners) + Loan Products | `/api/banners`, `/api/loans/products` | Loan Products (create/edit), Home Banners |
| 4 | Apply | Apply (amount, tenure, quote, nominee, referral, consent) | `POST /api/loans` | Queue: Under Review (card shows applicant) |
| 5 | KYC | Documents upload | `/api/loans/:id/kyc` | Loan review → **KYC Docs** stage, secure links |
| 6 | Corrections | Fix returned items | `/returns`, resubmit | **Send back for correction** / withdraw |
| 7 | Decision | Loan detail timeline | approve / reject | **Credit Review** stage → Approve / Reject |
| 8 | Bank | Bank account | `/api/loans/:id/bank` | **Bank Details** stage → Verify bank details |
| 9 | Agreement | KFS review + OTP e-sign | `/agreement`, e-sign OTP | **e-Sign & Payout** stage shows signed |
| 10 | Payout | Loan becomes Active | disbursement start/confirm (UTR, 4-eyes optional) | Start payout → Confirm payout (UTR) |
| 11 | Repay | Repayments (schedule, Pay) | payments, webhook, agent cash | Record payment / reverse; Agents → Workspace, Cash Handovers; dashboard stream |

Covered by `server/test/integration/loanJourney.test.js` (whole path over HTTP with real Firebase Auth emulator tokens
for customer, admin and agent) plus the per-stage suites (loanApplication, loanKyc, loanReview, loanAgreement,
loanDisbursement, loanPayments, agents). Screens covered by widget tests in both apps.

## Fixed during this run
`loanApplication.test.js` "21 tomorrow" case computed dates in UTC while the age rule uses India time — failed between
18:30 and 24:00 UTC. Test now uses India time (server unchanged; it was right).

## Not yet done (honest list)
- P8: archive finance-reports screen restyle and a dedicated receipt-detail screen (accounting screen works, themed).
- P9: complaints, data requests, risk, settings, audit, security screens use the new theme but not bespoke archive cards.
- Product form split into archive section cards; KYC / agreement inline image viewers.
- Device run of the full journey by hand (stack is running: emulators + server with real MSG91 OTP).
