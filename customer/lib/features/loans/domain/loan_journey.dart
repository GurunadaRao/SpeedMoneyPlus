import 'loan_models.dart';

/// What the customer should do (or wait for) next. Derived from the server's status and checklist only — the server
/// still enforces every rule; this just picks the right screen and words.
enum NextStep {
  uploadDocuments('Upload your documents', 'Add your Aadhaar, PAN, a selfie and your signature.', actionable: true),
  fixReturns('Update a few details', 'Our team needs some details corrected before continuing.', actionable: true),
  inReview('We’re reviewing your application', 'This usually takes up to 48 hours. We’ll notify you.'),
  addBank('Add your bank account', 'Tell us where to send the money.', actionable: true),
  bankInReview('Verifying your bank account', 'We’re checking your bank details.'),
  signAgreement('Review and sign your agreement', 'Check the key facts and sign with an OTP.', actionable: true),
  payout('Sending your money', 'Your payout is being processed.'),
  repaying('Loan active', 'Repay on time to keep your record clean.', actionable: true),
  closed('Loan closed', 'All instalments are paid. Thank you!'),
  rejected('Application not approved', 'You can apply again after the waiting period.'),
  cancelled('Application cancelled', 'You can start a new application at any time.');

  const NextStep(this.title, this.subtitle, {this.actionable = false});
  final String title;
  final String subtitle;
  final bool actionable;
}

NextStep nextStepFor(Loan l) {
  switch (l.status) {
    case LoanStatus.rejected:
      return NextStep.rejected;
    case LoanStatus.cancelled:
      return NextStep.cancelled;
    case LoanStatus.closed:
      return NextStep.closed;
    case LoanStatus.active:
      return NextStep.repaying;
    case LoanStatus.underReview:
    case LoanStatus.approved:
      if (l.returns.isNotEmpty) return NextStep.fixReturns;
      final c = l.checklist;
      if (l.status == LoanStatus.underReview) return c.documentsSubmitted ? NextStep.inReview : NextStep.uploadDocuments;
      if (!c.bankSubmitted) return NextStep.addBank;
      if (!c.bankVerified) return NextStep.bankInReview;
      if (!c.agreementSigned) return NextStep.signAgreement;
      return NextStep.payout;
  }
}

/// The milestones shown on the journey tracker, in order.
enum Milestone {
  applied('Applied'),
  documents('Documents'),
  approval('Approval'),
  bank('Bank'),
  agreement('Agreement'),
  payout('Payout');

  const Milestone(this.label);
  final String label;
}

/// How many milestones are complete (0…6). A finished payout (active/closed) completes all of them.
int milestonesDone(Loan l) {
  if (l.status == LoanStatus.active || l.status == LoanStatus.closed) return Milestone.values.length;
  final c = l.checklist;
  var n = 1; // applied
  if (c.documentsSubmitted) n = 2;
  if (c.kycVerified || l.status == LoanStatus.approved) n = 3;
  if (c.bankVerified) n = 4;
  if (c.agreementSigned) n = 5;
  return n;
}

/// The application can be withdrawn before signing (server: CANNOT_CANCEL otherwise).
bool canCancel(Loan l) => (l.status == LoanStatus.underReview || l.status == LoanStatus.approved) && !l.checklist.agreementSigned;

// ── Input checks: instant feedback that mirrors the server's validators (the server checks again). ──

const _d = [
  [0, 1, 2, 3, 4, 5, 6, 7, 8, 9], [1, 2, 3, 4, 0, 6, 7, 8, 9, 5], [2, 3, 4, 0, 1, 7, 8, 9, 5, 6], [3, 4, 0, 1, 2, 8, 9, 5, 6, 7],
  [4, 0, 1, 2, 3, 9, 5, 6, 7, 8], [5, 9, 8, 7, 6, 0, 4, 3, 2, 1], [6, 5, 9, 8, 7, 1, 0, 4, 3, 2], [7, 6, 5, 9, 8, 2, 1, 0, 4, 3],
  [8, 7, 6, 5, 9, 3, 2, 1, 0, 4], [9, 8, 7, 6, 5, 4, 3, 2, 1, 0],
];
const _p = [
  [0, 1, 2, 3, 4, 5, 6, 7, 8, 9], [1, 5, 7, 6, 2, 8, 3, 0, 9, 4], [5, 8, 0, 3, 7, 9, 6, 1, 4, 2], [8, 9, 1, 6, 0, 4, 3, 5, 2, 7],
  [9, 4, 5, 3, 1, 2, 6, 8, 7, 0], [4, 2, 8, 6, 5, 7, 3, 9, 0, 1], [2, 7, 9, 3, 8, 0, 6, 4, 1, 5], [7, 0, 4, 6, 9, 1, 3, 2, 5, 8],
];

String digitsOnly(String s) => s.replaceAll(RegExp(r'\D'), '');

/// 12 digits, not starting with 0/1, with a valid Verhoeff check digit (as UIDAI issues them).
bool isValidAadhaar(String input) {
  final s = digitsOnly(input);
  if (!RegExp(r'^[2-9]\d{11}$').hasMatch(s)) return false;
  var c = 0;
  final digits = s.split('').reversed.map(int.parse).toList();
  for (var i = 0; i < digits.length; i++) {
    c = _d[c][_p[i % 8][digits[i]]];
  }
  return c == 0;
}

bool isValidPan(String input) => RegExp(r'^[A-Z]{3}[ABCFGHJKLPT][A-Z]\d{4}[A-Z]$').hasMatch(input.trim().toUpperCase());
bool isValidIfsc(String input) => RegExp(r'^[A-Z]{4}0[A-Z0-9]{6}$').hasMatch(input.trim().toUpperCase());
bool isValidAccountNumber(String input) => RegExp(r'^\d{9,18}$').hasMatch(input.trim());
bool isValidMobile(String input) => RegExp(r'^[6-9]\d{9}$').hasMatch(digitsOnly(input).replaceFirst(RegExp(r'^91(?=\d{10}$)'), ''));
bool isValidPersonName(String input) => RegExp(r"^\p{L}[\p{L} .'-]{2,59}$", unicode: true).hasMatch(input.trim());

/// Last 10 digits of an Indian mobile, for comparing numbers typed in different formats.
String mobileKey(String input) {
  final d = digitsOnly(input);
  return d.length >= 10 ? d.substring(d.length - 10) : d;
}
