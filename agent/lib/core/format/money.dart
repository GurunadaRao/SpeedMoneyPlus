import 'package:intl/intl.dart';

import '../config/app_config.dart';

/// Money is integer paise everywhere (the server's rule). These helpers are the only place paise become text.
final _whole = NumberFormat.currency(locale: AppConfig.currencyLocale, symbol: AppConfig.currencySymbol, decimalDigits: 0);
final _fraction = NumberFormat.currency(locale: AppConfig.currencyLocale, symbol: AppConfig.currencySymbol, decimalDigits: 2);

/// `1000000` → `₹10,000`; `216667` → `₹2,166.67`.
String formatPaise(int paise) => (paise % 100 == 0 ? _whole : _fraction).format(paise / 100);

/// A rupee amount typed by a person ("25000", "25,000") → paise; null if it is not a whole-rupee amount.
int? parseRupeesToPaise(String input) {
  final cleaned = input.trim().replaceAll(RegExp(r'[₹,\s]'), '');
  if (!RegExp(r'^\d{1,9}$').hasMatch(cleaned)) return null;
  return int.parse(cleaned) * 100;
}

/// `2026-12-15` → `15 Dec 2026`; anything unparsable is shown as is.
String formatDay(String? iso) {
  final d = iso == null ? null : DateTime.tryParse(iso);
  return d == null ? (iso ?? '—') : DateFormat('d MMM y').format(d.toLocal());
}

/// `YYYY-MM-DD` for the API.
String apiDay(DateTime d) => DateFormat('yyyy-MM-dd').format(d);
