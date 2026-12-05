// The company details printed on every document (letterhead, background mark, footprint). Taken from the issued
// NOC template (docs/templates-source/NOC.pdf): that document is the source of truth, edit it here only to match.
const fs = require('node:fs');
const path = require('node:path');
const crypto = require('node:crypto');

const COMPANY = {
  legalName: 'SPEED MONEY PLUS PVT LTD', // letterhead name, as on the NOC
  markName: 'SpeedMoney Plus Private Limited', // repeating background mark, as on the sanction letter
  registeredOffice: 'Near Government Hospital, Podi Road, Rangabomma Centre, Lakshmipuram, Kruthivennu Mandal, PIN 521324',
  phone: '8309842575',
  website: 'www.speedmoneyplus.in',
  cin: 'U70200AP2026PTC128551',
  // Sanction letter (docs/templates-source/SANCTION.pdf): the lender of record the loan is sanctioned on behalf of,
  // the person who signs the letter, and the grievance officer printed when staff have not set one in Config.
  lenderName: 'Sayyam Investments Private Limited',
  signatory: { name: 'Katikala Suresh', designation: 'Director' },
  grievanceOfficer: {
    name: 'Katikala Suresh', designation: 'Redressal Officer', email: 'support@speedmoneyplus.com', phone: '6281109545',
    address: '5-44, Katikala Vari Meraka, Perupalem, West Godavari, Andhra Pradesh – 534281.', hours: 'Monday to Saturday, 9:00am to 6:00pm',
  },
};

// The logo is read once. A missing file throws: a document is never issued without the company's mark (the worker
// retries, then fails the record and alerts admins).
let logoUri;
function logoDataUri() {
  logoUri ||= `data:image/jpeg;base64,${fs.readFileSync(path.join(__dirname, 'assets', 'logo.jpg')).toString('base64')}`;
  return logoUri;
}

// The company's signature and name (cleaned scan of docs/templates-source/company-signature-source.png), constant for every
// document. Its SHA-256 is pinned in a test, so changing the picture is always a deliberate change.
let signature;
function companySignature() {
  if (!signature) {
    const buf = fs.readFileSync(path.join(__dirname, 'assets', 'company-signature.png'));
    signature = { src: `data:image/png;base64,${buf.toString('base64')}`, sha256: crypto.createHash('sha256').update(buf).digest('hex') };
  }
  return signature;
}

module.exports = { COMPANY, logoDataUri, companySignature };
