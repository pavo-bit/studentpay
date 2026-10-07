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

/// Notification preferences: persisted per-uid draft → Save.
/// Security-critical rows (payment confirmations, login alerts) are
/// always on and rendered locked — they cannot be disabled.
/// Quiet hours + daily cap are the [AlertPolicy] inputs (consumed by the
/// alert pipeline, not duplicated here).
class NotificationSettingsPage extends StatefulWidget {
  const NotificationSettingsPage({super.key});

  @override
  State<NotificationSettingsPage> createState() =>
      _NotificationSettingsPageState();
}

class _NotificationSettingsPageState
    extends State<NotificationSettingsPage> {
  late final DraftPrefsController<NotificationPrefs> _ctrl;

  @override
  void initState() {
    super.initState();
    final scope = context.getInheritedWidgetOfExactType<AuthScope>();
    final auth = scope!.notifier!;
    final repo = RepositoryProvider.prefs(sessions: auth.sessions);
    _ctrl = DraftPrefsController<NotificationPrefs>(
      auth: auth,
      loader: repo.loadNotifications,
      saver: repo.saveNotifications,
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
        title:
            Text('Notifications', style: AppTextStyles.sectionTitle()),
      ),
      body: SafeArea(
        child: switch (_ctrl.status) {
          ProfileOpStatus.loading when _ctrl.draft == null =>
            const Center(child: SkeletonLoader(rows: 5)),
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
    final d = _ctrl.draft ?? const NotificationPrefs();
    final saving = _ctrl.status == ProfileOpStatus.saving;
    void set(NotificationPrefs v) => _ctrl.update(v);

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
          Text('Financial awareness',
              style: AppTextStyles.sectionTitle()),
          const SizedBox(height: 8),
          _toggle('Heavy spending alerts', 'Overspend and runway warnings',
              d.heavySpending, saving ? null : (v) => set(d.copyWith(heavySpending: v))),
          _toggle('Budget warnings', 'Approaching category limits',
              d.budgetWarnings, saving ? null : (v) => set(d.copyWith(budgetWarnings: v))),
          _toggle('Goal reminders', 'Milestones and completions',
              d.goalReminders, saving ? null : (v) => set(d.copyWith(goalReminders: v))),
          _toggle('Group expense reminders', 'Split and debt nudges',
              d.groupReminders, saving ? null : (v) => set(d.copyWith(groupReminders: v))),
          _toggle('Weekly financial review', 'Sunday money recap',
              d.weeklyReview, saving ? null : (v) => set(d.copyWith(weeklyReview: v))),
          const SizedBox(height: 12),
          Text('Security (always on)',
              style: AppTextStyles.sectionTitle()),
          const SizedBox(height: 8),
          _locked('Payment confirmations',
              'Every payment confirms before money moves'),
          _locked('Security / login alerts',
              'New sign-ins always notify'),
          const SizedBox(height: 12),
          Text('Quiet hours', style: AppTextStyles.sectionTitle()),
          const SizedBox(height: 8),
          AppCard(
            padding: const EdgeInsets.all(14),
            child: Row(
              children: [
                Expanded(
                  child: _time('From', d.quietStartMinutes, saving,
                      (m) => set(d.copyWith(quietStartMinutes: m))),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _time('To', d.quietEndMinutes, saving,
                      (m) => set(d.copyWith(quietEndMinutes: m))),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Text(
            'Alerts pause ${NotificationPrefs.fmt(d.quietStartMinutes)} — ${NotificationPrefs.fmt(d.quietEndMinutes)} and cap at ${d.dailyCap}/day.',
            style: AppTextStyles.caption(),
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
            ? 'Notification settings saved ✓'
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

  Widget _locked(String t, String s) {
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
            const Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('ON',
                    style: TextStyle(
                        color: AppColors.success,
                        fontWeight: FontWeight.w800)),
                SizedBox(width: 6),
                Icon(Icons.lock_outline_rounded,
                    size: 16, color: AppColors.caption),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _time(String label, int minutes, bool saving,
      ValueChanged<int> onPick) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: AppTextStyles.secondary()),
        const SizedBox(height: 4),
        GestureDetector(
          onTap: saving
              ? null
              : () async {
                  final picked = await showTimePicker(
                    context: context,
                    initialTime: NotificationPrefs.tod(minutes),
                  );
                  if (picked != null) {
                    onPick(NotificationPrefs.mins(picked));
                  }
                },
          child: Container(
            padding: const EdgeInsets.symmetric(
                horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              border: Border.all(color: AppColors.divider),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Text(
              NotificationPrefs.fmt(minutes),
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
        ),
      ],
    );
  }
}
