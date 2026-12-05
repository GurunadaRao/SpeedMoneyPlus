// What a loan looks like on the wire. Two views, both allow-lists (security/dto): the customer sees their own loan with
// masked identifiers; staff see more, but still never full Aadhaar/PAN/account numbers (those come only from the
// audited admin PII endpoint). Anything not listed here cannot leave the server.
const { dto } = require('../security/dto');

const quote = {
  principalPaise: true, interestPaise: true, totalPayablePaise: true, instalments: [true],
  charges: [{ code: true, label: true, amountPaise: true }], chargesPaise: true, netDisbursalPaise: true, aprPercent: true,
};
const common = {
  loanId: true, status: true, version: true,
  terms: { principalPaise: true, tenureMonths: true, flatRateBps: true, frequency: true },
  quote,
  employment: { type: true, monthlyIncomePaise: true, employerName: true, employerAddress: true },
  nominee: { name: true, phoneMasked: true, relationship: true }, // full numbers: audited PII endpoint only
  referral: { name: true, phoneMasked: true, verifiedAt: true },
  checklist: { documentsSubmitted: true, kycVerified: true, bankSubmitted: true, bankVerified: true, agreementSigned: true },
  assetDocRequired: true,
  returns: [{ field: true, reason: true, note: true, at: true }],
  kyc: { aadhaarMasked: true, panMasked: true },
  bank: { holderName: true, ifsc: true, accountMasked: true },
  disbursement: { disbursedAt: true, amountPaise: true, proof: { mime: true, uploadedAt: true } },
  summary: { outstandingPaise: true, paidPaise: true, nextDueDate: true, overdue: true, instalmentCount: true },
  rejectionReason: true, closedAt: true, createdAt: true, updatedAt: true,
};

const customerView = dto({ ...common, product: { productId: true, title: true } });
const adminView = dto({
  ...common,
  uid: true, product: { productId: true, title: true, version: true },
  bank: { holderName: true, ifsc: true, accountMasked: true, nameMatches: true },
  assignedAgentId: true, deletedAt: true, deletedBy: true, deleteReason: true,
  review: { kycVerifiedBy: true, kycVerifiedAt: true, bankVerifiedBy: true, bankVerifiedAt: true, decidedBy: true, decidedAt: true },
  disbursement: {
    disbursedAt: true, amountPaise: true, startedBy: true, startedAt: true, confirmedBy: true, utr: true,
    proof: { mime: true, sizeBytes: true, uploadedBy: true, uploadedAt: true },
  },
  returns: [{ field: true, reason: true, note: true, at: true, by: true }],
});
const adminListItem = dto({
  loanId: true, uid: true, status: true, version: true, product: { productId: true, title: true },
  terms: { principalPaise: true, tenureMonths: true, frequency: true },
  checklist: { documentsSubmitted: true, kycVerified: true, bankSubmitted: true, bankVerified: true, agreementSigned: true },
  returns: [{ field: true }], summary: { outstandingPaise: true, nextDueDate: true, overdue: true }, assignedAgentId: true, deletedAt: true, createdAt: true,
});

// `returns` is stored as a map (field → details); the wire format is a list.
const withReturnsList = (loan) => ({ ...loan, returns: Object.entries(loan.returns || {}).map(([field, v]) => ({ field, ...v })) });

// A payout that has been started but not confirmed is internal; the customer sees disbursement details only once money moved.
const forCustomer = (loan) => ({ ...withReturnsList(loan), disbursement: loan.disbursement?.disbursedAt ? loan.disbursement : undefined });

module.exports = {
  customerLoan: (loan) => customerView(forCustomer(loan)),
  adminLoan: (loan) => adminView(withReturnsList(loan)),
  adminLoanListItem: (loan) => adminListItem(withReturnsList(loan)),
};
