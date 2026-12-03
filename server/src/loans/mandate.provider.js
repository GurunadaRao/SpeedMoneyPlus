// Auto-debit (NACH / UPI AutoPay) provider interface. The vendor registers a mandate on the customer's bank account and pulls
// instalments from it; results come back asynchronously through POST /api/mandates/callback (see mandate.service).
//   register({ mndId, loanId, maxAmountPaise, startDate, endDate, frequency }) → { providerRef }
//   cancel({ providerRef })
//   debit({ mndId, providerRef, debitId, amountPaise, dueDate })               → { providerDebitRef }
// A real adapter resolves the customer's bank account itself (from the loan's encrypted bank details, audited); the account
// number never travels through this interface. Until one is set with setMandateProvider(), every call fails with
// MANDATE_UNAVAILABLE rather than pretending to register or debit.
const crypto = require('node:crypto');
const { AppError } = require('../errors');

const unavailable = {
  async register() { throw new AppError(503, 'MANDATE_UNAVAILABLE'); },
  async cancel() { throw new AppError(503, 'MANDATE_UNAVAILABLE'); },
  async debit() { throw new AppError(503, 'MANDATE_UNAVAILABLE'); },
};

// In-memory stand-in for tests and local development: remembers every call; `failNext` makes the next call throw.
class FakeMandateProvider {
  constructor() { this.registered = []; this.cancelled = []; this.debits = []; this.failNext = null; }
  #maybeFail() { if (this.failNext) { const e = this.failNext; this.failNext = null; throw e; } }
  async register(m) { this.#maybeFail(); const providerRef = `fm_${crypto.randomBytes(8).toString('hex')}`; this.registered.push({ ...m, providerRef }); return { providerRef }; }
  async cancel(m) { this.#maybeFail(); this.cancelled.push(m); }
  async debit(d) { this.#maybeFail(); const providerDebitRef = `fd_${crypto.randomBytes(8).toString('hex')}`; this.debits.push({ ...d, providerDebitRef }); return { providerDebitRef }; }
}

let current = unavailable;
const getMandateProvider = () => current;
const setMandateProvider = (impl) => { current = impl ?? unavailable; };

module.exports = { FakeMandateProvider, getMandateProvider, setMandateProvider };
