# Report — product form, KYC panel, e-Sign evidence, device-test plumbing (2026-12-03)

## What changed

| Area | Change |
| --- | --- |
| Admin · product form | Archive section cards: **Basic Information**, **Loan Amounts**, **Tenure Options & Rates**, **Charges**; Cancel + Publish / Save Changes on one row; error banner; the shell supplies the page title (no second app bar). Validation and save logic unchanged (`buildProductDraft`, version carried on edit). |
| Admin · KYC | `KycDocumentsPanel` (archive KycDocumentsVerificationPanel): one card per required document (Aadhaar, PAN, selfie, signature, + asset when the loan needs it), `n/m FILES` badge, UPLOADED / PENDING / SENT BACK, file type + size, footer status. **Pictures open inside the app** (pinch-zoom viewer over the 2-minute audited link); PDFs open in the phone's viewer. Roles without `pii.read` see status only. |
| Admin · agreement | `AgreementPanel` (archive AgreementVerificationPanel) on the e-Sign & Payout stage: signed / not signed, signed time, **KFS SHA-256 hash** (copy), the server-generated PDFs (agreement, payout certificate, receipts) with status, **View**, and **Retry** for a failed PDF (`payments.record` only). New repository calls: `generated-documents` list / download / retry. |
| Server · local device testing | `DEV_PUBLIC_URL` (ignored in production). With it, the memory file and PDF stores hand out **signed, expiring http links** served by `/dev-files` (PUT = KYC upload, GET = download; HMAC per file + method + expiry, per-process key). Before this a phone could not upload KYC documents at all in local dev (`memory://` links). The PDF worker also runs inside the server process in this mode, because the memory PDF store is per process. |
| Server · test | `loanOverview.test.js` asserted global counters grew by 1 while other test files moved their own loans concurrently (flaky). Now asserts `>= 1`, which is certain while the test's own loan is in that state. |

## Tests

| Suite | Result |
| --- | --- |
| Server `npm run test:emu:iso` | **554 pass / 0 fail / 1 skipped** (555), incl. new `devFiles.test.js` (off by default; upload → download round trip; wrong method / other file / tampered / expired / prototype key → 403; agreement PDF served as `application/pdf`; missing → 404) |
| Admin `flutter analyze` | No issues found! |
| Admin `flutter test` | **123 passed** — new: `loan_documents_test.dart` (7: counts, in-app viewer + audited link, no-pii role, asset + sent-back, not signed, signed hash + PDFs + retry, underwriter cannot retry), product form (2: section cards + nothing sent while invalid; edit sends version, conflict shown, form kept) |

## Running locally on the phone

```
server:  FIRESTORE_EMULATOR_HOST=127.0.0.1:8180 FIREBASE_AUTH_EMULATOR_HOST=127.0.0.1:9199 \
         DEV_RELAX_LIMITS=true DEV_PUBLIC_URL=http://127.0.0.1:8860 node --env-file-if-exists=.env src/server.js
adb:     adb reverse tcp:8860 tcp:8860; adb reverse tcp:9199 tcp:9199; adb reverse tcp:8180 tcp:8180
apps:    flutter run --dart-define=USE_FIREBASE_EMULATOR=true   (customer also --dart-define=BACKEND_URL=http://127.0.0.1:8860)
```

Files uploaded in this mode live in server memory: restarting the server loses them (the loan records stay in the emulator).

## Not done

- Per-document "Return" button on each KYC card (archive has it): sending back is done from **Next actions → Send back for correction**, which already lets staff pick the documents.
- Product logo / EMI due day / grace period from the archive form: the server's product model has no such fields.
