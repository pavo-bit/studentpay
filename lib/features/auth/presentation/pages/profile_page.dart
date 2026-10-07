import 'package:flutter/material.dart';
import '../../../shared/models.dart';
import '../../../../app/theme/app_colors.dart';
import '../../../../app/theme/app_text_styles.dart';
import '../../../../core/utils/validators.dart';
import '../../../../core/widgets/buttons.dart';
import '../auth_controller.dart';
import 'financial_setup_page.dart';

class ProfilePage extends StatefulWidget {
  final AuthFlowController controller;
  const ProfilePage({super.key, required this.controller});

  @override
  State<ProfilePage> createState() => _ProfilePageState();
}

class _ProfilePageState extends State<ProfilePage> {
  final _name = TextEditingController();
  final _college = TextEditingController();
  final _course = TextEditingController();
  String _year = '1st Year';
  String _living = 'Hostel';
  bool _saving = false;
  final _errors = <String, String?>{};

  final years = const ['1st Year', '2nd Year', '3rd Year', '4th Year', 'Other'];
  final livingOptions = const [
    'Hostel',
    'PG',
    'With family',
    'Rented accommodation',
    'Other'
  ];

  @override
  void dispose() {
    _name.dispose();
    _college.dispose();
    _course.dispose();
    super.dispose();
  }

  bool _validate() {
    _errors['name'] = validateRequired(_name.text, 'your full name');
    _errors['college'] =
        validateRequired(_college.text, 'your college / university');
    _errors['course'] = validateRequired(_course.text, 'your course');
    setState(() {});
    return _errors.values.every((e) => e == null);
  }

  Future<void> _submit() async {
    if (!_validate()) return;
    setState(() => _saving = true);
    await widget.controller.saveProfile(StudentProfile(
      fullName: _name.text.trim(),
      college: _college.text.trim(),
      course: _course.text.trim(),
      academicYear: _year,
      livingSituation: _living,
    ));
    if (!mounted) return;
    setState(() => _saving = false);
    Navigator.of(context).push(
      MaterialPageRoute(
          builder: (_) =>
              FinancialSetupPage(controller: widget.controller)),
    );
  }

  Widget _chip(String value, String group, ValueChanged<String> onPick) {
    final selected = value == group;
    return ChoiceChip(
      label: Text(value),
      selected: selected,
      selectedColor: AppColors.primarySoft,
      backgroundColor: Colors.white,
      side: BorderSide(
          color: selected ? AppColors.primary : AppColors.divider),
      labelStyle: TextStyle(
        color: selected ? AppColors.primaryDark : AppColors.secondaryText,
        fontWeight: FontWeight.w600,
        fontSize: 13,
      ),
      onSelected: (_) => onPick(value),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
          title: Text('Student Profile',
              style: AppTextStyles.sectionTitle())),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('Tell us about you',
                  style: AppTextStyles.pageTitle()),
              const SizedBox(height: 6),
              Text('This helps personalize your financial insights.',
                  style: AppTextStyles.secondary()),
              const SizedBox(height: 20),
              Center(
                child: Stack(
                  children: [
                    const CircleAvatar(
                      radius: 40,
                      backgroundColor: AppColors.primarySoft,
                      child: Icon(Icons.person_rounded,
                          size: 44, color: AppColors.primary),
                    ),
                    Positioned(
                      bottom: 0,
                      right: 0,
                      child: Container(
                        padding: const EdgeInsets.all(6),
                        decoration: const BoxDecoration(
                            color: AppColors.primary,
                            shape: BoxShape.circle),
                        child: const Icon(Icons.camera_alt_rounded,
                            size: 14, color: Colors.white),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              Center(
                  child: Text('Add photo (optional)',
                      style: AppTextStyles.caption())),
              const SizedBox(height: 20),
              TextField(
                  controller: _name,
                  textCapitalization: TextCapitalization.words,
                  decoration: InputDecoration(
                      labelText: 'Full name', errorText: _errors['name'])),
              const SizedBox(height: 12),
              TextField(
                  controller: _college,
                  textCapitalization: TextCapitalization.words,
                  decoration: InputDecoration(
                      labelText: 'College / University',
                      errorText: _errors['college'])),
              const SizedBox(height: 12),
              TextField(
                  controller: _course,
                  decoration: InputDecoration(
                      labelText: 'Course / Program',
                      errorText: _errors['course'])),
              const SizedBox(height: 16),
              Text('Academic year', style: AppTextStyles.cardTitle()),
              const SizedBox(height: 8),
              Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: years
                      .map((y) =>
                          _chip(y, _year, (v) => setState(() => _year = v)))
                      .toList()),
              const SizedBox(height: 16),
              Text('Living situation',
                  style: AppTextStyles.cardTitle()),
              const SizedBox(height: 8),
              Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: livingOptions
                      .map((l) => _chip(
                          l, _living, (v) => setState(() => _living = v)))
                      .toList()),
              const SizedBox(height: 24),
              PrimaryButton(
                label: 'Continue',
                loading: _saving,
                loadingLabel: 'Creating your student profile...',
                onPressed: _submit,
              ),
              const SizedBox(height: 24),
            ],
          ),
        ),
      ),
    );
  }
}
