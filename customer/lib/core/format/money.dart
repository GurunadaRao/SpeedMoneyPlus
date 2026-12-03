import 'package:intl/intl.dart';

import '../config/app_config.dart';

/// Money is carried as integer paise everywhere (the server's rule). These helpers are the only place paise become
/// text. They use the same locale/symbol as `currencyFormatterProvider`, but drop ".00" on whole-rupee amounts so
/// headline figures read cleanly (₹50,000 rather than ₹50,000.00).
final _whole = NumberFormat.currency(locale: AppConfig.currencyLocale, symbol: AppConfig.currencySymbol, decimalDigits: 0);
final _fraction = NumberFormat.currency(locale: AppConfig.currencyLocale, symbol: AppConfig.currencySymbol, decimalDigits: 2);

/// `1000000` → `₹10,000`; `216667` → `₹2,166.67`.
String formatPaise(int paise) => (paise % 100 == 0 ? _whole : _fraction).format(paise / 100);

/// Compact headline amount: `20000000` → `₹2L`, `150000000` → `₹15L`, `5000000` → `₹50,000`.
String formatPaiseShort(int paise) {
  final rupees = paise ~/ 100;
  if (rupees >= 100000 && rupees % 100000 == 0) return '${AppConfig.currencySymbol}${rupees ~/ 100000}L';
  if (rupees >= 100000) return '${AppConfig.currencySymbol}${(rupees / 100000).toStringAsFixed(1)}L';
  return formatPaise(paise - paise % 100);
}

/// Basis points → percent text: `3000` → `30%`, `1450` → `14.5%`.
String formatBps(int bps) {
  final p = bps / 100;
  return '${p == p.roundToDouble() ? p.toInt() : p}%';
}

/// A rupee amount typed by a person ("25000", "25,000") → paise; null if it is not a whole-rupee amount.
int? parseRupeesToPaise(String input) {
  final cleaned = input.trim().replaceAll(RegExp(r'[₹,\s]'), '');
  if (!RegExp(r'^\d{1,9}$').hasMatch(cleaned)) return null;
  return int.parse(cleaned) * 100;
}
