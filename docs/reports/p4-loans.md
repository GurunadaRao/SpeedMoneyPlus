# Module report — P4: loan queues and loan review

**Status:** done · **Date:** 2026-12-03

## Delivered (archive design)
- **Queues** (`admin/lib/features/loans/presentation/screens/loans_queue_screen.dart`, archive AdminOverviewScreen):
  white search toolbar ("Search name, mobile, loan ID or agent"), status chips on All Applications, application cards
  (initial avatar, applicant name, masked phone, amount, product · tenure, status + flags: needs review / sent back /
  overdue / owed, applied date, assigned agent), empty + "no match" + error states, load more, pull to refresh.
- **Loan review** (`loan_detail_screen.dart` + `widgets/loan_stages_bar.dart`, archive request detail +
  HorizontalLoanStagesBar): 5 stage pills — Bio-Data, KYC Docs, Credit Review, Bank Details, e-Sign & Payout — with
  state badges (pending / submitted / sent back / reviewing / approved / rejected / to verify / verified / signed /
  disbursed / closed). Opens on the first unfinished stage; each pill shows that stage's sections. "Next actions" card
  (role- and state-aware, unchanged rules) stays on top. Section cards restyled to the archive card look.

## Server change
`GET /api/admin/loans` items now carry `applicant: { name, phoneMasked }` and `agentName` (one batched read per page;
full phone numbers never leave the server).

## Tests
- `server/test/integration/loanKyc.test.js`: list carries applicant + masked phone (`XXXXXX1234`) + agent, never a full
  number, name comes from the onboarding profile, paging/filters/validation unchanged — 9/9 ✔
- `admin/test/features/loans/loan_screens_test.dart`: queue cards (applicant, masked phone, agent), search by name /
  agent / no match / clear, unfinished profile shows "Applicant", status filter asks the server, load more, empty/error;
  detail across stages (masked identity under KYC, nominee under Bio-Data, reverse under e-Sign & Payout), role actions,
  identity dialog — ✔
- `admin/test/features/loans/loan_stages_test.dart`: stage rules for KYC, review (incl. rejected/cancelled), bank,
  payout, closed, and the opening stage — 4 ✔

Result: admin `flutter test` **103 passed**, analyze clean.

## Not ported
The archive's per-stage *sub-screens* with inline image viewers (KYC verification panel, agreement verification panel)
are represented by the documents list with 2-minute secure links and the agreement/payout cards; inline viewing is a
follow-up.
