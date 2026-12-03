// Request shapes shared by the application, resubmit and bank flows (strict: unknown keys are rejected).
const { z } = require('zod');
const { phone, bankAccount, ifsc } = require('../lib/validators');
const { getPii } = require('../security/pii');
const { maskAccount, maskPhone } = require('../security/mask');
const { piiContext } = require('./common');

const personName = z.string().trim().min(3).max(60).regex(/^\p{L}[\p{L} .'-]*$/u);

const nomineeSchema = z.object({
  name: personName, phone, relationship: z.enum(['spouse', 'parent', 'sibling', 'friend', 'other']),
}).strict();

const bankSchema = z.object({
  accountHolderName: z.string().trim().min(2).max(60).regex(/^\p{L}[\p{L} .'-]*$/u),
  accountNumber: bankAccount,
  ifsc,
}).strict();

const fileRefSchema = z.object({ fileRef: z.string().max(200) }).strict();

// What gets stored for a bank submission: the encrypted account number (for loan_pii) and the masked view (for the loan).
function bankStorage(loanId, b) {
  return {
    token: getPii().encrypt(b.accountNumber, piiContext(loanId, 'bankAccount')),
    view: { holderName: b.accountHolderName, ifsc: b.ifsc, accountMasked: maskAccount(b.accountNumber) },
  };
}

// What gets stored for a nominee: the phone only encrypted (bound to this loan) plus a masked copy for display.
function nomineeStorage(loanId, n) {
  return { name: n.name, relationship: n.relationship, phoneMasked: maskPhone(n.phone), phoneToken: getPii().encrypt(n.phone, piiContext(loanId, 'nomineePhone')) };
}
const nomineePhone = (loanId, nominee) => (nominee?.phoneToken ? getPii().decrypt(nominee.phoneToken, piiContext(loanId, 'nomineePhone')) : null);

module.exports = { personName, nomineeSchema, bankSchema, fileRefSchema, bankStorage, nomineeStorage, nomineePhone };
