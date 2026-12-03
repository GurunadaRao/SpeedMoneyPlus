/// Password strength rules, shown live as a checklist. The server (`server/src/lib/passwordPolicy.js`) is the
/// authority and answers `WEAK_PASSWORD` with the same rule names; this copy only gives instant feedback.
class PasswordRule {
  const PasswordRule(this.label, this.test);

  final String label;
  final bool Function(String password) test;
}

const maxPasswordLength = 128;

final passwordRules = <PasswordRule>[
  PasswordRule('At least 8 characters', (p) => p.length >= 8),
  PasswordRule('An uppercase letter', (p) => RegExp('[A-Z]').hasMatch(p)),
  PasswordRule('A lowercase letter', (p) => RegExp('[a-z]').hasMatch(p)),
  PasswordRule('A digit', (p) => RegExp('[0-9]').hasMatch(p)),
  PasswordRule('A special character', (p) => RegExp('[^A-Za-z0-9]').hasMatch(p)),
];

bool isStrongPassword(String password) => password.length <= maxPasswordLength && passwordRules.every((r) => r.test(password));
