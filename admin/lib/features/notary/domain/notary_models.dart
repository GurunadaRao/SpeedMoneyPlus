/// Notary document kinds the server accepts, with the label shown to the admin.
enum NotaryCategory {
  affidavit('affidavit', 'Affidavit'),
  agreement('agreement', 'Agreement'),
  powerOfAttorney('power_of_attorney', 'Power of attorney'),
  indemnityBond('indemnity_bond', 'Indemnity bond'),
  declaration('declaration', 'Declaration'),
  other('other', 'Other');

  const NotaryCategory(this.code, this.label);
  final String code;
  final String label;

  static NotaryCategory fromCode(String? code) => values.firstWhere((c) => c.code == code, orElse: () => other);
}

const notaryMaxBytes = 5 * 1024 * 1024;
const notaryMimeByExtension = {'pdf': 'application/pdf', 'jpg': 'image/jpeg', 'jpeg': 'image/jpeg', 'png': 'image/png'};

/// A notary file stored under a customer. Admin-only: customers and agents never see these.
class NotaryDocument {
  const NotaryDocument({
    required this.docId,
    required this.uid,
    required this.title,
    required this.category,
    required this.mime,
    required this.sizeBytes,
    this.note,
    this.uploadedBy,
    this.createdAt,
  });

  factory NotaryDocument.fromJson(Map<String, dynamic> j) => NotaryDocument(
        docId: j['docId'] as String? ?? '',
        uid: j['uid'] as String? ?? '',
        title: j['title'] as String? ?? '',
        category: NotaryCategory.fromCode(j['category'] as String?),
        note: j['note'] as String?,
        mime: j['mime'] as String? ?? '',
        sizeBytes: (j['sizeBytes'] as num?)?.toInt() ?? 0,
        uploadedBy: j['uploadedBy'] as String?,
        createdAt: j['createdAt'] is String ? DateTime.tryParse(j['createdAt'] as String)?.toLocal() : null,
      );

  final String docId;
  final String uid;
  final String title;
  final NotaryCategory category;
  final String? note;
  final String mime;
  final int sizeBytes;
  final String? uploadedBy;
  final DateTime? createdAt;

  bool get isPdf => mime == 'application/pdf';
}

/// A file the admin chose, ready to upload.
class NotaryFile {
  const NotaryFile({required this.name, required this.bytes});
  final String name;
  final List<int> bytes;

  int get size => bytes.length;
  String? get mime => notaryMimeByExtension[name.contains('.') ? name.split('.').last.toLowerCase() : ''];
}

/// "12 KB" / "1.4 MB".
String formatFileSize(int bytes) =>
    bytes >= 1024 * 1024 ? '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB' : '${(bytes / 1024).ceil().clamp(1, 1024)} KB';

/// Local checks run before any request. Returns the problem in plain words, or null when fine.
String? validateNotaryUpload({NotaryFile? file, required String title, String? note}) {
  if (file == null) return 'Choose a file first.';
  if (file.mime == null) return 'Only PDF, JPG or PNG files are allowed.';
  if (file.size == 0) return 'That file is empty.';
  if (file.size > notaryMaxBytes) return 'That file is larger than 5 MB.';
  final t = title.trim().length;
  if (t < 3 || t > 100) return 'The title must be 3 to 100 characters.';
  if ((note?.trim().length ?? 0) > 300) return 'The note can be at most 300 characters.';
  return null;
}
