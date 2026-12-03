# Stage 5 — Initial Zoom Out Review

**Target:** `docs/loan-server-action-plan.md` (lines 1–239)
**Goldfish context:** `docs/loan-lifecycle-design-report.md`, `server/src/finance/pricing.js`, `AGENTS.md`, `docs/loan-server-reference.md` (linked from target)
**Reviewers:** `egm-zoom-out` (zoom-out-standard), `egm-inventive-catalyst` (Mode: REVIEW)
**Date:** 2026-12-02

---

## Part A — Zoom Out (`egm-zoom-out`)

**Context sufficiency:** Pass. The objective is clear: a server-only loan lifecycle priced from the business tables and proven at the API level before the Flutter work starts. The direction is sound: the server is the authority, only the backend writes, money is held in integer paise, and the existing audit, notify, jobs, MSG91 and idempotency code is reused.

**Verdict:** The architecture is sound, but the document is stale. It needs to be reconciled with what was built and trimmed of features nobody needs yet (YAGNI). No blockers.

### 1. 🟡 Major — The plan no longer matches the built system
**Scope:** The whole document, especially the §8 phase headers (lines 168–219) and `loan-server-reference.md` line 3.

Every phase is marked DONE, and the reference doc is now the contract. Yet the plan still reads as forward-looking ("API surface (planned)", "Default used", "pick in Phase 5"), and it now contradicts what was built:
- **State model (§3, lines 59–71):** The plan's checklist has 3 flags; the reference has 5 (`documentsSubmitted` and `bankSubmitted` were added). The reference also adds "cancel (before signing)" from APPROVED, and "reversal of the closing payment reopens" CLOSED → ACTIVE (`payments.service.js:138`). The plan still says CLOSED is terminal (line 70). That is false, and it matters for the lock and for retention.
- **Endpoints (§5, line 101):** The plan lists `POST /documents` and `GET /current`. The reference has `/kyc`, `GET /api/loans`, `/timeline`, `/referrals/resend`, `/payments`, `assign-agent`, `handovers/:id/confirm`, `lending-reset` and `/pii`.
- **Roles (line 116):** The `support` role is missing.
- **Idempotency:** The plan says (line 109) "all POSTs require an Idempotency-Key". The reference requires it only on apply, product create and agent cash.

**Recommendation:** Add a banner at the top saying the plan is historical and that the reference doc supersedes it. Then either replace §§3–6 with links to the reference or bring them into line with it. Don't keep two versions side by side.

### 2. 🟡 Major — The plan lists speculative interfaces as built work
**Scope:** Phase 2 (line 174), Phase 7 (line 200), §9 rows 3 and 4a (lines 231, 233).

The plan lists a key-provider interface ("KMS later"), a `BankVerifier` interface, a PDF-rendering interface and a late-fee field reserved for later. A code search found none of them; `security/pii.js` just takes a `{ keys, activeVersion }` map. The implementation was right to skip them, but the plan still lists them under phases marked DONE. Remove them from those phases or record them as "deferred, add when X". Keep the FileStore and PaymentGateway interfaces, because the test fakes rely on them and the vendor choice is still open. Keep the `percent` charge type too (one line, `pricing.js:22`).

### 3. 🟡 Major — Charge rules describe features that don't exist
**Scope:** §2 "Flexibility built in", lines 47 and 50.
- The plan says admins can override a charge per product. What was built only lets a product choose which charge codes apply; the reference shows no override. Say exactly that, or drop the line.
- "Above a configured floor" adds a second config value. `pricing.js` already rejects any loan whose net payout is ≤ 0, which covers the need. Drop the floor until the business asks for one.

### 4. 🟢 Nit — Conversation history left in the design
**Scope:** §2, lines 36–38 ("I recomputed…", "Correction to my earlier review…").

State the rule once: the rate is set per tier and is the total for the whole tenure, not scaled by months. Note that this supersedes design report §10.1. That report's formula (annual rate × months/12, with the last instalment absorbing the remainder) contradicts both this plan and `pricing.js`. Mark §10.1 of the design report as superseded too, or the next reader may build the wrong formula.

### 5. 🟢 Nit — The rounding algorithm is written down twice
**Scope:** §2 "Rounding" (line 40), and the Phase 1 build notes (line 169).

The code now exists, so point to `server/src/finance/pricing.js` and its test fixtures instead of restating the formula. Two copies of a money rule will drift apart.

### 6. 🟢 Nit — "Generic versioned-transition repository helper" overstates what was built
**Scope:** The Phase 2 build notes (line 174).

What was built is small: `lib/versioned.js` (`bump`) and `lib/fsm.js` (`defineFsm`). Describe it that way, so nobody later "completes" it into a generic repository layer. `onboarding/onboarding.stateMachine.js` still has its own state machine; moving it onto `lib/fsm.js` is an optional cleanup for later.

### 7. 🟢 Nit — "One-line switch to last-4 only" overstates it
**Scope:** §6 line 127, §9 row 4.

The reference calls it "a small change". Name the actual switch point (a config value or a code path).

**No change needed:** the reuse list, the deny-by-default rules, and keeping all money logic in a pure `finance/` module with no I/O.

---

## Part B — Inventive Catalyst (`egm-inventive-catalyst`, REVIEW)

Most of the architecture involves no unexamined trade-off: integer-paise pricing, the transition table plus checklist, frozen snapshots, interfaces in front of vendors, and server-only collections. The reviewer found two **false compromises**, cases where the plan accepts a cost that isn't actually necessary.

### F1. 🟡 Major — Storing full Aadhaar/PAN numbers
**Scope:** §6 Data protection, §9 Q4, `loan_pii`.

**The compromise:** The plan offers two choices: store the full numbers encrypted, or keep only the last 4 digits. It accepts the legal and breach risk of the first so staff can check identities, even though it says itself that the Aadhaar Act and DPDP rules restrict storing full numbers. On top of that, the master key sits in an environment variable ("KMS later"), so the most sensitive data lives in a home-built vault.

**Why the trade-off isn't needed:** Underwriting needs three things: (a) proof the number was verified, (b) duplicate and fraud detection, and (c) a human comparing the customer against the uploaded document. None of these needs the plaintext number kept for the life of the loan.

**Resolution options:**
- **Verify, then discard:** Verify the number once at intake, preferably through a licensed e-KYC provider. Store only the verification record (provider reference, timestamp, result), the last 4 digits, and a keyed hash (HMAC) of the number for duplicate detection. Staff compare against the stored document image through audited signed URLs.
- **If full numbers are truly required:** Move them to a dedicated tokenizing vault (Aadhaar Data Vault style, or a managed vendor). `loan_pii` then holds only reference tokens.

**New costs this creates:** Dependency and per-call cost on the KYC vendor, plus handling for when it's down at intake. Staff can no longer re-display a full number. The HMAC key must be versioned from day one. Whether storing full numbers is legal at all is a **compliance question, not an architectural one**.

### F2. 🟡 Major — Rejecting overpayments after the money has moved
**Scope:** §6 Money invariants ("paid never exceeds due"), Phase 9, the `payment_needs_review` runbook.

**The compromise:** The plan keeps "paid never exceeds due" true by rejecting overpayments. But by the time a gateway capture or an agent's cash reaches the server, the money has already moved. Two ways this happens: an order is opened, then agent cash settles the same dues, then `payment.captured` arrives; or two orders are opened in parallel. Either way, the excess is rejected, an admin-inbox item is raised, and someone refunds it by hand.

**Resolution options:**
- **Never reject captured funds:** Apply payments oldest-first up to what is due, and post the excess to a separate `unapplied` (suspense) entry in the ledger. The invariant still holds for instalments, and every paisa is accounted for. Settle the suspense balance automatically: on an ACTIVE loan, apply it to the next instalment if policy allows; on a CLOSED loan, refund it through a new `PaymentGateway.refund()`, falling back to the admin inbox only if the refund fails.
- **Close the stale orders:** When any payment is recorded on a loan, mark its other open orders as stale, so a late capture goes straight to suspense instead of being treated as an error.

**New costs this creates:** A suspense account that needs reconciliation, a refund state machine with idempotent webhooks, more complex reversals, and a business or regulatory decision on whether excess can be held against future dues.

**Not flagged:** Splitting disbursement across three people (starter, confirmer, bank verifier) costs throughput, but it is a deliberate control trade-off.
