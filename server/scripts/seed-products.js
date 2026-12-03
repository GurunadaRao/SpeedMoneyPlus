// Seed a starter catalogue of loan products (idempotent: a title that already exists is left alone).
// Local emulator:  FIRESTORE_EMULATOR_HOST=127.0.0.1:8180 FIREBASE_AUTH_EMULATOR_HOST=127.0.0.1:9199 npm run seed:products
// Rates are the TOTAL flat rate over the whole tenure (basis points). Amounts are paise.
const crypto = require('node:crypto');
const { db } = require('../src/config/firebase');
const products = require('../src/loans/products.service');

const R = (rupees) => rupees * 100;
const CATALOGUE = [
  {
    title: 'Quick Cash', description: 'Small, fast cash for everyday needs. Repay in 3 to 6 months.',
    minAmountPaise: R(5000), maxAmountPaise: R(25000), amountStepPaise: R(1000), amountChipsPaise: [R(5000), R(10000), R(15000), R(25000)],
    tiers: [{ tenureMonths: 3, flatRateBps: 1800 }, { tenureMonths: 6, flatRateBps: 2600 }], frequencies: ['monthly'],
  },
  {
    title: 'Salary Advance', description: 'Bridge the gap until payday. Monthly or every 15 days.',
    minAmountPaise: R(10000), maxAmountPaise: R(100000), amountStepPaise: R(5000), amountChipsPaise: [R(10000), R(25000), R(50000), R(100000)],
    tiers: [{ tenureMonths: 6, flatRateBps: 3000 }, { tenureMonths: 12, flatRateBps: 3600 }], frequencies: ['monthly', 'biweekly'],
  },
  {
    title: 'Personal Loan', description: 'A flexible loan for planned expenses. Up to 18 months.',
    minAmountPaise: R(25000), maxAmountPaise: R(200000), amountStepPaise: R(5000), amountChipsPaise: [R(25000), R(50000), R(100000), R(200000)],
    tiers: [{ tenureMonths: 6, flatRateBps: 2800 }, { tenureMonths: 12, flatRateBps: 3400 }, { tenureMonths: 18, flatRateBps: 4000 }], frequencies: ['monthly'],
    assetDocThresholdPaise: R(150000),
  },
  {
    title: 'Business Boost', description: 'Working capital for small businesses. Up to 24 months.',
    minAmountPaise: R(50000), maxAmountPaise: R(500000), amountStepPaise: R(10000), amountChipsPaise: [R(50000), R(100000), R(250000), R(500000)],
    tiers: [{ tenureMonths: 12, flatRateBps: 3800 }, { tenureMonths: 18, flatRateBps: 4400 }, { tenureMonths: 24, flatRateBps: 5000 }], frequencies: ['monthly'],
    assetDocThresholdPaise: R(200000),
  },
];

async function main() {
  const existing = new Set((await db().collection('loan_products').get()).docs.map((d) => d.data().title));
  for (const p of CATALOGUE) {
    if (existing.has(p.title)) { console.log(`= ${p.title}: already there`); continue; }
    const out = await products.create({ status: 'live', chargeCodes: ['platform_charge', 'service_charge'], assetDocThresholdPaise: null, ...p }, 'seed-script', `seed_${crypto.randomBytes(12).toString('hex')}`);
    console.log(`+ ${out.title} (${out.productId})`);
  }
}

main().then(() => process.exit(0), (e) => { console.error(e); process.exit(1); });
