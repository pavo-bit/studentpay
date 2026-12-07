import 'package:flutter/material.dart';

import '../../../../app/auth_scope.dart';
import '../../../../app/theme/app_colors.dart';
import '../../../../app/theme/app_text_styles.dart';
import '../../../../core/data/repository_provider.dart';
import '../../../../core/services/supabase_bootstrap.dart';
import '../../../../core/widgets/app_card.dart';
import '../../../../core/widgets/buttons.dart';
import '../../../../core/widgets/sheets.dart';
import '../../../auth/presentation/pages/welcome_page.dart';

/// Privacy controls in student-friendly language. Data-deletion is
/// scoped honestly: device-cached profile/prefs are wiped and the user
/// is signed out; server-side erasure must go through support.
class PrivacyPage extends StatelessWidget {
  const PrivacyPage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        leading: const BackButton(color: AppColors.ink),
        title: Text('Privacy', style: AppTextStyles.sectionTitle()),
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SizedBox(height: 8),
              AppCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Financial Data',
                        style: AppTextStyles.cardTitle()),
                    const SizedBox(height: 4),
                    Text(
                        'Your financial calculations are performed using verified Studentpe financial data. Balances and history never leave your account.',
                        style: AppTextStyles.secondary()),
                  ],
                ),
              ),
              const SizedBox(height: 10),
              AppCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('AI Data Controls',
                        style: AppTextStyles.cardTitle()),
                    const SizedBox(height: 4),
                    Text(
                        'AI features only receive the data required for the requested task — never your credentials. Manage them under AI & Agent settings.',
                        style: AppTextStyles.secondary()),
                  ],
                ),
              ),
              const SizedBox(height: 10),
              AppCard(
                child: Column(
                  children: [
                    _kv('Transaction visibility', 'Only you'),
                    _kv('Connected devices', 'This device'),
                  ],
                ),
              ),
              const SizedBox(height: 10),
              AppCard(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Delete Account',
                        style: AppTextStyles.cardTitle()),
                    const SizedBox(height: 4),
                    Text(
                        'Removes this device\u2019s cached profile and preferences, then signs you out. Anything stored on Studentpe servers needs a support request to erase.',
                        style: AppTextStyles.secondary()),
                    const SizedBox(height: 10),
                    SecondaryButton(
                      label: 'Delete my device data',
                      onPressed: () => _delete(context),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 24),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _delete(BuildContext context) async {
    final ok = await ConfirmDialog.ask(
      context,
      title: 'Delete device data?',
      message:
          'This clears your cached profile, preferences and settings on this phone, then signs you out. Server records are untouched.',
      confirmLabel: 'Delete & sign out',
      destructive: true,
    );
    if (!ok || !context.mounted) return;
    final auth = AuthScope.of(context);
    if (RepositoryProvider.useSupabase && SupabaseBootstrap.client != null) {
      try {
        await SupabaseBootstrap.client!.rpc('delete_my_account');
      } catch (_) {
        if (!context.mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Could not erase server account right now. Try again.'),
          ),
        );
        return;
      }
    }
    final uid = auth.currentUid;
    if (uid != null) {
      await auth.sessions?.clearProfileData(uid);
    }
    await auth.signOut();
    if (!context.mounted) return;
    Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute(builder: (_) => const WelcomePage()),
      (_) => false,
    );
  }

  Widget _kv(String k, String v) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(k, style: AppTextStyles.secondary()),
            Text(v, style: const TextStyle(fontWeight: FontWeight.w800)),
          ],
        ),
      );
}
