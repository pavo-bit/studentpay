import 'package:flutter/material.dart';

import '../../../../app/auth_scope.dart';
import '../../../../app/theme/app_colors.dart';
import '../../../../app/theme/app_text_styles.dart';
import '../../../../core/data/repository_provider.dart';
import '../../../../core/widgets/app_card.dart';
import '../../../../core/widgets/buttons.dart';
import '../../../../core/widgets/sheets.dart';
import '../../../../core/widgets/states.dart';
import '../../data/profile_models.dart';
import '../profile_controllers.dart';

/// AI preferences with a real master switch. When OFF, dependent
/// explanations/recommendations are disabled in the UI and [AiPrefs]
/// resolves all effective flags to false for consumers.
/// Deterministic finance, payments, history and security alerts never
/// consult these flags — they keep working regardless.
class AiSettingsPage extends StatefulWidget {
  const AiSettingsPage({super.key});

  @override
  State<AiSettingsPage> createState() => _AiSettingsPageState();
}

class _AiSettingsPageState extends State<AiSettingsPage> {
  late final DraftPrefsController<AiPrefs> _ctrl;

  @override
  void initState() {
    super.initState();
    final scope = context.getInheritedWidgetOfExactType<AuthScope>();
    final auth = scope!.notifier!;
    final repo = RepositoryProvider.prefs(sessions: auth.sessions);
    _ctrl = DraftPrefsController<AiPrefs>(
      auth: auth,
      loader: repo.loadAi,
      saver: repo.saveAi,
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
    return Scaffold(
      appBar: AppBar(
        leading: const BackButton(color: AppColors.ink),
        title: Text('AI & Agent', style: AppTextStyles.sectionTitle()),
      ),
      body: SafeArea(
        child: switch (_ctrl.status) {
          ProfileOpStatus.loading when _ctrl.draft == null =>
            const Center(child: SkeletonLoader(rows: 4)),
          ProfileOpStatus.error when _ctrl.draft == null =>
            Center(
                child: Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 32),
                  child: ErrorStateView(
                    message: _ctrl.errorMessage ??
                        'Couldn\u2019t load settings.',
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
    final d = _ctrl.draft ?? const AiPrefs();
    final saving = _ctrl.status == ProfileOpStatus.saving;
    void set(AiPrefs v) => _ctrl.update(v);

    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: 8),
          if (_ctrl.status == ProfileOpStatus.error &&
              _ctrl.draft != null) ...[
            ErrorBanner(message: _ctrl.errorMessage ?? 'Save failed.'),
            const SizedBox(height: 10),
          ],
          AppCard(
            color: d.masterEnabled
                ? AppColors.successBg
                : AppColors.background,
            padding: const EdgeInsets.all(14),
            child: Row(
              children: [
                const Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('AI Financial Agent',
                          style:
                              TextStyle(fontWeight: FontWeight.w800)),
                      Text(
                          'Master switch for AI explanations and recommendations',
                          style: TextStyle(
                              color: AppColors.secondaryText,
                              fontSize: 13)),
                    ],
                  ),
                ),
                Switch(
                    value: d.masterEnabled,
                    onChanged: saving
                        ? null
                        : (v) =>
                            set(d.copyWith(masterEnabled: v))),
              ],
            ),
          ),
          const SizedBox(height: 10),
          Opacity(
            opacity: d.masterEnabled ? 1 : 0.45,
            child: IgnorePointer(
              ignoring: !d.masterEnabled,
              child: Column(
                children: [
                  _toggle(
                      'Personalized insights',
                      'Tips based on your habits',
                      d.personalized,
                      saving
                          ? null
                          : (v) =>
                              set(d.copyWith(personalized: v))),
                  _toggle(
                      'Purchase simulations',
                      'See impact before you buy',
                      d.simulations,
                      saving
                          ? null
                          : (v) =>
                              set(d.copyWith(simulations: v))),
                  _toggle('Weekly financial review', 'Sunday AI recap',
                      d.weeklyReview, saving
                          ? null
                          : (v) =>
                              set(d.copyWith(weeklyReview: v))),
                ],
              ),
            ),
          ),
          const SizedBox(height: 4),
          Text(
            'Off? Payments, balances, history and security alerts keep working — they\u2019re deterministic, not AI.',
            style: AppTextStyles.caption(),
          ),
          const SizedBox(height: 12),
          Text('What Studentpe remembers',
              style: AppTextStyles.sectionTitle()),
          const SizedBox(height: 8),
          AppCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('• Usual mess & canteen merchants',
                    style: AppTextStyles.body()),
                Text('• Frequent split groups',
                    style: AppTextStyles.body()),
                Text('• Preferred contribution rhythm',
                    style: AppTextStyles.body()),
                const SizedBox(height: 10),
                TextButton(
                  onPressed: () =>
                      ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                              content: Text(
                                  'Memory controls live with the Agent backend (coming soon). Nothing is stored on-device by this switch.'))),
                  child: const Text('Clear remembered preferences',
                      style: TextStyle(
                          color: AppColors.primary,
                          fontWeight: FontWeight.w700)),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          PrimaryButton(
            label: 'Save',
            loading: saving,
            loadingLabel: 'Saving...',
            onPressed: (_ctrl.dirty && !saving) ? _save : null,
          ),
          const SizedBox(height: 24),
        ],
      ),
    );
  }

  Future<void> _save() async {
    final ok = await _ctrl.save();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(ok
            ? 'AI settings saved ✓'
            : (_ctrl.errorMessage ?? 'Couldn\u2019t save.'))));
  }

  Widget _toggle(String t, String s, bool v, ValueChanged<bool>? on) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: AppCard(
        padding: const EdgeInsets.all(14),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(t,
                      style:
                          const TextStyle(fontWeight: FontWeight.w700)),
                  Text(s, style: AppTextStyles.secondary()),
                ],
              ),
            ),
            Switch(value: v, onChanged: on),
          ],
        ),
      ),
    );
  }
}
