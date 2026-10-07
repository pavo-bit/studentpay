import 'package:flutter/material.dart';

import '../../../../app/auth_scope.dart';
import '../../../../app/theme/app_colors.dart';
import '../../../../app/theme/app_text_styles.dart';
import '../../../../core/data/repository_provider.dart';
import '../../../../core/utils/validators.dart';
import '../../../../core/widgets/buttons.dart';
import '../../../../core/widgets/sheets.dart';
import '../../../../core/widgets/states.dart';
import '../profile_controllers.dart';
import '../widgets/profile_widgets.dart';

/// Editable student facts + read-only verification block.
/// Verification status is system-controlled and has no edit affordance.
class StudentInformationPage extends StatefulWidget {
  const StudentInformationPage({super.key});

  @override
  State<StudentInformationPage> createState() =>
      _StudentInformationPageState();
}

class _StudentInformationPageState
    extends State<StudentInformationPage> {
  late final ProfileController _ctrl;
  final _college = TextEditingController();
  final _course = TextEditingController();
  String _year = '1st Year';
  String _living = 'Hostel';
  bool _seeded = false;
  bool _attempted = false;

  static const years = [
    '1st Year', '2nd Year', '3rd Year', '4th Year', 'Other'
  ];
  static const livingOptions = [
    'Hostel', 'PG', 'With family', 'Rented accommodation', 'Other'
  ];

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
    final p = _ctrl.data?.profile;
    if (!_seeded && p != null && p.college.isNotEmpty) {
      _college.text = p.college;
      _course.text = p.course;
      if (years.contains(p.academicYear)) _year = p.academicYear;
      if (livingOptions.contains(p.livingSituation)) {
        _living = p.livingSituation;
      }
      _seeded = true;
    }
    setState(() {});
  }

  @override
  void dispose() {
    _ctrl.removeListener(_refresh);
    _ctrl.dispose();
    _college.dispose();
    _course.dispose();
    super.dispose();
  }

  bool get _dirty {
    final p = _ctrl.data?.profile;
    return _college.text.trim() != (p?.college ?? '') ||
        _course.text.trim() != (p?.course ?? '') ||
        _year != (p?.academicYear ?? '1st Year') ||
        _living != (p?.livingSituation ?? 'Hostel');
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        leading: const BackButton(color: AppColors.ink),
        title: Text('Student Information',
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
    final saving = _ctrl.isSaving;
    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: 8),
          if (_ctrl.status == ProfileOpStatus.error &&
              _ctrl.data != null) ...[
            ErrorBanner(message: _ctrl.errorMessage ?? 'Save failed.'),
            const SizedBox(height: 10),
          ],
          TextField(
            controller: _college,
            enabled: !saving,
            maxLength: 100,
            textCapitalization: TextCapitalization.words,
            decoration: InputDecoration(
              labelText: 'College / University',
              errorText: _attempted
                  ? validateRequired(
                      _college.text, 'your college / university')
                  : null,
            ),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _course,
            enabled: !saving,
            maxLength: 60,
            decoration: InputDecoration(
              labelText: 'Course',
              errorText: _attempted
                  ? validateRequired(_course.text, 'your course')
                  : null,
            ),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 16),
          Text('Academic year', style: AppTextStyles.cardTitle()),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: years
                .map((y) => ChoiceChip(
                      label: Text(y),
                      selected: _year == y,
                      selectedColor: AppColors.primarySoft,
                      onSelected: saving
                          ? null
                          : (_) => setState(() => _year = y),
                    ))
                .toList(),
          ),
          const SizedBox(height: 16),
          Text('Residence', style: AppTextStyles.cardTitle()),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: livingOptions
                .map((l) => ChoiceChip(
                      label: Text(l),
                      selected: _living == l,
                      selectedColor: AppColors.primarySoft,
                      onSelected: saving
                          ? null
                          : (_) => setState(() => _living = l),
                    ))
                .toList(),
          ),
          const SizedBox(height: 16),
          const SystemBlock(
            icon: Icons.verified_rounded,
            title: 'Student Verification — Verified ✓',
            body:
                'Your student verification status is controlled by Studentpe and cannot be manually edited.',
          ),
          const SizedBox(height: 16),
          PrimaryButton(
            label: 'Save',
            loading: saving,
            loadingLabel: 'Saving...',
            onPressed: (!saving && _dirty) ? _save : null,
          ),
          const SizedBox(height: 24),
        ],
      ),
    );
  }

  Future<void> _save() async {
    setState(() => _attempted = true);
    if (validateRequired(_college.text, 'college') != null ||
        validateRequired(_course.text, 'course') != null) {
      return;
    }
    final ok = await _ctrl.saveStudentInfo(
      college: _college.text,
      course: _course.text,
      year: _year,
      living: _living,
    );
    if (!mounted) return;
    if (ok) {
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Student info updated ✓')));
      Navigator.of(context).pop();
    } else {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content:
              Text(_ctrl.errorMessage ?? 'Couldn\u2019t save.')));
    }
  }
}
