import 'package:flutter/material.dart';

import '../../../../app/auth_scope.dart';
import '../../../../app/theme/app_colors.dart';
import '../../../../app/theme/app_text_styles.dart';
import '../../../../core/data/repository_provider.dart';
import '../../../../core/widgets/sheets.dart';
import '../../../auth/presentation/auth_controller.dart';
import '../../../auth/presentation/pages/welcome_page.dart';
import '../profile_controllers.dart';
import '../widgets/profile_widgets.dart';
import 'financial_preferences_page.dart';
import 'help_about_page.dart';
import 'notification_settings_page.dart';
import 'ai_settings_page.dart';
import 'personal_information_page.dart';
import 'privacy_page.dart';
import 'security_page.dart';
import 'student_information_page.dart';

/// Profile hub — subscreen of Home (avatar entry, back returns to Home).
/// Never in the bottom navigation. Header uses the authenticated user's
/// real data via [ProfileController]; financial truth is display-only.
class AppProfilePage extends StatefulWidget {
  const AppProfilePage({super.key});

  @override
  State<AppProfilePage> createState() => _AppProfilePageState();
}

class _AppProfilePageState extends State<AppProfilePage> {
  late final ProfileController _ctrl;

  @override
  void initState() {
    super.initState();
    // Non-subscribing read: initState must not establish dependencies.
    final scope = context.getInheritedWidgetOfExactType<AuthScope>();
    final auth = scope!.notifier!;
    _ctrl = ProfileController(
      auth: auth,
      repo: RepositoryProvider.profile(sessions: auth.sessions),
    );
    _ctrl.addListener(_refresh);
    _ctrl.load();
  }

  void _refresh() => mounted ? setState(() {}) : null;

  @override
  void dispose() {
    _ctrl.removeListener(_refresh);
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final auth = AuthScope.of(context);
    return Scaffold(
      appBar: AppBar(
        leading: const BackButton(color: AppColors.ink),
        title: Text('Profile', style: AppTextStyles.sectionTitle()),
      ),
      body: SafeArea(
        child: ListenableBuilder(
          listenable: Listenable.merge([_ctrl, auth]),
          builder: (context, _) => switch (_ctrl.status) {
            ProfileOpStatus.loading when _ctrl.data == null =>
              const Center(child: SkeletonLoader(rows: 5)),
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
            _ => _content(auth),
          },
        ),
      ),
    );
  }

  Widget _content(AuthFlowController auth) {
    final d = _ctrl.data;
    // Session truth first, repository record second, safe fallback last.
    // Never fabricated: empty data renders as 'Student'.
    final repoName = d?.profile.fullName ?? '';
    final name = auth.displayName.isNotEmpty
        ? auth.displayName
        : (repoName.isNotEmpty ? repoName : 'Student');
    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: 8),
          Center(
            child: ProfileAvatar(
                ref: d?.avatarRef, name: name, radius: 40),
          ),
          const SizedBox(height: 10),
          Text(name,
              textAlign: TextAlign.center,
              style: AppTextStyles.sectionTitle()),
          Text(
            d?.maskedPhone.isNotEmpty == true
                ? 'Studentpe ID · ${d!.maskedPhone}'
                : 'Studentpe member',
            textAlign: TextAlign.center,
            style: AppTextStyles.secondary(),
          ),
          const SizedBox(height: 16),
          const SectionLabel('Profile'),
          PrefRow(
            icon: Icons.person_outline_rounded,
            label: 'Personal Information',
            value: name,
            onTap: () => _push(const PersonalInformationPage()),
          ),
          PrefRow(
            icon: Icons.school_outlined,
            label: 'Student Information',
            value: d?.profile.college.isNotEmpty == true
                ? d!.profile.college
                : null,
            onTap: () => _push(const StudentInformationPage()),
          ),
          PrefRow(
            icon: Icons.account_balance_wallet_outlined,
            label: 'Financial Preferences',
            value: 'Allowance, expenses, savings goal',
            onTap: () =>
                _push(const FinancialPreferencesPage()),
          ),
          const SectionLabel('Settings'),
          PrefRow(
            icon: Icons.notifications_outlined,
            label: 'Notifications',
            onTap: () => _push(const NotificationSettingsPage()),
          ),
          PrefRow(
            icon: Icons.smart_toy_outlined,
            label: 'AI & Agent',
            onTap: () => _push(const AiSettingsPage()),
          ),
          PrefRow(
            icon: Icons.visibility_outlined,
            label: 'Privacy',
            onTap: () => _push(const PrivacyPage()),
          ),
          PrefRow(
            icon: Icons.lock_outline_rounded,
            label: 'Security',
            onTap: () => _push(const SecurityPage()),
          ),
          PrefRow(
            icon: Icons.help_outline_rounded,
            label: 'Help & About',
            onTap: () => _push(const HelpAboutPage()),
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: () => _signOut(context, _ctrl.auth),
            icon: const Icon(Icons.logout_rounded),
            label: const Text('Sign Out'),
            style: OutlinedButton.styleFrom(
              foregroundColor: AppColors.critical,
              side: const BorderSide(color: AppColors.critical),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12)),
              padding: const EdgeInsets.symmetric(vertical: 14),
            ),
          ),
          const SizedBox(height: 24),
        ],
      ),
    );
  }

  Future<void> _push(Widget page) async {
    await Navigator.of(context)
        .push(MaterialPageRoute(builder: (_) => page));
    if (mounted) _ctrl.load(); // Refresh header after edits.
  }

  Future<void> _signOut(
      BuildContext context, AuthFlowController auth) async {
    final ok = await ConfirmDialog.ask(
      context,
      title: 'Sign out?',
      message:
          'Are you sure you want to sign out of this Studentpe account?',
      confirmLabel: 'Sign out',
      destructive: true,
    );
    if (!ok || !context.mounted) return;
    await auth.signOut();
    if (!context.mounted) return;
    Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute(builder: (_) => const WelcomePage()),
      (_) => false,
    );
  }
}
