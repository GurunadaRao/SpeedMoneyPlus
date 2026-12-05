/// The Terms and Conditions text, as served by `GET /api/terms` (one versioned file on the server is the single source).
class TermsDocument {
  const TermsDocument({required this.version, required this.title, required this.clauses});

  factory TermsDocument.fromJson(Map<String, dynamic> j) => TermsDocument(
        version: '${j['version'] ?? ''}',
        title: '${j['title'] ?? 'Terms and Conditions'}',
        clauses: [
          for (final c in (j['clauses'] is List ? j['clauses'] as List : const []))
            if (c is Map<String, dynamic> && '${c['title'] ?? ''}'.isNotEmpty) TermsClause.fromJson(c),
        ],
      );

  final String version;
  final String title;
  final List<TermsClause> clauses;
}

class TermsClause {
  const TermsClause({required this.number, required this.title, required this.paragraphs});

  factory TermsClause.fromJson(Map<String, dynamic> j) => TermsClause(
        number: '${j['number'] ?? ''}',
        title: '${j['title'] ?? ''}',
        paragraphs: [
          for (final p in (j['paragraphs'] is List ? j['paragraphs'] as List : const []))
            if (p is String && p.trim().isNotEmpty) p,
        ],
      );

  final String number;
  final String title;
  final List<String> paragraphs;
}
