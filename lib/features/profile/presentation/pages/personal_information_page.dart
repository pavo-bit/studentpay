import 'package:flutter/material.dart';

import '../../../../app/auth_scope.dart';
import '../../../../app/theme/app_colors.dart';
import '../../../../app/theme/app_text_styles.dart';
import '../../../../core/data/repository_provider.dart';
import '../../../../core/widgets/buttons.dart';
import '../../../../core/widgets/sheets.dart';
import '../../../../core/widgets/states.dart';
import '../profile_controllers.dart';
import '../widgets/profile_widgets.dart';

/// Name (editable) + photo (repo-backed) + locked identity rows.
/// Phone/email are authentication identity: displayed locked, never
/// edited here. A "change number" entry explains verification is required.
class PersonalInformationPage extends StatefulWidget {
  const PersonalInformationPage({super.key});

  @override
  State<PersonalInformationPage> createState() =>
      _PersonalInformationPageState();
}

class _PersonalInformationPageState
    extends State<PersonalInformationPage> {
  late final ProfileController _ctrl;
  final _name = TextEditingController();
  String? _pendingPhoto;
  bool _seeded = false;
  bool _attempted = false;

  @override
  void initState() {
    super.initState();
    final scope = context.getInheritedWidgetOfExactType<AuthScope>();
    final auth = scope!.notifier!;
    _ctrl = ProfileController(
      auth: auth,
      repo: RepositoryProvider.profile(sessions: auth.sessions),
    );
    _ctrl.addListener(_refresh);
    _ctrl.load();
  }

  void _refresh() {
    if (!mounted) return;
    final current = _ctrl.data?.profile.fullName ?? '';
    if (!_seeded && current.isNotEmpty) {
      _name.text = current;
      _seeded = true;
    }
    // Keep a user-typed name while loading finishes.
    if (_seeded && _ctrl.status == ProfileOpStatus.loading) return;
    setState(() {});
  }

  @override
  void dispose() {
    _ctrl.removeListener(_refresh);
    _ctrl.dispose();
    _name.dispose();
    super.dispose();
  }

  String? get _nameError {
    final v = _name.text.trim();
    if (v.isEmpty) return 'Enter your full name';
    if (v.length > 80) return 'Keep it under 80 characters';
    return null;
  }

  bool get _dirty =>
      _name.text.trim() != (_ctrl.data?.profile.fullName ?? '') ||
      _pendingPhoto != null;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        leading: const BackButton(color: AppColors.ink),
        title: Text('Personal Information',
            style: AppTextStyles.sectionTitle()),
      ),
      body: SafeArea(
        child: switch (_ctrl.status) {
          ProfileOpStatus.loading when _ctrl.data == null =>
            const Center(child: SkeletonLoader(rows: 4)),
          ProfileOpStatus.error when _ctrl.data == null =>
            Center(
                child: Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 32),
                  child: ErrorStateView(
                    message: _ctrl.errorMessage ??
                        'Unable to load your profile.',
                    onRetry: _ctrl.load,
                  ),
                ),
              ),
          _ => _form(),
        },
      ),
    );
  }

  Widget _form() {
    final d = _ctrl.data;
    final saving = _ctrl.isSaving;
    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: 8),
          Center(
            child: Stack(
              children: [
                ProfileAvatar(
                  ref: _pendingPhoto ?? d?.avatarRef,
                  name: _name.text.isNotEmpty
                      ? _name.text
                      : (d?.profile.fullName ?? ''),
                  radius: 44,
                ),
                Positioned(
                  bottom: 0,
                  right: 0,
                  child: GestureDetector(
                    onTap: saving ? null : _photoOptions,
                    child: Container(
                      padding: const EdgeInsets.all(8),
                      decoration: const BoxDecoration(
                          color: AppColors.primary,
                          shape: BoxShape.circle),
                      child: const Icon(Icons.camera_alt_rounded,
                          size: 16, color: Colors.white),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 4),
          Center(
              child: Text(
                  _pendingPhoto != null
                      ? 'New photo selected — save to upload'
                      : '',
                  style: AppTextStyles.caption())),
          const SizedBox(height: 16),
          if (_ctrl.status == ProfileOpStatus.error &&
              _ctrl.data != null) ...[
            ErrorBanner(message: _ctrl.errorMessage ?? 'Save failed.'),
            const SizedBox(height: 10),
          ],
          TextField(
            controller: _name,
            enabled: !saving,
            textCapitalization: TextCapitalization.words,
            maxLength: 80,
            decoration: InputDecoration(
              labelText: 'Full name',
              errorText:
                  _attempted ? _nameError : null,
            ),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 12),
          LockedRow(
            icon: Icons.phone_outlined,
            label: 'Verified phone',
            value: d?.maskedPhone ?? '',
            changeLabel: 'Change number',
            onChange: _changeNumberInfo,
          ),
          LockedRow(
            icon: Icons.email_outlined,
            label: 'Email',
            value: d?.email?.isNotEmpty == true
                ? d!.email!
                : 'Not added',
          ),
          const SizedBox(height: 16),
          PrimaryButton(
            label: 'Save',
            loading: saving,
            loadingLabel: 'Saving...',
            onPressed:
                (!saving && _dirty && _nameError == null)
                    ? _save
                    : null,
          ),
          const SizedBox(height: 24),
        ],
      ),
    );
  }

  Future<void> _save() async {
    setState(() => _attempted = true);
    if (_nameError != null) return;
    final photo = _pendingPhoto;
    final nameDirty =
        _name.text.trim() != (_ctrl.data?.profile.fullName ?? '');
    if (nameDirty) {
      final nameOk = await _ctrl.saveName(_name.text);
      if (!mounted) return;
      if (!nameOk) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(
                _ctrl.errorMessage ?? 'Couldn\u2019t save.')));
        return;
      }
    }
    if (photo != null) {
      final ok = await _ctrl.uploadAvatar(photo);
      if (!mounted) return;
      if (ok) {
        setState(() => _pendingPhoto = null);
      } else {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(
                _ctrl.errorMessage ?? 'Photo upload failed.')));
        return;
      }
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Profile updated ✓')));
    Navigator.of(context).pop();
  }

  Future<void> _photoOptions() async {
    final hasPhoto = (_pendingPhoto ?? _ctrl.data?.avatarRef) != null;
    await showAppSheet(
      context,
      Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SheetHandle(),
          const SizedBox(height: 12),
          Text('Profile photo',
              textAlign: TextAlign.center,
              style: AppTextStyles.sectionTitle()),
          const SizedBox(height: 12),
          PrimaryButton(
            label: 'Choose photo',
            onPressed: () async {
              Navigator.of(context).pop();
              final path = await _ctrl.pickAvatar();
              if (path != null && mounted) {
                setState(() => _pendingPhoto = path);
              }
            },
          ),
          if (hasPhoto) ...[
            const SizedBox(height: 10),
            SecondaryButton(
              label: 'Remove photo',
              onPressed: () async {
                Navigator.of(context).pop();
                setState(() => _pendingPhoto = null);
                await _ctrl.removeAvatar();
              },
            ),
          ],
        ],
      ),
    );
  }

  void _changeNumberInfo() {
    showAppSheet(
      context,
      Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SheetHandle(),
          const SizedBox(height: 12),
          Text('Change phone number',
              textAlign: TextAlign.center,
              style: AppTextStyles.sectionTitle()),
          const SizedBox(height: 8),
          Text(
            'Your phone number is your sign-in identity. Changing it requires a fresh OTP verification, which isn\u2019t available in this version yet. Your current number stays verified.',
            textAlign: TextAlign.center,
            style: AppTextStyles.body(),
          ),
          const SizedBox(height: 16),
          PrimaryButton(
            label: 'Got it',
            onPressed: () => Navigator.of(context).pop(),
          ),
        ],
      ),
    );
  }
}
