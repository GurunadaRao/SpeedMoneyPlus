import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_text_theme.dart';
import '../../../core/ui/index.dart';
import '../../../core/widgets/async_view.dart';
import '../data/banners_repository.dart';
import '../domain/banner_models.dart';

/// Full-page editor for a home carousel banner (archive: AdminBannerEditorScreen). Opens as its own route so the form
/// never clips. Saving = create (if new) → upload the picked picture → apply the text and the live switch.
class BannerEditorScreen extends ConsumerStatefulWidget {
  const BannerEditorScreen({super.key, this.existing});

  final HomeBanner? existing;

  @override
  ConsumerState<BannerEditorScreen> createState() => _BannerEditorScreenState();
}

class _BannerEditorScreenState extends ConsumerState<BannerEditorScreen> {
  late final _title = TextEditingController(text: widget.existing?.title ?? '');
  late final _subtitle = TextEditingController(text: widget.existing?.subtitle ?? '');
  late final _badge = TextEditingController(text: widget.existing?.badgeText ?? '');
  late final _ctaLabel = TextEditingController(text: widget.existing?.ctaLabel ?? '');
  late final _order = TextEditingController(text: '${widget.existing?.order ?? 100}');
  late String? _ctaRoute = widget.existing?.ctaRoute;
  late bool _active = widget.existing?.active ?? true;

  Uint8List? _pickedBytes;
  String? _pickedMime;
  bool _saving = false;
  final _errors = <String, String>{};

  bool get _isEditing => widget.existing != null;

  @override
  void dispose() {
    for (final c in [_title, _subtitle, _badge, _ctaLabel, _order]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _pickImage() async {
    // Resized and re-compressed on the device, so a phone photo fits the server's 700 KB limit.
    final file = await ImagePicker().pickImage(source: ImageSource.gallery, maxWidth: 1600, imageQuality: 85);
    if (file == null) return;
    final bytes = await file.readAsBytes();
    if (!mounted) return;
    if (bytes.length > maxBannerImageBytes) {
      return AppToast.error(context, 'That picture is larger than 700 KB. Choose a smaller one.');
    }
    final name = file.name.toLowerCase();
    setState(() {
      _pickedBytes = bytes;
      _pickedMime = file.mimeType ?? (name.endsWith('.png') ? 'image/png' : name.endsWith('.webp') ? 'image/webp' : 'image/jpeg');
      _errors.remove('image');
    });
  }

  BannerDraft? _validDraft() {
    _errors.clear();
    final title = _title.text.trim();
    final label = _ctaLabel.text.trim();
    final order = int.tryParse(_order.text.trim());
    if (title.isEmpty) _errors['title'] = 'Banner title is required';
    if (label.isNotEmpty && _ctaRoute == null) _errors['cta'] = 'Choose where the button opens';
    if (label.isEmpty && _ctaRoute != null) _errors['cta'] = 'Enter the button text';
    if (order == null || order < 0 || order > 1000) _errors['order'] = 'Enter a number from 0 to 1000';
    if (_active && _pickedBytes == null && widget.existing?.hasImage != true) _errors['image'] = 'Upload a picture to show this banner';
    setState(() {});
    if (_errors.isNotEmpty) return null;
    return BannerDraft(
      title: title,
      subtitle: _subtitle.text.trim(),
      badgeText: _badge.text.trim().toUpperCase(),
      ctaLabel: label,
      ctaRoute: _ctaRoute,
      active: _active,
      order: order!,
    );
  }

  Future<void> _save() async {
    final draft = _validDraft();
    if (draft == null || _saving) return;
    setState(() => _saving = true);
    final repo = ref.read(bannersRepositoryProvider);
    try {
      final id = widget.existing?.bannerId ?? (await repo.create(draft.withActive(false))).bannerId;
      if (_pickedBytes != null) await repo.uploadImage(id, _pickedBytes!, contentType: _pickedMime!);
      await repo.update(id, draft);
      ref.invalidate(bannersProvider);
      if (!mounted) return;
      AppToast.success(context, _isEditing ? 'Banner updated successfully' : (draft.active ? 'New banner published' : 'Banner saved as hidden'));
      context.pop();
    } catch (e) {
      if (mounted) AppToast.error(context, errorText(e));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final repo = ref.watch(bannersRepositoryProvider);
    final existingUrl = widget.existing?.imageUrl == null ? null : repo.imageUrl(widget.existing!.imageUrl!);

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 720),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: AppCard(
            padding: const EdgeInsets.all(24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(color: Theme.of(context).colorScheme.primaryContainer, borderRadius: BorderRadius.circular(10)),
                    child: Icon(_isEditing ? LucideIcons.pencil : LucideIcons.imagePlus, size: 18, color: Theme.of(context).colorScheme.onPrimaryContainer),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(_isEditing ? 'Edit banner details' : 'Banner details',
                        style: AppFont.style(fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.textSecondary)),
                  ),
                ]),
                const SizedBox(height: 20),
                _label('Banner Picture *'),
                _ImagePreview(bytes: _pickedBytes, url: existingUrl),
                const SizedBox(height: 8),
                Wrap(spacing: 12, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
                  AppButton(
                    label: _pickedBytes != null || existingUrl != null ? 'Replace image' : 'Upload image',
                    icon: LucideIcons.cloudUpload,
                    variant: AppButtonVariant.secondary,
                    onPressed: _saving ? null : _pickImage,
                  ),
                  Text('JPG, PNG or WebP · up to 700 KB · wide 16:9 works best',
                      style: AppFont.style(fontSize: 11.5, color: AppColors.textMuted)),
                ]),
                _error('image'),
                const SizedBox(height: 14),
                _label('Banner Title *'),
                _field(_title, hint: 'e.g. Festive offer: lower rates this week', max: BannerDraft.maxTitle),
                _error('title'),
                const SizedBox(height: 14),
                _label('Banner Subtitle / Description'),
                _field(_subtitle, hint: 'e.g. Apply today and get your money within a day', maxLines: 3, max: BannerDraft.maxSubtitle),
                const SizedBox(height: 14),
                LayoutBuilder(builder: (context, c) {
                  final label = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    _label('CTA Button Text'),
                    _field(_ctaLabel, hint: 'e.g. Apply now', max: BannerDraft.maxCtaLabel),
                  ]);
                  final dest = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [_label('Button Opens'), _destination()]);
                  if (c.maxWidth < 480) return Column(children: [label, const SizedBox(height: 14), dest]);
                  return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Expanded(child: label),
                    const SizedBox(width: 12),
                    Expanded(child: dest),
                  ]);
                }),
                _error('cta'),
                const SizedBox(height: 14),
                LayoutBuilder(builder: (context, c) {
                  final badge = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    _label('Badge Pill Text (Optional)'),
                    _field(_badge, hint: 'e.g. NEW / LIMITED OFFER', max: BannerDraft.maxBadge),
                  ]);
                  final order = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    _label('Display Order'),
                    _field(_order, hint: '1 shows first', keyboard: TextInputType.number, digitsOnly: true),
                    _error('order'),
                  ]);
                  if (c.maxWidth < 480) return Column(children: [badge, const SizedBox(height: 14), order]);
                  return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Expanded(flex: 2, child: badge),
                    const SizedBox(width: 12),
                    Expanded(child: order),
                  ]);
                }),
                const SizedBox(height: 16),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  value: _active,
                                    title: Text(_active ? 'Active on Customer Home' : 'Hidden (Inactive)',
                      style: AppFont.style(fontSize: 13, fontWeight: FontWeight.w600)),
                  onChanged: _saving ? null : (v) => setState(() => _active = v),
                ),
                const SizedBox(height: 20),
                Wrap(alignment: WrapAlignment.end, spacing: 10, runSpacing: 10, children: [
                  AppButton(label: 'Cancel', variant: AppButtonVariant.secondary, onPressed: _saving ? null : () => context.pop()),
                  AppButton(
                    label: _isEditing ? 'Update Banner' : 'Publish Banner',
                    variant: AppButtonVariant.primary,
                    isLoading: _saving,
                    onPressed: _saving ? null : _save,
                  ),
                ]),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _destination() => DropdownButtonFormField<String?>(
        initialValue: _ctaRoute,
        isExpanded: true,
        items: [
          const DropdownMenuItem<String?>(value: null, child: Text('No button')),
          for (final e in bannerDestinations.entries) DropdownMenuItem<String?>(value: e.key, child: Text(e.value)),
        ],
        onChanged: _saving ? null : (v) => setState(() => _ctaRoute = v),
      );

  Widget _label(String text) => Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Text(text, style: Theme.of(context).textTheme.labelLarge),
      );

  Widget _error(String key) => _errors[key] == null
      ? const SizedBox.shrink()
      : Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text(_errors[key]!, style: Theme.of(context).textTheme.bodySmall?.copyWith(color: Theme.of(context).colorScheme.error)),
        );

  Widget _field(TextEditingController c, {required String hint, int maxLines = 1, int? max, TextInputType? keyboard, bool digitsOnly = false}) {
    return TextField(
      controller: c,
      maxLines: maxLines,
      maxLength: max,
      keyboardType: keyboard,
      enabled: !_saving,
      inputFormatters: digitsOnly ? [FilteringTextInputFormatter.digitsOnly] : null,
      decoration: InputDecoration(
        hintText: hint,
        counterText: '',
      ),
    );
  }
}

/// 16:9 preview of the picked picture, the current one, or an empty drop area.
class _ImagePreview extends StatelessWidget {
  const _ImagePreview({required this.bytes, required this.url});

  final Uint8List? bytes;
  final String? url;

  @override
  Widget build(BuildContext context) {
    final empty = Column(mainAxisAlignment: MainAxisAlignment.center, children: [
      Icon(LucideIcons.imagePlus, size: 32, color: Theme.of(context).colorScheme.onSurfaceVariant),
      const SizedBox(height: 8),
      Text('No picture yet', style: Theme.of(context).textTheme.bodySmall?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant)),
    ]);
    return AspectRatio(
      aspectRatio: 16 / 9,
      child: Container(
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.surfaceContainerLow,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
        ),
        child: bytes != null
            ? Image.memory(bytes!, fit: BoxFit.cover)
            : url != null
                ? Image.network(url!, fit: BoxFit.cover, errorBuilder: (_, _, _) => empty)
                : empty,
      ),
    );
  }
}
