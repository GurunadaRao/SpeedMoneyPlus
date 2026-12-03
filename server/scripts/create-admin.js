// Bootstrap an admin account (there is no public sign-up). Run with the service account / emulator env:
//   ADMIN_PASSWORD='…' npm run admin:create -- --email a@speedmoney.in --name "Asha Rao" [--role super_admin]
// The password is read from ADMIN_PASSWORD or an interactive prompt, never from argv (shell history).
const readline = require('node:readline/promises');
const { parseArgs } = require('node:util');
const repo = require('../src/admin/admin.repository');
const hasher = require('../src/lib/passwordHasher');
const { email: emailSchema } = require('../src/lib/validators');

async function main() {
  const { values } = parseArgs({ options: { email: { type: 'string' }, name: { type: 'string' }, role: { type: 'string', default: 'super_admin' } } });
  if (!values.email || !values.name) throw new Error('--email and --name are required');
  const email = emailSchema.parse(values.email);

  let password = process.env.ADMIN_PASSWORD;
  if (!password) {
    const rl = readline.createInterface({ input: process.stdin, output: process.stdout });
    password = await rl.question('Password (visible while typing): ');
    rl.close();
  }
  const violation = hasher.policyViolation(password, [email.split('@')[0], ...values.name.split(/\s+/)]);
  if (violation) throw new Error(`Weak password: ${violation}`);

  // No Firebase Auth user is created here: the first successful login's custom token creates it (uid = adminId).
  const adminId = await repo.create({ email, name: values.name, role: values.role, passwordRecord: await hasher.hash(password) });
  console.log(`Created ${values.role} ${email} (${adminId})`);
}

main().catch((e) => { console.error(e.code || e.message); process.exit(1); });
