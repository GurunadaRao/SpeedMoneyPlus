import 'package:intl/intl.dart';

/// Money is carried as integer paise everywhere (the server's rule). These helpers are the only place paise
/// become text for display or text becomes paise from user input — never use doubles for amounts.
final _whole = NumberFormat.currency(locale: 'en_IN', symbol: '₹', decimalDigits: 0);
final _fraction = NumberFormat.currency(locale: 'en_IN', symbol: '₹', decimalDigits: 2);

/// `1000000` → `₹10,000`; `216667` → `₹2,166.67`.
String formatPaise(int paise) => (paise % 100 == 0 ? _whole : _fraction).format(paise / 100);

/// Parses a rupee amount typed by a person ("10000", "2,166.67", "₹500") into paise.
/// Returns null for anything that is not a plain amount with at most two decimals.
int? parseRupeesToPaise(String input) {
  final cleaned = input.trim().replaceAll(RegExp(r'[₹,\s]'), '');
  final m = RegExp(r'^(\d{1,9})(?:\.(\d{1,2}))?$').firstMatch(cleaned);
  if (m == null) return null;
  final rupees = int.parse(m.group(1)!);
  final fraction = (m.group(2) ?? '').padRight(2, '0');
  return rupees * 100 + int.parse(fraction.isEmpty ? '0' : fraction);
}

/// Basis points → percent text: `3000` → `30%`, `1450` → `14.5%`.
String formatBps(int bps) {
  final p = bps / 100;
  return '${p == p.roundToDouble() ? p.toInt() : p}%';
}

/// Percent typed by a person ("30", "14.5") → basis points, or null if invalid.
int? parsePercentToBps(String input) {
  final m = RegExp(r'^(\d{1,3})(?:\.(\d{1,2}))?%?$').firstMatch(input.trim());
  if (m == null) return null;
  final fraction = (m.group(2) ?? '').padRight(2, '0');
  return int.parse(m.group(1)!) * 100 + int.parse(fraction.isEmpty ? '0' : fraction);
}
