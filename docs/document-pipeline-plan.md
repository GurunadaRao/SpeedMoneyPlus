# Document pipeline: sanction letter, disbursement letter, EMI invoice, NOC, Terms

Status: PLAN v2, nothing built yet. Updated 2026-12-04 after the templates arrived.
Source files (copied from the chat): `docs/templates-source/SANCTION.pdf`, `NOC.pdf`, `company-signature-source.png`.
These contain a sample borrower's name and the grievance officer's home address: check before committing or sharing.

## 1. What exists today (verified in code)

| Piece | Where | Notes |
|---|---|---|
| Document types | `server/src/documents/compose.js` `TYPES` | `agreement`, `disbursement_certificate`, `receipt`, `closure_certificate` |
| Templates | `server/src/documents/templates/*.v1.html` + `layout.v1.html` | HTML to PDF with headless Chrome (`renderer.js`), run by the worker (`worker.js`) |
| One-time creation | `document.service.js` `enqueue`, inside the business transaction | `tx.create` only, never re-rendered; a reversal revokes, a correction is a new document |
| Integrity | `signing.js` | `contentHash`, PDF `sha256`, HMAC `signature`, 128-bit `verifyId` in a QR, public verify page |
| Storage | `store.js` | Cloudinary raw, private, `overwrite:false`, signed expiring links; download names `<id>_<type>.pdf` |
| Watermark | `layout.v1.html` | Loan id, serial, time (to be replaced) |
| Customer signature | KYC kind `signature` (private file store) | Not yet printed on any document |
| Image tooling | `pngjs` is installed; no `sharp`, no PDF library | Enough to clean the company signature once, offline |
| 7-working-day offer validity | not enforced anywhere | See 3.6 |

## 2. What your three files contain

**SANCTION.pdf** (6 pages of KFS + 3 of letter):
- KFS Part 1: sanction date, borrower, account no., type, amount, disbursal schedule, term, instalments, interest rate and type, fees (processing fee upfront and per EMI, insurance), APR on annual and on tenor basis, contingent charges (penal slabs, foreclosure).
- KFS Part 2: recovery-agent clause 7.2(d), grievance clause 8.7, nodal grievance officer (Katikala Suresh, address, email, phone, timing), transfer/securitisation, collaborative lending, cooling-off (1 day, upfront fee retained).
- Detailed repayment schedule (outstanding principal, principal, fee, GST, interest, instalment, due date) and "Computation of APR" table.
- Acceptance line, then the Sanction Letter (items I to IX, NPA paragraph, "For and on behalf of SpeedMoney Plus Private Limited", name and designation of the signatory, acceptance line again).

**NOC.pdf** (2 pages): letterhead band with logo, name, regd. office, phone, website; NOC fields (date, NOC reference `SMP/NOC/YYYY/XXXX`, loan account no., customer ID, name, loan agreement no., loan type, closure date); four certifying paragraphs; "Release of security / property documents"; issued-at-request paragraph; system-generated note; website, contact, CIN, regd. office; "For SPEED MONEY PLUS PVT LTD".

**Signature image**: "Speedmoney Plus Private Limited / <signature> / Authorized Signatory" in blue, scanned (speckled, large white margins).

## 3. Things in your files that need a decision before anything legal goes out

1. **Who is the lender?** The sanction letter says the loan is "on behalf of **Sayyam Investments Private Limited**" and the KFS lists fees "Payable to Sayyam Investments Private Limited". The Terms you pasted also speak of "the Lender" separately from SpeedMoney Plus. Our app and documents today say "Lender: SpeedMoney Plus". The NOC is issued by "Speed Money Plus Pvt Ltd". A NOC and a sanction normally come from the lender of record. I will print exactly what you confirm; please say who is the lender and who issues each document.
2. **One legal name.** Three spellings appear: "SpeedMoney Plus Private Limited" (sanction), "Speed Money Plus Pvt Ltd" (NOC, with CIN U70200AP2026PTC128551), "Speedmoney Plus Private Limited" (signature image). Website `speedmoneyplus.in` (NOC) vs email domain `speedmoneyplus.com` (grievance). Which are correct? (CIN and address I will take from the NOC.)
3. **Payment routing.** Sanction item IV says repayment is "paid in the name of SpeedMoney Plus Private Limited through the link on the Mobile Application". Terms 3.3 and 3.7 say SpeedMoney Plus does not receive or hold funds and repayments are not routed through a pool account it controls. These two statements contradict each other as written.
4. **Interest method.** Terms 3.4 and the KFS say reducing balance (21.9% fixed on reducing balance). The sanction letter item III says "Type of rate of interest: Simple" and item II says "as per the market conditions prevalent at the time of disbursement". Our product today is a flat rate (for example 50% flat). The letter and KFS cannot print a rate type and APR our loans do not actually have.
5. **The KFS needs data we do not store.** GST on fees, a per-EMI fee, a processing fee split (upfront vs recurring), penal-charge slabs by days overdue, a 1-day cooling-off statement, both APR bases (annual and on-tenor), outstanding principal per instalment, and the 7.2(d) / 8.7 clause texts. Printing a correct KFS means the quote engine and the stored frozen quote must carry them. That is a product change, larger than a document change. I will not fill these with made-up numbers.
6. **7-working-day offer validity** (sanction item VII) is promised in the letter but nothing in the server enforces it. Either enforce it (a job that lapses unaccepted sanctions) or drop the line.
7. **Samples disagree with themselves** (so I will not copy values from them): KFS sanction date 09-12-2026 vs letter date 29-03-2026; EMI in words reads "fifty-four thousand and seven hundred ten-one" for a total of 54,711 (and the figure is the total of two EMIs, not "the applicable EMI"); loan application no. is 8 digits, ours is `SML…` (12 characters, as you set).
8. **NOC wording**: "Authorized signatory / system-generated receipt" looks like a leftover; I plan to print "Authorized signatory". And the NOC has "Loan account no." and "Loan agreement no.": we have one loan number. Default: both show the loan number, unless you give a separate agreement number.

## 4. Decisions I will take unless you say otherwise

- Types: `agreement` to `sanction_letter` (KFS + sanction letter in one document), `disbursement_certificate` to `disbursement_letter`, `receipt` to `emi_invoice`, `closure_certificate` to `noc`. Old records keep their old type and stay downloadable.
- File names: `<loan>_sanction-letter.pdf`, `<loan>_disbursement.pdf`, `<invoiceNo>_emi-invoice.pdf`, `<loan>_noc.pdf`.
- NOC is issued when the loan closes (same trigger as today's closure certificate). NOC reference `SMP/NOC/<year>/<4-digit sequence>` from an atomic counter.
- Customer timestamp on the disbursement letter = the moment the customer e-signed (OTP), to the second, IST.
- The sanction letter carries the e-sign evidence (OTP time, KFS hash) in place of the sample's tick-box line.
- Terms (clauses 3.1 to 3.13 exactly as pasted) live in one versioned server file, shown in the app's Terms tab and printed in the sanction letter as an annexure. Privacy tab untouched.
- The signature image is cleaned once offline (crop, remove speckle and white background, transparent PNG), committed with its SHA-256 pinned in a test. It already contains the company name and "Authorized Signatory", so the left column of the disbursement letter uses it as is.
- The signatory name and designation for the sanction letter (Katikala Suresh, Director, from your sample) are config, not hard-coded.
- Receipt number stays `RC` + 13 (15 max); only the label becomes "Invoice number". EMI invoice content unchanged, no tax lines added.

## 5. Work packages (in order)

**P1. Terms.** `terms.v1.json`, public `GET /api/terms`, rebuilt "Terms of Service" tab (expandable clauses, bundled fallback). Widget test. Independent of every decision above except none: can start now.

**P2. Shared layout v2.** Repeating "<legal name>" background mark (replaces loan id / serial text); logo footprint in one corner of every page; micro-text border with document id and hash fragment; letterhead band like the NOC (logo, name, address, phone, website, CIN) on every document; fails closed if an asset is missing.

**P3. EMI invoice.** Rename only (titles, labels, file name, apps, message templates).

**P4. Disbursement letter.** Content as today. New last page: two borderless columns, kept together. Left: company signature image. Right: customer signature (from KYC), customer name, "Signed on <date time to the second> IST". Missing signature or timestamp makes generation fail and alerts admins; such a letter is never issued. Customer signature image hash is part of the printed data (covered by `contentHash` and the HMAC).

**P5. NOC.** Layout and wording from NOC.pdf verbatim, fields filled from stored data (customer name, customer ID `SMC…`, loan number, loan type, closure date, NOC reference). Replaces the closure certificate everywhere (template, type, triggers in `payments.service` and `adjustments.service`, app labels).

**P6. Sanction letter.** Layout from SANCTION.pdf. Depends on 3.1 to 3.6: until the quote carries the KFS fields, I can only print what the loan really has, and the layout will mark nothing as "NA" that is actually unknown. Recommended order: first decide 3.1 to 3.6, then extend the quote and KFS data, then build this.

**P7. Tamper-proofing.** One document per (loan, type, payment) enforced by a uniqueness guard in the same transaction; Cloudinary private + `overwrite:false` + signed expiring links (kept); embedded PDF metadata; edit/annotate permission flags via `qpdf` (needed on the worker host and the future EC2); verify page also shows the signature-image fingerprint. Honest limit: no PDF can be made impossible to edit; the check page (SHA-256 and HMAC) is the real guarantee. Recommended phase 2: a certificate-based digital signature (PKCS#7) from a CA you choose.

**P8. Migration and data.** New types and v2 templates go live together; old documents untouched; reseed demo loans; verify downloads and names.

**P9. Verification.** Update server tests (types, names, signature block, fail-closed cases, one-document-only); render every type to PDF then to images and inspect (watermark, corner mark, letterhead, last-page alignment); `flutter analyze` and `flutter test` for customer and admin; `work/WORK_LOG.md`.

## 6. What can start now

P1 (Terms), P2 (layout), P3 (EMI invoice), P4 (disbursement letter), P5 (NOC) need only the files you gave plus the legal-name answer (3.2). P6 (sanction letter) waits for 3.1 to 3.6.

## 7. Questions

- 3.1: who is the lender of record, and who issues the sanction letter, disbursement letter, invoice and NOC?
- 3.2: the exact legal name, website and email domain.
- 3.3, 3.4: which statement is right for repayment routing and for the interest method?
- 3.5: is extending the quote and KFS data (GST, per-EMI fee, penal slabs, APR on both bases) in scope now?
- 3.6: enforce the 7-working-day validity, or drop that line?
- Separate agreement number for the NOC, or the loan number twice?
