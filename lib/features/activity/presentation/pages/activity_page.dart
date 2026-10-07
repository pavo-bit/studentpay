import 'package:flutter/material.dart';
import '../../../shared/models.dart';
import '../../../shared/repositories.dart';
import '../../../../core/data/repository_provider.dart';
import '../../../../core/error/app_exception.dart';
import '../../../../app/theme/app_colors.dart';
import '../../../../app/theme/app_text_styles.dart';
import '../../../../core/utils/formatters.dart';
import '../../../../core/finance/finance_engine.dart';
import '../../../../core/widgets/app_card.dart';
import '../../../payments/domain/payment_failure.dart';
import '../../../payments/domain/payment_models.dart';
import '../../../payments/presentation/widgets/payment_widgets.dart';
import '../activity_filter.dart';
import 'debt_detail_page.dart';
import 'group_detail_page.dart';
import 'monthly_summary_page.dart';
import 'receipt_split_page.dart';
import 'split_detail_page.dart';
import 'transaction_detail_page.dart';
import '../../../../core/widgets/sheets.dart';

enum ActivityTab { transactions, splits, debts }

enum SplitTab { pending, completed }

class ActivityPage extends StatefulWidget {
  final ActivityTab initialTab;

  /// Fresh engine-backed transactions (e.g. payments just made) shown
  /// above repository data so Pay → Activity stays synchronized.
  final List<ActivityTxn> extraTxns;

  /// Failed payment attempts (history only — never ledger transactions).
  /// Rendered in a distinct FAILED section, never as successful activity.
  final List<PaymentAttempt> failedAttempts;

  /// Repository overrides (tests / explicit demo). Defaults resolve through
  /// [RepositoryProvider] so Supabase mode reads the authoritative backend
  /// (`transactions.fetchTimeline`) instead of demo fixtures.
  final TransactionRepository txnRepo;
  final SplitRepository splitRepo;
  final DebtRepository debtRepo;

  const ActivityPage({
    super.key,
    this.initialTab = ActivityTab.transactions,
    this.extraTxns = const [],
    this.failedAttempts = const [],
    TransactionRepository? txnRepo,
    SplitRepository? splitRepo,
    DebtRepository? debtRepo,
  })  : txnRepo = txnRepo ?? const MockTransactionRepository(),
        splitRepo = splitRepo ?? const MockSplitRepository(),
        debtRepo = debtRepo ?? const MockDebtRepository();

  @override
  State<ActivityPage> createState() => _ActivityPageState();
}

class _ActivityPageState extends State<ActivityPage> {
  late ActivityTab _tab;
  SplitTab _splitTab = SplitTab.pending;
  String _category = 'All';
  String _query = '';
  bool _searching = false;
  ActivityFilter _filter = const ActivityFilter();
  final _searchCtrl = TextEditingController();

  // Effective repositories: widget overrides win (tests / explicit demo);
  // otherwise Supabase mode reads the authoritative backend while demo mode
  // keeps the in-memory mocks. Never mixes the two within one mode.
  late final TransactionRepository _txnRepo;
  late final SplitRepository _splitRepo;
  late final DebtRepository _debtRepo;

  bool _backendLoading = false;
  bool _loadingMore = false;
  String? _backendError;
  List<ActivityTxn> _backendTxns = const [];
  List<SplitExpense> _backendSplits = const [];
  List<DebtEntry> _backendDebts = const [];
  List<ExpenseGroup> _backendGroups = const [];
  double? _backendMonthSpent;

  /// Page size for server timeline reads. Category/search narrow the
  /// query; date and money-direction filters apply client-side over the
  /// loaded pages (documented: deep history needs Load more first).
  static const int _pageSize = 50;
  int _txnOffset = 0;
  bool _txnHasMore = true;

  @override
  void initState() {
    super.initState();
    _tab = widget.initialTab;
    if (RepositoryProvider.useSupabase &&
        widget.txnRepo is MockTransactionRepository &&
        widget.splitRepo is MockSplitRepository &&
        widget.debtRepo is MockDebtRepository) {
      _txnRepo = RepositoryProvider.transactions();
      _splitRepo = RepositoryProvider.splits();
      _debtRepo = RepositoryProvider.debts();
      _loadBackend();
    } else {
      _txnRepo = widget.txnRepo;
      _splitRepo = widget.splitRepo;
      _debtRepo = widget.debtRepo;
    }
  }

  /// Authoritative backend fetch: Supabase → repositories → Activity.
  /// Failures surface as an explicit retryable state — never fake data,
  /// never a false "synced" message. Transactions load in pages;
  /// splits/debts/groups are small enough to load whole.
  Future<void> _loadBackend({bool reset = false}) async {
    if (reset) {
      _txnOffset = 0;
      _txnHasMore = true;
      _backendTxns = const [];
    }
    setState(() {
      _backendLoading = true;
      _backendError = null;
    });
    try {
      final txns = await _txnRepo.fetchTimeline(
        category: _category == 'All' ? null : _category,
        query: _query.isEmpty ? null : _query,
        limit: _pageSize,
        offset: _txnOffset,
      );
      final splits = await _splitRepo.fetchAll();
      final debts = await _debtRepo.fetchAll();
      List<ExpenseGroup> groups = const [];
      try {
        groups = await _splitRepo.fetchGroups();
      } catch (_) {
        groups = const [];
      }
      double? month;
      try {
        month = await _txnRepo.fetchMonthSpent();
      } catch (_) {
        month = null;
      }
      if (!mounted) return;
      setState(() {
        _backendTxns = [..._backendTxns, ...txns];
        _txnOffset = _backendTxns.length;
        _txnHasMore = txns.length >= _pageSize;
        _backendSplits = splits;
        _backendDebts = debts;
        _backendGroups = groups;
        _backendMonthSpent = month;
        _backendLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      final mapped = e is AppException ? e : AppException.fromSupabase(e);
      setState(() {
        _backendLoading = false;
        _backendError = mapped.message;
      });
    }
  }

  Future<void> _loadMore() async {
    if (_loadingMore || !_txnHasMore || _backendLoading) return;
    _loadingMore = true;
    try {
      await _loadBackend();
    } finally {
      if (mounted) setState(() => _loadingMore = false);
    }
  }

  /// Reloads page zero after a search/filter change in backend mode.
  void _resetAndReload() {
    if (_isBackendMode) {
      _loadBackend(reset: true);
    } else {
      setState(() {});
    }
  }

  bool get _isBackendMode =>
      RepositoryProvider.useSupabase &&
      widget.txnRepo is MockTransactionRepository &&
      widget.splitRepo is MockSplitRepository &&
      widget.debtRepo is MockDebtRepository;

  static const categories = [
    'All',
    'Food',
    'Transport',
    'Shopping',
    'Education',
    'Utilities',
    'Other',
  ];

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  List<ActivityTxn> get _filtered {
    final eng = FinanceScope.maybeOf(context);
    final seen = <String>{};
    final base = <ActivityTxn>[
      ...widget.extraTxns,
      ...(eng?.freshTxns ?? const <ActivityTxn>[]),
      ..._backendTxns,
      ..._txnRepo.timeline(),
    ];
    // One authoritative state per mode: dedupe backend rows vs local
    // fixtures by stable reference/id so retries never double-render.
    var list = base.where((t) {
      final key = t.reference.isNotEmpty ? t.reference : '${t.title}|${t.timeLabel}|${t.amount}';
      return seen.add(key);
    }).toList();
    if (_category != 'All') {
      list = list
          .where((t) =>
              t.category == _category ||
              (_category == 'Other' &&
                  !categories.contains(t.category)))
          .toList();
    }
    if (_query.isNotEmpty) {
      final q = _query.toLowerCase();
      list = list
          .where((t) =>
              t.title.toLowerCase().contains(q) ||
              t.category.toLowerCase().contains(q) ||
              inr(t.amount.abs()).contains(q))
          .toList();
    }
    final f = _filter;
    if (f.date != DatePreset.all) {
      final groups = {
        DatePreset.today: {'Today'},
        DatePreset.week: {'Today', 'Yesterday'},
        DatePreset.month: {'Today', 'Yesterday'},
      }[f.date]!;
      list = list.where((t) => groups.contains(t.dayGroup)).toList();
    }
    if (f.categories.isNotEmpty) {
      list = list.where((t) => f.categories.contains(t.category)).toList();
    }
    if (f.moneyInOnly != null) {
      list = list.where((t) => t.isCredit == f.moneyInOnly).toList();
    }
    return list;
  }

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.of(context).size.width;
    final hPad = width < 360 ? 14.0 : 20.0;
    final engine = FinanceScope.maybeOf(context);
    final content = SafeArea(
      child: SingleChildScrollView(
        padding: EdgeInsets.symmetric(horizontal: hPad),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SizedBox(height: 8),
            // Header with functional search
            Row(
              children: [
                Expanded(
                  child: _searching
                      ? TextField(
                          controller: _searchCtrl,
                          autofocus: true,
                          decoration: InputDecoration(
                            hintText: 'Search transactions...',
                            prefixIcon: const Icon(Icons.search_rounded),
                            suffixIcon: IconButton(
                              icon: const Icon(Icons.close_rounded),
                              onPressed: () => setState(() {
                                _searching = false;
                                _query = '';
                                _searchCtrl.clear();
                                if (_isBackendMode) _loadBackend(reset: true);
                              }),
                            ),
                          ),
                          onChanged: (v) {
                            _query = v.trim();
                            _resetAndReload();
                          },
                        )
                      : Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('Activity',
                                style: AppTextStyles.pageTitle()),
                            Text(
                                'Track, understand and manage your money.',
                                style: AppTextStyles.secondary()),
                          ],
                        ),
                ),
                if (!_searching) ...[
                  IconButton(
                    icon: const Icon(Icons.search_rounded,
                        color: AppColors.ink),
                    tooltip: 'Search',
                    onPressed: () =>
                        setState(() => _searching = true),
                  ),
                  IconButton(
                    icon: Icon(
                      _filter.isActive
                          ? Icons.filter_alt_rounded
                          : Icons.filter_alt_outlined,
                      color: _filter.isActive
                          ? AppColors.primary
                          : AppColors.ink,
                    ),
                    tooltip: 'Filter',
                    onPressed: () async {
                      final next = await showFilterSheet(
                          context, _filter);
                      if (next != null && mounted) {
                        _filter = next;
                        _resetAndReload();
                      }
                    },
                  ),
                ],
              ],
            ),
            const SizedBox(height: 14),
            _segmented(),
            const SizedBox(height: 14),
            AnimatedSwitcher(
              duration: const Duration(milliseconds: 220),
              child: switch (_tab) {
                ActivityTab.transactions => _transactions(),
                ActivityTab.splits => _splits(),
                ActivityTab.debts => _debts(),
              },
            ),
            const SizedBox(height: 16),
          ],
        ),
      ),
    );
    if (engine == null) return content;
    return ListenableBuilder(
        listenable: engine, builder: (context, _) => content);
  }

  Widget _segmented() {
    Widget seg(ActivityTab t, String label) {
      final sel = _tab == t;
      return Expanded(
        child: GestureDetector(
          onTap: () => setState(() => _tab = t),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            padding: const EdgeInsets.symmetric(vertical: 12),
            decoration: BoxDecoration(
              color: sel ? AppColors.primary : Colors.transparent,
              borderRadius: BorderRadius.circular(14),
            ),
            child: Text(label,
                textAlign: TextAlign.center,
                style: TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 13,
                    color: sel
                        ? Colors.white
                        : AppColors.secondaryText)),
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AppColors.divider),
      ),
      child: Row(
        children: [
          seg(ActivityTab.transactions, 'Transactions'),
          seg(ActivityTab.splits, 'Splits'),
          seg(ActivityTab.debts, 'Debts'),
        ],
      ),
    );
  }

  // ---------------- Transactions ----------------

  Widget _transactions() {
    final list = _filtered;
    return Column(
      key: const ValueKey('txns'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: 40,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: categories.length,
            separatorBuilder: (a, b) => const SizedBox(width: 8),
            itemBuilder: (_, i) {
              final c = categories[i];
              final sel = _category == c;
              return FilterChip(
                label: Text(c),
                selected: sel,
                onSelected: (_) {
                  _category = c;
                  _resetAndReload();
                },
                selectedColor: AppColors.primarySoft,
                backgroundColor: Colors.white,
                side: BorderSide(
                    color:
                        sel ? AppColors.primary : AppColors.divider),
                labelStyle: TextStyle(
                    color: sel
                        ? AppColors.primaryDark
                        : AppColors.secondaryText,
                    fontWeight: FontWeight.w600,
                    fontSize: 12),
              );
            },
          ),
        ),
        const SizedBox(height: 12),
        if (list.isEmpty)
          const AppCard(
            child: Column(
              children: [
                Icon(Icons.receipt_long_rounded,
                    size: 40, color: AppColors.caption),
                SizedBox(height: 8),
                Text('No transactions yet',
                    style: TextStyle(fontWeight: FontWeight.w700)),
                SizedBox(height: 4),
                Text(
                    'Your payments and received money will appear here.',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                        color: AppColors.secondaryText, fontSize: 13)),
              ],
            ),
          )
        else
          ..._grouped(list),
        if (_isBackendMode && _txnHasMore && list.isNotEmpty) ...[
          const SizedBox(height: 4),
          Center(
            child: _loadingMore || _backendLoading
                ? const Padding(
                    padding: EdgeInsets.symmetric(vertical: 12),
                    child: SizedBox(
                      width: 22,
                      height: 22,
                      child: CircularProgressIndicator(strokeWidth: 2.5),
                    ),
                  )
                : TextButton(
                    onPressed: _loadMore,
                    child: const Text('Load more'),
                  ),
          ),
        ],
        if (widget.failedAttempts.isNotEmpty) ...[
          const SizedBox(height: 12),
          _failedSection(),
        ],
        const SizedBox(height: 12),
        _monthSummary(list),
      ],
    );
  }

  /// Failed attempts: history only, visually FAILED, never ledger rows.
  Widget _failedSection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Failed attempts', style: AppTextStyles.sectionTitle()),
        const SizedBox(height: 4),
        Text('Not deducted · history only',
            style: AppTextStyles.secondary()),
        const SizedBox(height: 8),
        AppCard(
          padding:
              const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
          child: Column(
            children: widget.failedAttempts
                .map((a) => FailedPaymentAttemptTile(
                      amount: a.amount,
                      recipient: a.recipient,
                      failureTitle: a.failureCode != null
                          ? PaymentFailureMapper.forCode(a.failureCode!)
                              .title
                          : 'Payment failed',
                    ))
                .toList(),
          ),
        ),
      ],
    );
  }

  List<Widget> _grouped(List<ActivityTxn> list) {
    final groups = <String, List<ActivityTxn>>{};
    for (final t in list) {
      groups.putIfAbsent(t.dayGroup, () => []).add(t);
    }
    final out = <Widget>[];
    for (final entry in groups.entries) {
      final dayTotal = entry.value.fold<double>(
          0, (s, t) => s + (t.isCredit ? t.amount : t.amount));
      out.add(Padding(
        padding: const EdgeInsets.only(top: 8, bottom: 4),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(entry.key.toUpperCase(),
                style: AppTextStyles.caption()),
            Text(
                '${dayTotal < 0 ? '−' : '+'} ${inr(dayTotal.abs())}',
                style: AppTextStyles.caption()),
          ],
        ),
      ));
      out.add(AppCard(
        padding:
            const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
        child: Column(
          children: entry.value.map(_txnTile).toList(),
        ),
      ));
    }
    return out;
  }

  Widget _txnTile(ActivityTxn t) {
    return InkWell(
      onTap: () => _openDetail(t),
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Row(
          children: [
            CircleAvatar(
              radius: 21,
              backgroundColor: AppColors.primarySoft,
              child: Text(
                  t.title.isNotEmpty ? t.title[0] : '?',
                  style: const TextStyle(
                      color: AppColors.primary,
                      fontWeight: FontWeight.w800)),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(t.title,
                      style: const TextStyle(
                          fontWeight: FontWeight.w700, fontSize: 14)),
                  Text(t.subtitle, style: AppTextStyles.caption()),
                ],
              ),
            ),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  '${t.isCredit ? '+' : '−'} ${inr(t.amount.abs())}',
                  style: TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 14,
                      color: t.isCredit
                          ? AppColors.success
                          : AppColors.ink),
                ),
                if (t.status != 'completed')
                  Container(
                    margin: const EdgeInsets.only(top: 4),
                    padding: const EdgeInsets.symmetric(
                        horizontal: 8, vertical: 2),
                    decoration: BoxDecoration(
                      color: t.status == 'pending'
                          ? AppColors.warningBg
                          : AppColors.criticalBg,
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Text(
                      t.status.toUpperCase(),
                      style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w800,
                          color: t.status == 'pending'
                              ? AppColors.warning
                              : AppColors.critical),
                    ),
                  )
                else
                  const Icon(Icons.chevron_right_rounded,
                      size: 18, color: AppColors.caption),
              ],
            ),
          ],
        ),
      ),
    );
  }

  void _openDetail(ActivityTxn t) {
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => TransactionDetailPage(txn: t)),
    );
  }

  Widget _monthSummary([List<ActivityTxn>? txns]) {
    final spent = _backendMonthSpent ?? _txnRepo.monthSpent();
    return AppCard(
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute(
            builder: (_) => MonthlySummaryPage(
                transactions: txns ?? const [])),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('This Month', style: AppTextStyles.cardTitle()),
          const SizedBox(height: 4),
          if (_backendLoading)
            const Text('Syncing…',
                style: TextStyle(
                    color: AppColors.secondaryText, fontSize: 13)),
          if (_backendError != null)
            Row(
              children: [
                Expanded(
                  child: Text(_backendError!,
                      style: const TextStyle(
                          color: AppColors.critical, fontSize: 13)),
                ),
                TextButton(
                  onPressed: _loadBackend,
                  child: const Text('Retry'),
                ),
              ],
            ),
          Text(inr(spent),
              style: AppTextStyles.moneyMedium()),
          Text('Total Spent', style: AppTextStyles.secondary()),
          const SizedBox(height: 8),
          // Lightweight glance visualization (no chart lib)
          Row(
            children: [0.7, 0.45, 0.9, 0.55, 0.75, 0.4, 0.65]
                .map((h) => Expanded(
                      child: Container(
                        height: 52 * h + 12,
                        margin: const EdgeInsets.symmetric(horizontal: 3),
                        decoration: BoxDecoration(
                          color: AppColors.primarySoft,
                          borderRadius: BorderRadius.circular(6),
                        ),
                      ),
                    ))
                .toList(),
          ),
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.symmetric(
                horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: AppColors.successBg,
              borderRadius: BorderRadius.circular(20),
            ),
            child: const Text('↓ 12% vs last month',
                style: TextStyle(
                    color: AppColors.success,
                    fontWeight: FontWeight.w700,
                    fontSize: 12)),
          ),
        ],
      ),
    );
  }

  // ---------------- Splits ----------------

  Widget _splits() {
    final local = _splitRepo.all();
    final all = _backendSplits.isNotEmpty ? _backendSplits : local;
    final splits = _splitTab == SplitTab.pending
        ? all.where((s) => s.pendingCount > 0).toList()
        : all.where((s) => s.pendingCount == 0).toList();
    // Header totals are derived from the same list below — never
    // hardcoded. Empty state shows zeros, honestly.
    final paid =
        all.fold<double>(0, (s, e) => s + e.paidByYou);
    final share =
        all.fold<double>(0, (s, e) => s + e.yourShare);
    final settle = all
        .where((s) => s.pendingCount > 0)
        .fold<double>(0, (s, e) => s + e.toSettle);
    return Column(
      key: const ValueKey('splits'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppCard(
          color: const Color(0xFF1E1B4B),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceAround,
            children: [
              _SplitStat(label: 'You paid', value: inr(paid)),
              _SplitStat(label: 'Your share', value: inr(share)),
              _SplitStat(label: 'To settle', value: inr(settle)),
            ],
          ),
        ),
        const SizedBox(height: 10),
        _groupsSection(),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: SegmentedControl<SplitTab>(
                options: const [
                  (SplitTab.pending, 'Pending'),
                  (SplitTab.completed, 'Completed'),
                ],
                value: _splitTab,
                onChanged: (v) => setState(() => _splitTab = v),
              ),
            ),
            const SizedBox(width: 10),
            IconButton.filledTonal(
              tooltip: 'Split receipt',
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute(
                    builder: (_) => const ReceiptSplitPage()),
              ),
              icon: const Icon(Icons.receipt_long_rounded),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Text('Shared Expenses',
            style: AppTextStyles.sectionTitle()),
        const SizedBox(height: 8),
        if (splits.isEmpty)
          AppCard(
            child: Text(
              _splitTab == SplitTab.pending
                  ? 'Nothing pending — you are all settled.'
                  : 'No completed splits yet.',
              textAlign: TextAlign.center,
              style: AppTextStyles.secondary()),
          )
        else
          ...splits.map(_splitCard),
      ],
    );
  }

  Widget _splitCard(SplitExpense s) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: AppCard(
        onTap: () => _openSplitDetail(s),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(s.title, style: AppTextStyles.cardTitle()),
                Text(inr(s.total),
                    style:
                        const TextStyle(fontWeight: FontWeight.w800)),
              ],
            ),
            const SizedBox(height: 4),
            Text(
                'You paid ${inr(s.paidByYou)} · Your share ${inr(s.yourShare)}',
                style: AppTextStyles.secondary()),
            const SizedBox(height: 8),
            ...s.participants
                .where((p) => p.name != 'You')
                .map((p) => Padding(
                      padding:
                          const EdgeInsets.symmetric(vertical: 3),
                      child: Row(
                        children: [
                          CircleAvatar(
                            radius: 14,
                            backgroundColor:
                                AppColors.primarySoft,
                            child: Text(p.name[0],
                                style: const TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w800,
                                    color: AppColors.primary)),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                              child: Text(
                                  '${p.name} owes you ${inr(p.share)}',
                                  style: const TextStyle(
                                      fontSize: 13))),
                          Text(p.settled ? 'Paid ✓' : 'Pending',
                              style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: p.settled
                                      ? AppColors.success
                                      : AppColors.warning)),
                        ],
                      ),
                    )),
            const SizedBox(height: 10),
            SizedBox(
              height: 44,
              child: OutlinedButton(
                onPressed: () => _openSplitDetail(s),
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppColors.primary,
                  side:
                      const BorderSide(color: AppColors.primary),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12)),
                ),
                child: Text(
                    '${s.pendingCount} need to settle · Request Settlement',
                    style: const TextStyle(
                        fontWeight: FontWeight.w700, fontSize: 13)),
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _openSplitDetail(SplitExpense s) {
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => SplitDetailPage(split: s)),
    );
  }

  // ---------------- Groups ----------------

  /// Owner/member-scoped groups. Creation and invites require the
  /// backend (RLS + `add_group_member` RPC); demo mode explains instead
  /// of faking membership.
  Widget _groupsSection() {
    final groups = _backendGroups;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text('Groups', style: AppTextStyles.sectionTitle()),
            TextButton.icon(
              onPressed: _newGroup,
              icon: const Icon(Icons.add_rounded, size: 18),
              label: const Text('New group'),
            ),
          ],
        ),
        if (groups.isEmpty)
          Text(
            _isBackendMode
                ? 'No groups yet — create one to split expenses.'
                : 'Groups sync when you’re connected.',
            style: AppTextStyles.secondary(),
          )
        else
          ...groups.map((g) => Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: AppCard(
                  padding: const EdgeInsets.all(14),
                  onTap: () => _openGroupDetail(g),
                  child: Row(
                    children: [
                      const CircleAvatar(
                        backgroundColor: AppColors.primarySoft,
                        child: Icon(Icons.group_rounded,
                            color: AppColors.primary, size: 20),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment:
                              CrossAxisAlignment.start,
                          children: [
                            Text(g.name,
                                style: const TextStyle(
                                    fontWeight: FontWeight.w700)),
                            if (g.description?.isNotEmpty == true)
                              Text(g.description!,
                                  style: AppTextStyles.secondary()),
                          ],
                        ),
                      ),
                      const Icon(Icons.chevron_right_rounded,
                          color: AppColors.caption),
                    ],
                  ),
                ),
              )),
      ],
    );
  }

  Future<void> _newGroup() async {
    if (!_isBackendMode) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text(
              'Groups need a connection — reconnect to create one.')));
      return;
    }
    final nameCtrl = TextEditingController();
    final descCtrl = TextEditingController();
    final created = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('New group'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: nameCtrl,
              maxLength: 80,
              decoration: const InputDecoration(
                  labelText: 'Group name', hintText: 'e.g. Mess Group'),
            ),
            TextField(
              controller: descCtrl,
              maxLength: 120,
              decoration: const InputDecoration(
                  labelText: 'Description (optional)'),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Create'),
          ),
        ],
      ),
    );
    if (created != true || !mounted) return;
    final name = nameCtrl.text;
    final desc =
        descCtrl.text.trim().isEmpty ? null : descCtrl.text.trim();
    nameCtrl.dispose();
    descCtrl.dispose();
    try {
      await _splitRepo.createGroup(name: name, description: desc);
      await _loadBackend();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Group created ✓')));
    } catch (e) {
      if (!mounted) return;
      final mapped = e is AppException ? e : AppException.fromSupabase(e);
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(mapped.message)));
    }
  }

  void _openGroupDetail(ExpenseGroup g) {
    final ownId = _isBackendMode
        ? RepositoryProvider.auth().currentUserId
        : null;
    Navigator.of(context)
        .push(
      MaterialPageRoute(
        builder: (_) => GroupDetailPage(
          group: g,
          splitRepo: _splitRepo,
          initialExpenses: _backendSplits
              .where((s) => s.groupId == g.id)
              .toList(),
          ownUserId: ownId,
        ),
      ),
    )
        .then((_) {
      if (_isBackendMode) _loadBackend();
    });
  }

  // ---------------- Debts ----------------

  Widget _debts() {
    final local = _debtRepo.all();
    final debts = _backendDebts.isNotEmpty ? _backendDebts : local;
    final owedToYou = _backendDebts.isNotEmpty
        ? _backendDebts
            .where((d) => d.owedToYou)
            .fold<double>(0, (s, d) => s + d.amount)
        : _debtRepo.owedToYou();
    final youOwe = _backendDebts.isNotEmpty
        ? _backendDebts
            .where((d) => !d.owedToYou)
            .fold<double>(0, (s, d) => s + d.amount)
        : _debtRepo.youOwe();
    if (debts.isEmpty) {
      return const AppCard(
        key: ValueKey('debts-empty'),
        child: Column(
          children: [
            Icon(Icons.check_circle_outline_rounded,
                size: 40, color: AppColors.success),
            SizedBox(height: 8),
            Text('You\'re all settled',
                style: TextStyle(fontWeight: FontWeight.w700)),
            SizedBox(height: 4),
            Text('No pending money is owed.',
                style: TextStyle(
                    color: AppColors.secondaryText, fontSize: 13)),
          ],
        ),
      );
    }
    final owedToMe = debts.where((d) => d.owedToYou).toList();
    final iOwe = debts.where((d) => !d.owedToYou).toList();
    return Column(
      key: const ValueKey('debts'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: AppCard(
                color: AppColors.successBg,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('YOU ARE OWED',
                        style: AppTextStyles.caption()),
                    Text(inr(owedToYou),
                        style: AppTextStyles.moneyMedium(
                            color: AppColors.success)),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: AppCard(
                color: AppColors.criticalBg,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('YOU OWE',
                        style: AppTextStyles.caption()),
                    Text(inr(youOwe),
                        style: AppTextStyles.moneyMedium(
                            color: AppColors.critical)),
                  ],
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Text('Money owed to you',
            style: AppTextStyles.sectionTitle()),
        const SizedBox(height: 8),
        ...owedToMe.map((d) => _debtTile(d, 'Request')),
        const SizedBox(height: 12),
        Text('Money you owe',
            style: AppTextStyles.sectionTitle()),
        const SizedBox(height: 8),
        ...iOwe.map((d) => _debtTile(d, 'Settle')),
      ],
    );
  }

  Widget _debtTile(DebtEntry d, String action) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: AppCard(
        padding: const EdgeInsets.all(14),
        child: Row(
          children: [
            CircleAvatar(
              radius: 20,
              backgroundColor: AppColors.primarySoft,
              child: Text(d.person[0],
                  style: const TextStyle(
                      color: AppColors.primary,
                      fontWeight: FontWeight.w800)),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(d.person,
                      style:
                          const TextStyle(fontWeight: FontWeight.w700)),
                  Text(
                      d.owedToYou
                          ? 'Owes you ${inr(d.amount)}'
                          : 'You owe ${inr(d.amount)}',
                      style: AppTextStyles.secondary()),
                ],
              ),
            ),
            SizedBox(
              height: 38,
              child: ElevatedButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute(
                      builder: (_) => DebtDetailPage(debt: d)),
                ),
                style: ElevatedButton.styleFrom(
                  backgroundColor: d.owedToYou
                      ? AppColors.primary
                      : AppColors.success,
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10)),
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                ),
                child: Text(action,
                    style: const TextStyle(fontSize: 13)),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SplitStat extends StatelessWidget {
  final String label;
  final String value;
  const _SplitStat({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Text(label,
            style:
                const TextStyle(color: Colors.white60, fontSize: 12)),
        const SizedBox(height: 2),
        Text(value,
            style: const TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.w800,
                fontSize: 16)),
      ],
    );
  }
}
