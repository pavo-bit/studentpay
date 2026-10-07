import 'package:flutter/material.dart';
import '../../../shared/models.dart';
import '../../../shared/repositories.dart';
import '../../../../app/auth_scope.dart';
import '../../../../app/theme/app_colors.dart';
import '../../../../app/theme/app_text_styles.dart';
import '../../../../app/theme/studentpe_logo.dart';
import '../../../../core/finance/finance_engine.dart';
import '../../../../core/sync/finance_session.dart';
import '../../../../core/widgets/app_card.dart';
import '../../../activity/presentation/pages/activity_page.dart';
import '../../../activity/presentation/pages/transaction_detail_page.dart';
import '../../../payments/presentation/pages/add_money_page.dart';
import '../../../payments/presentation/pages/request_money_page.dart';
import '../../../payments/presentation/pages/send_money_page.dart';
import '../../../profile/presentation/pages/app_profile_page.dart';
import '../widgets/home_widgets.dart';
import 'alert_detail_page.dart';
import 'balance_details_page.dart';
import 'runway_page.dart';
import 'safe_spend_page.dart';
import 'wellness_page.dart';

/// Home — financial command center. All numbers come from [FinanceEngine]
/// (or the injected mock repos when no scope is present, e.g. tests);
/// every card navigates to its detail destination.
class HomePage extends StatelessWidget {
  final FinancialRepository financialRepo;
  final TransactionRepository txnRepo;
  final ValueChanged<int>? onQuickAction;
  const HomePage({
    super.key,
    FinancialRepository? financialRepo,
    TransactionRepository? txnRepo,
    this.onQuickAction,
  })  : financialRepo = financialRepo ?? const MockFinancialRepository(),
        txnRepo = txnRepo ?? const MockTransactionRepository();

  @override
  Widget build(BuildContext context) {
    final engine = FinanceScope.maybeOf(context);
    final fallbackTxns = txnRepo is MockTransactionRepository
        ? (txnRepo as MockTransactionRepository).recent()
        : const MockTransactionRepository().recent();
    if (engine == null) {
      return _body(
        context,
        financialRepo is MockFinancialRepository
            ? (financialRepo as MockFinancialRepository).snapshot()
            : const MockFinancialRepository().snapshot(),
        fallbackTxns.map((t) => ActivityTile(txn: t)).toList(),
      );
    }
    return ListenableBuilder(
      listenable: engine,
      builder: (context, _) => _body(
        context,
        engine.snapshot,
        [
          ...engine.freshTxns.map((t) => _liveTile(context, t)),
          ...fallbackTxns.map((t) => ActivityTile(txn: t)),
        ],
      ),
    );
  }

  /// Engine-backed rows open full transaction details; repository mock
  /// rows render statically until Supabase supplies live records.
  Widget _liveTile(BuildContext context, ActivityTxn t) {
    return InkWell(
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => TransactionDetailPage(txn: t)),
      ),
      borderRadius: BorderRadius.circular(12),
      child: ActivityTile(
        txn: Txn(
          title: t.title,
          subtitle: t.subtitle,
          amount: t.amount,
          avatarLabel: t.title.isNotEmpty ? t.title[0] : '?',
          isCredit: t.isCredit,
        ),
      ),
    );
  }

  Widget _body(BuildContext context, FinancialSnapshot snap,
      List<Widget> recent) {
    final auth = AuthScope.maybeOf(context);
    final name = (auth?.displayName.isNotEmpty == true)
        ? auth!.displayName
        : 'Mayuresh';
    final width = MediaQuery.of(context).size.width;
    final hPad = width < 360 ? 14.0 : 20.0;

    return SafeArea(
      child: SingleChildScrollView(
        padding: EdgeInsets.symmetric(horizontal: hPad),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SizedBox(height: 8),
            // Header — subtle Studentpe brand mark; financial state stays primary.
            Row(
              children: [
                const StudentpeMark(size: 30),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('${_greeting()}, $name 👋',
                          style: AppTextStyles.sectionTitle()),
                      Text(FinanceScope.maybeOf(context)?.moodMessage ??
                          'Make smart choices today.',
                          style: AppTextStyles.secondary()),
                    ],
                  ),
                ),
                GestureDetector(
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute(
                        builder: (_) => const AppProfilePage()),
                  ),
                  child: CircleAvatar(
                    radius: 22,
                    backgroundColor: AppColors.primarySoft,
                    child: Text(
                        name.isNotEmpty ? name[0].toUpperCase() : 'M',
                        style: const TextStyle(
                            color: AppColors.primary,
                            fontWeight: FontWeight.w800)),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            const _SyncRibbon(),
            BalanceCard(
              snap: snap,
              onAddMoney: () => Navigator.of(context).push(
                MaterialPageRoute(
                    builder: (_) => const AddMoneyPage()),
              ),
              onViewDetails: () => Navigator.of(context).push(
                MaterialPageRoute(
                    builder: (_) => const BalanceDetailsPage()),
              ),
            ),
            const SizedBox(height: 16),
            QuickActionsRow(onTap: (label) => _quick(context, label)),
            const SizedBox(height: 16),
            SafeSpendCard(
              snap: snap,
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute(
                    builder: (_) => const SafeSpendPage()),
              ),
            ),
            const SizedBox(height: 12),
            RunOutCard(
              snap: snap,
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute(
                    builder: (_) => const RunwayPage()),
              ),
            ),
            const SizedBox(height: 12),
            WarningCard(
              snap: snap,
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute(
                    builder: (_) => const AlertDetailPage()),
              ),
            ),
            const SizedBox(height: 12),
            WellnessCard(
              snap: snap,
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute(
                    builder: (_) => const WellnessPage()),
              ),
            ),
            const SizedBox(height: 16),
            SectionHeader(
              title: 'Recent Activity',
              actionLabel: 'See All →',
              onAction: () => onQuickAction?.call(2),
            ),
            AppCard(
              padding: const EdgeInsets.symmetric(
                  horizontal: 16, vertical: 8),
              child: Column(children: recent),
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  void _quick(BuildContext context, String label) {
    switch (label) {
      case 'Pay':
      case 'Scan':
        onQuickAction?.call(1);
      case 'Send':
        Navigator.of(context).push(
            MaterialPageRoute(builder: (_) => const SendMoneyPage()));
      case 'Request':
        Navigator.of(context).push(MaterialPageRoute(
            builder: (_) => const RequestMoneyPage()));
      case 'Split':
        Navigator.of(context).push(MaterialPageRoute(
            builder: (_) =>
                const ActivityPage(initialTab: ActivityTab.splits)));
    }
  }

  String _greeting() {
    final h = DateTime.now().hour;
    if (h < 12) return 'Good morning';
    if (h < 17) return 'Good afternoon';
    return 'Good evening';
  }
}

/// Honest freshness indicator: cached numbers stay visible but labelled,
/// with one-tap refresh. Absent when the session is freshly synced.
class _SyncRibbon extends StatelessWidget {
  const _SyncRibbon();

  @override
  Widget build(BuildContext context) {
    final session = FinanceSessionScope.maybeOf(context);
    if (session == null) return const SizedBox.shrink();
    return ListenableBuilder(
      listenable: session,
      builder: (context, _) {
        if (!session.stale &&
            session.status == FinanceSessionStatus.ready) {
          return const SizedBox.shrink();
        }
        final offline =
            session.status == FinanceSessionStatus.offline;
        return Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: GestureDetector(
            onTap: () => session.sync(),
            child: Container(
              padding: const EdgeInsets.symmetric(
                  horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: AppColors.warningBg,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(
                children: [
                  const Icon(Icons.cloud_off_rounded,
                      size: 16, color: AppColors.warning),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      offline
                          ? 'You’re offline — showing saved data. Tap to retry.'
                          : 'Showing saved data — tap to refresh.',
                      style: AppTextStyles.secondary(),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
