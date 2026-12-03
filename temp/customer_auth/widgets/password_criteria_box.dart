import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:sm_customer/app/theme/app_text_theme.dart';

// =============================================================================
// PasswordCriteriaBox — fully isolated widget.
// Has its own listener on the controller so it repaints ONLY its own subtree,
// never touching the parent _RegisterScreenState on each keystroke.
// =============================================================================
class PasswordCriteriaBox extends StatefulWidget {
  const PasswordCriteriaBox({super.key, required this.controller});
  final TextEditingController controller;

  @override
  State<PasswordCriteriaBox> createState() => PasswordCriteriaBoxState();
}

class PasswordCriteriaBoxState extends State<PasswordCriteriaBox> {
  static const Color _primary = Color(0xFF00B074);
  static const Color _background = Color(0xFFF8FAFC);
  static const Color _surface = Color(0xFFFFFFFF);
  static const Color _onSurface = Color(0xFF0B2545);
  static const Color _onSurfaceVariant = Color(0xFF475569);
  static const Color _outline = Color(0xFFCBD5E1);

  static final _reUpper = RegExp(r'[A-Z]');
  static final _reLower = RegExp(r'[a-z]');
  static final _reDigit = RegExp(r'[0-9]');
  static final _reSpecial = RegExp(r'[!@#\$%^&*(),.?":{}|<>_+\-=\[\]\\]');

  // Cached state — updated only when the controller text changes.
  bool _minLen = false;
  bool _upper = false;
  bool _lower = false;
  bool _digit = false;
  bool _special = false;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onChanged);
    _evaluate(widget.controller.text);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onChanged);
    super.dispose();
  }

  void _onChanged() => setState(() => _evaluate(widget.controller.text));

  void _evaluate(String t) {
    _minLen = t.length >= 8;
    _upper = t.contains(_reUpper);
    _lower = t.contains(_reLower);
    _digit = t.contains(_reDigit);
    _special = t.contains(_reSpecial);
  }

  bool get _allMet => _minLen && _upper && _lower && _digit && _special;

  static final _tsReqMet = AppFont.style(
    fontSize: 12, fontWeight: FontWeight.w600, color: _primary,
  );
  static final _tsReqUnmet = AppFont.style(
    fontSize: 12, fontWeight: FontWeight.w600, color: _onSurface,
  );
  static final _tsChipMet = AppFont.style(
    fontSize: 11, fontWeight: FontWeight.w600, color: _primary,
  );
  static final _tsChipUnmet = AppFont.style(
    fontSize: 11, fontWeight: FontWeight.w600, color: _onSurfaceVariant,
  );

  @override
  Widget build(BuildContext context) {
    if (widget.controller.text.isEmpty) return const SizedBox.shrink();
    return AnimatedContainer(
      duration: const Duration(milliseconds: 200),
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: _allMet ? _primary.withValues(alpha: 0.05) : _background,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: _allMet
              ? _primary.withValues(alpha: 0.3)
              : _outline.withValues(alpha: 0.6),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                _allMet ? LucideIcons.shieldCheck : LucideIcons.shieldAlert,
                size: 16,
                color: _allMet ? _primary : _onSurfaceVariant,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  _allMet ? 'Strong password requirements met' : 'Password requirements:',
                  style: _allMet ? _tsReqMet : _tsReqUnmet,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8, runSpacing: 8,
            children: [
              _chip('8+ chars', _minLen),
              _chip('A-Z', _upper),
              _chip('a-z', _lower),
              _chip('0-9', _digit),
              _chip('Symbol', _special),
            ],
          ),
        ],
      ),
    );
  }

  Widget _chip(String label, bool isMet) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 180),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: isMet ? _primary.withValues(alpha: 0.1) : _surface,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: isMet ? _primary.withValues(alpha: 0.3) : _outline,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(isMet ? LucideIcons.check : LucideIcons.x,
              size: 12, color: isMet ? _primary : _onSurfaceVariant),
          const SizedBox(width: 4),
          Text(label, style: isMet ? _tsChipMet : _tsChipUnmet),
        ],
      ),
    );
  }
}
