# SpeedMoney — Our Own UPI Payment Flow (replacing Razorpay Checkout)

> **Status (2026-12-04):** plan + user stories, nothing built yet. Goal: customers and agents pay through **SpeedMoney's own payment screen** (UPI QR + UPI app buttons + live status), the way the archived app (`archive/SpeedMoney_OLD_BACKUP`) did, instead of the Razorpay Standard Checkout sheet (`razorpay_flutter`). Razorpay stays as the **back-end gateway** only: it creates the QR, holds the money and tells us (webhook / API) that the money arrived. The customer never sees a Razorpay screen.

**Format:** Given / When / Then per story, as in [loan-user-stories.md](loan-user-stories.md). Money in paise, endpoints as in [loan-server-reference.md](loan-server-reference.md).

---

## 1. What changes, in one table

| | Today | After this plan |
|---|---|---|
| Customer pays | `razorpay_flutter` opens the Razorpay checkout sheet | Our **Pay EMI sheet**: amount, single-use UPI QR, "Pay with UPI app" buttons (GPay, PhonePe, Paytm, any UPI app), countdown, live status, receipt |
| Agent collects online | Razorpay checkout on the agent's phone (`onlineMode: 'checkout'`) | Our **QR screen** on the agent's phone; customer scans with their own UPI app (`onlineMode: 'upi_qr'`, already supported by the server) |
| How the app learns it was paid | Checkout callback → `POST …/payments/verify` (signature) | App **polls** a status endpoint; the server asks Razorpay (`syncOrder`) and the webhook (`qr_code.credited`) settles it |
| Same tap twice | New order each time | Same open QR/order handed back |
| Cancel | Not possible | Customer/agent can cancel; QR closed at Razorpay |
| Card / netbanking | Yes (inside Razorpay checkout) | **UPI only** (as in the archive) — see decision D2 |
| `razorpay_flutter` package | In customer + agent | Removed from both apps |

## 2. What we keep from the archive, and what we do NOT copy

**Keep (the experience):** QR on screen, UPI app buttons, poll every few seconds, "Check payment" button, cancel, resume an open payment after the app restarts, failed-payment reason shown, receipt on success.

**Do not copy (found while comparing):**
- The archive app had a **personal UPI ID hardcoded in the app** (`…rzp@rxairtel`, `customer_emi_screen.dart`) and built `upi://pay?pa=…&tr=<orderId>` itself. Money sent that way is not tied to any Razorpay order or QR, so the server cannot match it to a loan. **No UPI ID, payee name or UPI link is ever built in an app.** Every link comes from the server.
- The archive server copied Razorpay's internal QR reference format (`tr=<qr id>qrv2`) by hand. Undocumented; it can break without notice. See decision D1 for the supported options.
- The archive fell back to a default payee `speedmoney@razorpay` when none was configured. No fallback payee: if the server cannot produce a link, the app shows the QR only.
- Webhook dedupe on `payload.event_id` (never sent). Current server's `x-razorpay-event-id` dedupe, replay window and exactly-once `settle()` stay as they are.

## 3. Decisions needed before build

| # | Question | Options | Recommendation |
|---|---|---|---|
| **D1** | Where do the "Pay with UPI app" links come from? | **(a)** Razorpay S2S UPI Intent API: server creates the payment on the order with `flow: intent`, Razorpay returns the `upi://` link. Needs Razorpay to enable S2S/custom UPI on the account. **(b)** Server reads the UPI string out of the single-use QR it just created (same payload the customer would scan), and builds app links from it. No account change; needs a QR-decode spike. **(c)** Hand-built link with a fixed VPA (archive). | **(a)** if Razorpay enables it; **(b)** until then. Never (c). Ship the QR first (works today), add buttons when D1 is settled. |
| **D2** | Card / netbanking customers | Drop them / keep a Razorpay **payment link** (hosted page) as a "Pay another way" fallback | Drop for v1 (UPI covers EMI payers; the archive was UPI-only). Add the link later if support tickets ask. |
| **D3** | Keep `POST …/payments/verify`? | Keep / remove | **Remove** with the checkout (no checkout signature exists any more). |
| **D4** | QR lifetime | 15 min / 2 h (agents today) | Customer **15 min** (one sitting), agent **2 h** (unchanged). |
| **D5** | iOS | Same buttons / QR only | Android first; on iOS show QR + "Pay with UPI app" (generic `upi://`) and add per-app buttons only if `LSApplicationQueriesSchemes` testing passes. |

## 4. Build plan

### Phase 1 — Server (`server/src/loans/`)
1. **Customer order = QR.** `POST /api/loans/:id/payments/order` opens a QR order (`openOrder(…, { qr: true })`) with the D4 lifetime. Response: `{ orderId, kind: 'qr', amountPaise, qrImageUrl, upiLinks|null, closesAt, status }`.
2. **Reuse an open order.** Same loan + same amount + status `created` + not expired → return that order, do not create another (customer and agent).
3. **Status endpoint for customers.** `GET /api/loans/:id/payments/orders/:orderId` → runs `syncOrder` (asks Razorpay, settles exactly once) and returns `created | paid | expired | cancelled | needs_review`, plus `paymentId`, `receiptNo` and the new `summary` when paid. Rate-limited (one call / 2 s per user).
4. **Cancel.** `POST …/payments/orders/:orderId/cancel` (customer) and agent equivalent → `gateway.closeQr()` then status `cancelled`. Refused if already paid. A payment that lands on a closed QR still settles through the webhook (money is never dropped).
5. **Expiry.** A QR order past `closesAt` with no captured payment (Razorpay reachable and holding nothing) becomes `expired` on the next status read; the daily job sweeps the rest.
6. **UPI links (D1).** `gateway.upiLinks(order)` → `{ any, gpay, phonepe, paytm }` or `null`. FakeGateway returns fixed test links.
7. **Failed payments.** Handle `payment.failed` webhook: store `lastFailure { reason, at }` on the order (no money moves); the status endpoint shows it.
8. **Remove** `verifyPayment`, `checkoutSignatureValid`, the `/payments/verify` route and `orderSchema`'s checkout fields.
9. **Gateway additions:** `closeQr(qrId)`; FakeGateway gets `closeQr` and test links.

### Phase 2 — Customer app (`customer/lib/features/loans/`)
1. New **Pay EMI sheet** (own UI, app theme): amount (₹, `currencyFormatterProvider`), QR image, UPI app buttons (`url_launcher`, `LaunchMode.externalApplication`), countdown to `closesAt`, status line, "Check payment", "Cancel".
2. **Polling:** every 3 s while the sheet is open and the app is in the foreground; immediately on app resume (customer is back from GPay/PhonePe); stops on `paid / expired / cancelled / needs_review` or when the sheet closes.
3. **Resume:** opening "Pay" while an order is open shows that same QR (server rule 2).
4. **Outcomes:** paid → receipt (receipt no., amount, new outstanding) and loan refresh; failed → reason + "Try again"; expired → "QR expired, get a new one"; needs_review → "We received your payment; do not pay again; our team will confirm."
5. Android `AndroidManifest.xml` `<queries>` for the `upi` scheme (and the app schemes from D1); iOS `LSApplicationQueriesSchemes` (D5).
6. Remove `RazorpayCheckout`, `PaymentCheckout` Razorpay wiring and `razorpay_flutter` from `pubspec.yaml`.

### Phase 3 — Agent app (`agent/lib/features/field/`)
1. `CollectRequest.toJson` sends `onlineMode: 'upi_qr'`.
2. Collection screen shows the QR full-size with amount and countdown; polls the collection every 2–3 s (server already calls `syncOrder` on read); "Check payment"; "Cancel QR".
3. Reopening a collection that is `awaiting_online` shows the same QR (resume after restart).
4. Remove `RazorpayOnlineCheckout` and `razorpay_flutter`.

### Phase 4 — Admin (small)
Payment rows show channel `online` with method `UPI QR`; parked/failed payments already reach Payment Reviews. No new screens.

### Phase 5 — Tests and rollout
- Server integration tests (FakeGateway): create → reuse → poll created → capture → poll paid (exactly one payment); webhook-first then poll; cancel then late payment still settles; expiry; `payment.failed` recorded; wrong amount parked; another user's order → 404.
- Flutter: sheet states (created / paid / expired / failed / needs_review), polling stops on dispose, resume-on-foreground triggers a status call, no `razorpay_flutter` import left.
- Live check with Razorpay **test** keys (`server/scripts/razorpay-live-check.js` extended for QR + close).
- Release order: server first, with the order endpoint taking `mode: 'upi_qr' | 'checkout'` (default `checkout`) so apps already installed keep working; then customer and agent apps (they send `upi_qr`); once installs have moved over, remove `checkout` and `verify` (Phase 1 step 8).

---

## 5. User stories

### Story map

| # | Actor | Story | Entry → Exit |
|---|---|---|---|
| U1 | Customer | Open the Pay EMI sheet | loan `ACTIVE` → QR order `created` |
| U2 | Customer | Pay by scanning the QR | `created` → `paid` |
| U3 | Customer | Pay with a UPI app on the same phone | `created` → `paid` |
| U4 | Customer | Come back from the UPI app and see the result | any → current status |
| U5 | Customer | Payment fails or is abandoned | `created` → `created` (with reason) |
| U6 | Customer | Cancel / QR expires | `created` → `cancelled` / `expired` |
| U7 | Customer | Tap Pay again / reopen the app | `created` → same order |
| G1 | Agent | Collect online by QR | collection `awaiting_online` → `completed` |
| G2 | Agent | Cancel or resume a QR | `awaiting_online` → `cancelled` / same QR |
| S1 | System | Money arrives without the app watching | `created` → `paid` |
| S2 | System | Money that cannot be applied | → `needs_review` |

---

### U1 — Customer opens the Pay EMI sheet
**As a customer**, I want to see exactly what I am paying and a QR to pay it, inside the SpeedMoney app, so that I trust the payment and do not leave the app to start it.

- **Given** my loan is `ACTIVE` and an instalment is due, **when** I tap **Pay EMI**, **then** the app calls `POST /api/loans/:id/payments/order` and shows our sheet with: amount due (₹, from the server), a QR, "Pay with UPI app" buttons, a countdown to `closesAt`, and "Check payment" / "Cancel".
- **Given** I may pay a different amount (part or more, up to outstanding), **when** I enter it, **then** the server decides whether it is allowed; above outstanding → "You owe only ₹X".
- **Given** the server cannot reach Razorpay, **then** I see "Payments are unavailable right now, try again in a few minutes" and no QR.
- No Razorpay screen, logo-sheet or SDK is used anywhere in this flow.

### U2 — Customer pays by scanning the QR
**As a customer**, I want to scan the QR with any UPI app (my own or a family member's phone), so that I can pay the exact amount without typing anything.

- **Given** the QR is shown, **when** I scan and pay the exact amount, **then** within a few seconds the sheet changes to **Paid** with receipt number, amount and new outstanding, and the loan screen refreshes.
- The QR is single-use and fixed-amount: it cannot be paid twice or for another amount.

### U3 — Customer pays with a UPI app on the same phone
**As a customer** on my phone, I want buttons that open GPay / PhonePe / Paytm / any UPI app with the amount already filled in, so that I do not have to scan my own screen.

- **Given** the server returned UPI links (D1), **when** I tap an app button, **then** that app opens with SpeedMoney's merchant name and the exact amount filled in; if the app is not installed the button is hidden (Android) or the generic "Any UPI app" chooser is used.
- **Given** the server returned no links, **then** only the QR is shown, with the hint "Scan this QR from any UPI app".
- The app never builds a UPI link itself.

### U4 — Customer comes back from the UPI app
**As a customer**, I want SpeedMoney to know the result as soon as I return from my UPI app, so that I am not left wondering whether it worked.

- **Given** I paid in the UPI app, **when** I return to SpeedMoney, **then** the app immediately checks status (`GET …/payments/orders/:orderId`) and keeps checking every 3 s while the sheet is open.
- **Given** the bank is slow, **then** the sheet says "Waiting for your bank to confirm…" and keeps checking; "Check payment" asks again on demand.
- **Given** I closed the app after paying, **when** I open it again, **then** the loan shows the payment (settled by the webhook or the next status read).

### U5 — Payment fails or is abandoned
**As a customer**, I want to know why a payment failed and to try again easily.

- **Given** the UPI app reports a failure, **when** the gateway sends `payment.failed`, **then** the sheet shows the reason ("Incorrect UPI PIN", "Bank declined") and "Try again"; the same QR stays valid until it expires.
- **Given** I backed out without paying, **then** nothing changes and the QR is still open.

### U6 — Customer cancels, or the QR expires
**As a customer**, I want to cancel a payment I started, and old QRs to stop working, so that I never pay into something stale.

- **Given** the order is `created`, **when** I tap **Cancel**, **then** the server closes the QR at Razorpay and the sheet closes. Cancel after payment is refused: "Already paid".
- **Given** 15 minutes passed with no payment, **then** the sheet shows "This QR expired" and "Get a new QR".
- **Given** money arrives on a QR just after it was cancelled or expired, **then** it is still applied to the loan (or parked for review if it no longer fits) — money is never lost.

### U7 — Customer taps Pay again or reopens the app
**As a customer**, I want the same open payment back, not a second one, so that I cannot pay twice by accident.

- **Given** an order for the same loan and amount is `created` and not expired, **when** I tap Pay again (or on another phone), **then** I get the same QR.
- **Given** I want a different amount, **then** I cancel the open one first (the sheet offers it).

### G1 — Agent collects online by QR
**As an agent**, I want to show a QR on my phone that the customer scans with their own UPI app, so that the customer pays from their own account and I never handle their phone or PIN.

- **Given** I record a collection with an online part, **when** I submit, **then** the collection is `awaiting_online` and my screen shows a full-size QR for exactly the online amount, with a 2-hour countdown.
- **Given** the customer pays, **then** within a few seconds my screen shows **Collected** with the receipt number; the cash part (if any) was already receipted.
- **Given** the customer's bank is slow, **then** "Check payment" asks again; I can leave and the collection completes on its own when the money arrives.

### G2 — Agent cancels or resumes a QR
**As an agent**, I want to cancel a QR the customer will not pay, and get the same QR back after my app restarts.

- **Given** a QR is open, **when** I tap **Cancel QR**, **then** it is closed at Razorpay and the collection shows the online part as not collected (cash part stays recorded).
- **Given** my app restarted, **when** I open the customer, **then** the open QR is shown again, not a new one.

### S1 — Money arrives without the app watching
**As the business**, I want every captured payment applied exactly once, whichever route reports it first.

- **Given** the webhook (`qr_code.credited`), a status poll and the daily reconciliation may all report the same payment, **then** it is recorded once (`payment_refs` + order status), one receipt is issued, and later reports are no-ops.

### S2 — Money that cannot be applied
**As the business**, I want money we cannot apply to go to staff, not disappear.

- **Given** a payment for a different amount, on a loan already repaid, or on an unknown QR, **then** it is parked as `needs_review`, admins are notified, the customer sees "We received your payment; do not pay again; our team will confirm", and staff can refund it from Payment Reviews.

---

## 6. Done means
- No `razorpay_flutter` in `customer/` or `agent/`; no UPI ID or UPI link string in any app.
- Server: `npm test` and `npm run test:emu` pass, new online-payment tests included; live check passes on Razorpay test keys (create QR, pay, webhook, status, close).
- Apps: `flutter analyze` → No issues found!, `flutter test` → All tests passed! for customer and agent.
- Tried on a real Android phone: scan-to-pay, same-phone UPI app, cancel, expiry, agent QR.
