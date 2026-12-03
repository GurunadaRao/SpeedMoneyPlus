import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/router/app_router.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_text_theme.dart';
import '../../../../core/widgets/app_card.dart';
import '../../../../core/widgets/app_toast.dart';
import '../../../../core/widgets/primary_pill_button.dart';
import '../../data/profile_repository.dart';

/// Profile editing screen ported from `archive/sm-customer` and wired to `PATCH /api/profile`.
class EditProfileScreen extends ConsumerStatefulWidget {
  const EditProfileScreen({super.key});

  @override
  ConsumerState<EditProfileScreen> createState() => _EditProfileScreenState();
}

class _EditProfileScreenState extends ConsumerState<EditProfileScreen> {
  final _formKey = GlobalKey<FormState>();
  final _imagePicker = ImagePicker();

  late final TextEditingController _firstNameController;
  late final TextEditingController _lastNameController;
  late final TextEditingController _emailController;
  late final TextEditingController _dobController;
  late final TextEditingController _addressController;
  late final TextEditingController _cityController;
  late final TextEditingController _stateController;
  late final TextEditingController _pincodeController;
  late final TextEditingController _businessController;
  late final TextEditingController _incomeController;

  String _gender = 'male';
  String _employmentType = 'salaried';
  String? _photoUrl;
  Uint8List? _selectedPhotoBytes;
  bool _isSaving = false;

  @override
  void initState() {
    super.initState();
    final p = ref.read(profileProvider).asData?.value;
    _firstNameController = TextEditingController(text: p?.firstName ?? '');
    _lastNameController = TextEditingController(text: p?.lastName ?? '');
    _emailController = TextEditingController(text: p?.email ?? '');
    _dobController = TextEditingController(text: p?.dob ?? '');
    _addressController = TextEditingController(text: p?.addressLine ?? '');
    _cityController = TextEditingController(text: p?.city ?? '');
    _stateController = TextEditingController(text: p?.state ?? '');
    _pincodeController = TextEditingController(text: p?.pincode ?? '');
    _businessController = TextEditingController(text: p?.businessName ?? '');
    _incomeController = TextEditingController(
      text: (p?.monthlyIncome != null && p!.monthlyIncome! > 0)
          ? p.monthlyIncome!.toStringAsFixed(0)
          : '',
    );
    _photoUrl = p?.photoUrl;
    final rawGender = (p?.gender ?? 'male').toLowerCase();
    _gender = (rawGender == 'female' || rawGender == 'other') ? rawGender : 'male';
    final rawEmp = (p?.employmentType ?? 'salaried').toLowerCase();
    _employmentType =
        (rawEmp == 'selfemployed' || rawEmp == 'self-employed' || rawEmp == 'business')
            ? 'selfEmployed'
            : 'salaried';
  }

  @override
  void dispose() {
    _firstNameController.dispose();
    _lastNameController.dispose();
    _emailController.dispose();
    _dobController.dispose();
    _addressController.dispose();
    _cityController.dispose();
    _stateController.dispose();
    _pincodeController.dispose();
    _businessController.dispose();
    _incomeController.dispose();
    super.dispose();
  }

  void _showImagePickerSheet() {
    showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      backgroundColor: AppColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Change Profile Photo',
                style: AppFont.style(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                  color: AppColors.primaryDark,
                ),
              ),
              const SizedBox(height: 12),
              if (!kIsWeb)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(LucideIcons.camera, color: AppColors.primary),
                  title: const Text('Take Photo'),
                  onTap: () {
                    Navigator.pop(ctx);
                    _pickImage(ImageSource.camera);
                  },
                ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(LucideIcons.image, color: AppColors.primary),
                title: const Text('Choose from Gallery'),
                onTap: () {
                  Navigator.pop(ctx);
                  _pickImage(ImageSource.gallery);
                },
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(LucideIcons.folderOpen, color: AppColors.primaryDark),
                title: const Text('Browse Files'),
                onTap: () {
                  Navigator.pop(ctx);
                  _pickFileFromStorage();
                },
              ),
              if (_selectedPhotoBytes != null || (_photoUrl?.isNotEmpty ?? false))
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(LucideIcons.trash2, color: AppColors.danger),
                  title: const Text('Remove Photo', style: TextStyle(color: AppColors.danger)),
                  onTap: () {
                    Navigator.pop(ctx);
                    setState(() {
                      _selectedPhotoBytes = null;
                      _photoUrl = null;
                    });
                  },
                ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _pickImage(ImageSource source) async {
    try {
      final picked = await _imagePicker.pickImage(source: source, maxWidth: 1024, imageQuality: 85);
      if (picked == null) return;
      final bytes = await picked.readAsBytes();
      if (mounted) setState(() => _selectedPhotoBytes = bytes);
    } catch (_) {
      if (mounted) AppToast.error('Could not pick image.');
    }
  }

  Future<void> _pickFileFromStorage() async {
    try {
      final files = await FilePicker.pickFiles(type: FileType.image);
      if (files.isEmpty) return;
      final bytes = await files.first.readAsBytes();
      if (mounted) {
        setState(() => _selectedPhotoBytes = bytes);
      }
    } catch (_) {
      if (mounted) AppToast.error('Could not select file.');
    }
  }

  Future<void> _saveProfile() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _isSaving = true);
    try {
      final payload = <String, dynamic>{
        'firstName': _firstNameController.text.trim(),
        'lastName': _lastNameController.text.trim(),
        'email': _emailController.text.trim(),
        if (_dobController.text.trim().isNotEmpty) 'dob': _dobController.text.trim(),
        'gender': _gender,
        'address': {
          'line1': _addressController.text.trim(),
          'city': _cityController.text.trim(),
          'state': _stateController.text.trim(),
          'pincode': _pincodeController.text.trim(),
        },
        'employment': {
          'type': _employmentType,
          'businessName': _businessController.text.trim(),
          if (double.tryParse(_incomeController.text.trim()) != null)
            'monthlyIncome': double.parse(_incomeController.text.trim()),
        },
      };
      await ref.read(profileRepositoryProvider).patchProfile(payload);
      ref.invalidate(profileProvider);
      ref.invalidate(profileEditRequestProvider);
      if (mounted) {
        AppToast.success('Profile updated successfully.');
        context.canPop() ? context.pop() : context.go(AppRoutes.profile);
      }
    } catch (_) {
      if (mounted) {
        AppToast.error('Could not save profile. Ensure edit access is approved.');
      }
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ImageProvider? avatarImage = _selectedPhotoBytes != null
        ? MemoryImage(_selectedPhotoBytes!)
        : (_photoUrl != null && _photoUrl!.isNotEmpty ? NetworkImage(_photoUrl!) : null);

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        backgroundColor: AppColors.surface,
        elevation: 0,
        leading: IconButton(
          icon: const Icon(LucideIcons.arrowLeft, color: AppColors.textPrimary),
          onPressed: () => context.canPop() ? context.pop() : context.go(AppRoutes.profile),
        ),
        title: Text(
          'Edit Profile',
          style: AppFont.style(fontSize: 16, fontWeight: FontWeight.w700, color: AppColors.textPrimary),
        ),
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: Form(
              key: _formKey,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  AppCard(
                    padding: const EdgeInsets.all(20),
                    child: Column(
                      children: [
                        GestureDetector(
                          onTap: _showImagePickerSheet,
                          child: Stack(
                            alignment: Alignment.bottomRight,
                            children: [
                              CircleAvatar(
                                radius: 42,
                                backgroundColor: AppColors.primarySubtle,
                                backgroundImage: avatarImage,
                                child: avatarImage == null
                                    ? const Icon(LucideIcons.user, size: 36, color: AppColors.primary)
                                    : null,
                              ),
                              Container(
                                padding: const EdgeInsets.all(6),
                                decoration: const BoxDecoration(
                                  color: AppColors.primary,
                                  shape: BoxShape.circle,
                                ),
                                child: const Icon(LucideIcons.camera, size: 14, color: Colors.white),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 18),
                        Row(
                          children: [
                            Expanded(
                              child: TextFormField(
                                controller: _firstNameController,
                                decoration: const InputDecoration(labelText: 'First Name'),
                                validator: (v) => (v == null || v.trim().isEmpty) ? 'Required' : null,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: TextFormField(
                                controller: _lastNameController,
                                decoration: const InputDecoration(labelText: 'Last Name'),
                                validator: (v) => (v == null || v.trim().isEmpty) ? 'Required' : null,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        TextFormField(
                          controller: _emailController,
                          keyboardType: TextInputType.emailAddress,
                          decoration: const InputDecoration(labelText: 'Email Address'),
                        ),
                        const SizedBox(height: 12),
                        TextFormField(
                          controller: _dobController,
                          decoration: const InputDecoration(labelText: 'Date of Birth (DD/MM/YYYY)'),
                        ),
                        const SizedBox(height: 12),
                        DropdownButtonFormField<String>(
                          initialValue: _gender,
                          decoration: const InputDecoration(labelText: 'Gender'),
                          items: const [
                            DropdownMenuItem(value: 'male', child: Text('Male')),
                            DropdownMenuItem(value: 'female', child: Text('Female')),
                            DropdownMenuItem(value: 'other', child: Text('Other')),
                          ],
                          onChanged: (v) => setState(() => _gender = v ?? 'male'),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  AppCard(
                    padding: const EdgeInsets.all(20),
                    child: Column(
                      children: [
                        TextFormField(
                          controller: _addressController,
                          decoration: const InputDecoration(labelText: 'Address Line'),
                        ),
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Expanded(
                              child: TextFormField(
                                controller: _cityController,
                                decoration: const InputDecoration(labelText: 'City'),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: TextFormField(
                                controller: _stateController,
                                decoration: const InputDecoration(labelText: 'State'),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        TextFormField(
                          controller: _pincodeController,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(labelText: 'Pincode'),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  AppCard(
                    padding: const EdgeInsets.all(20),
                    child: Column(
                      children: [
                        DropdownButtonFormField<String>(
                          initialValue: _employmentType,
                          decoration: const InputDecoration(labelText: 'Employment Type'),
                          items: const [
                            DropdownMenuItem(value: 'salaried', child: Text('Salaried')),
                            DropdownMenuItem(value: 'selfEmployed', child: Text('Self-Employed / Business')),
                          ],
                          onChanged: (v) => setState(() => _employmentType = v ?? 'salaried'),
                        ),
                        const SizedBox(height: 12),
                        TextFormField(
                          controller: _businessController,
                          decoration: const InputDecoration(labelText: 'Employer / Business Name'),
                        ),
                        const SizedBox(height: 12),
                        TextFormField(
                          controller: _incomeController,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(labelText: 'Monthly Income (₹)'),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 20),
                  PrimaryPillButton(
                    label: _isSaving ? 'Saving...' : 'Save Changes',
                    loading: _isSaving,
                    onPressed: _isSaving ? null : _saveProfile,
                  ),
                  const SizedBox(height: 24),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
