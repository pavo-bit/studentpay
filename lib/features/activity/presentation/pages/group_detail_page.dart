import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../shared/models.dart';
import '../../../shared/repositories.dart';
import '../../../../app/theme/app_colors.dart';
import '../../../../app/theme/app_text_styles.dart';
import '../../../../core/error/app_exception.dart';
import '../../../../core/finance/engines.dart';
import '../../../../core/utils/formatters.dart';
import '../../../../core/widgets/app_card.dart';
import '../../../../core/widgets/buttons.dart';
import '../../../../core/widgets/sheets.dart';
import 'split_detail_page.dart';

enum _SplitMode { equal, custom, percent }

/// Group detail: members (owner/admin-gated invites), group expenses with
/// equal/custom/percentage splits posted through the authoritative
/// `create_group_expense` RPC. All amounts validated client-side AND
/// server-side (sum must equal total); failures surface honestly.
class GroupDetailPage extends StatefulWidget {
  final ExpenseGroup group;
  final SplitRepository splitRepo;
  final List<SplitExpense> initialExpenses;
  final String? ownUserId;

  const GroupDetailPage({
    super.key,
    required this.group,
    required this.splitRepo,
    this.initialExpenses = const [],
    this.ownUserId,
  });

  @override
  State<GroupDetailPage> createState() => _GroupDetailPageState();
}

class _GroupDetailPageState extends State<GroupDetailPage> {
  List<GroupMember> _members = const [];
  List<SplitExpense> _expenses = [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _expenses = List.of(widget.initialExpenses);
    _reload();
  }

  Future<void> _reload() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final members =
          await widget.splitRepo.fetchMembers(widget.group.id);
      final all = await widget.splitRepo.fetchAll();
      if (!mounted) return;
      setState(() {
        _members = members;
        _expenses =
            all.where((s) => s.groupId == widget.group.id).toList();
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      final mapped = e is AppException ? e : AppException.fromSupabase(e);
      setState(() {
        _loading = false;
        _error = mapped.message;
      });
    }
  }

  String _label(String userId) {
    if (widget.ownUserId != null && userId == widget.ownUserId) {
      return 'You';
    }
    return 'Member ${userId.length >= 4 ? userId.substring(0, 4) : userId}';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        leading: const BackButton(color: AppColors.ink),
        title: Text(widget.group.name,
            style: AppTextStyles.sectionTitle()),
      ),
      body: SafeArea(
        child: _loading
            ? const Center(child: CircularProgressIndicator())
            : _error != null && _members.isEmpty && _expenses.isEmpty
                ? Center(
                    child: Padding(
                      padding:
                          const EdgeInsets.symmetric(horizontal: 32),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(_error!,
                              textAlign: TextAlign.center,
                              style: AppTextStyles.secondary()),
                          const SizedBox(height: 12),
                          ElevatedButton(
                            onPressed: _reload,
                            child: const Text('Retry'),
                          ),
                        ],
                      ),
                    ),
                  )
                : SingleChildScrollView(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 20),
                    child: Column(
                      crossAxisAlignment:
                          CrossAxisAlignment.stretch,
                      children: [
                        const SizedBox(height: 8),
                        Row(
                          mainAxisAlignment:
                              MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                                'Members (${_members.length})',
                                style:
                                    AppTextStyles.sectionTitle()),
                            TextButton.icon(
                              onPressed: _addMember,
                              icon: const Icon(Icons.person_add_rounded,
                                  size: 18),
                              label: const Text('Invite'),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        if (_members.isEmpty)
                          Text('No members listed.',
                              style: AppTextStyles.secondary())
                        else
                          ..._members.map((m) => Padding(
                                padding: const EdgeInsets.only(
                                    bottom: 8),
                                child: AppCard(
                                  padding:
                                      const EdgeInsets.all(12),
                                  child: Row(
                                    children: [
                                      CircleAvatar(
                                        radius: 16,
                                        backgroundColor:
                                            AppColors.primarySoft,
                                        child: Text(
                                            _label(m.userId)[0],
                                            style: const TextStyle(
                                                fontWeight:
                                                    FontWeight.w800,
                                                color:
                                                    AppColors.primary)),
                                      ),
                                      const SizedBox(width: 10),
                                      Expanded(
                                          child: Text(
                                              _label(m.userId),
                                              style: const TextStyle(
                                                  fontWeight:
                                                      FontWeight
                                                          .w700))),
                                      Text(m.role,
                                          style:
                                              AppTextStyles.caption()),
                                    ],
                                  ),
                                ),
                              )),
                        const SizedBox(height: 12),
                        Row(
                          mainAxisAlignment:
                              MainAxisAlignment.spaceBetween,
                          children: [
                            Text('Expenses',
                                style:
                                    AppTextStyles.sectionTitle()),
                            TextButton.icon(
                              onPressed: _members.isEmpty
                                  ? null
                                  : _newExpense,
                              icon: const Icon(Icons.add_rounded,
                                  size: 18),
                              label: const Text('New expense'),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        if (_expenses.isEmpty)
                          Text('No expenses yet.',
                              style: AppTextStyles.secondary())
                        else
                          ..._expenses.map((s) => Padding(
                                padding: const EdgeInsets.only(
                                    bottom: 8),
                                child: AppCard(
                                  onTap: () =>
                                      Navigator.of(context).push(
                                    MaterialPageRoute(
                                        builder: (_) =>
                                            SplitDetailPage(
                                                split: s)),
                                  ),
                                  child: Row(
                                    mainAxisAlignment:
                                        MainAxisAlignment
                                            .spaceBetween,
                                    children: [
                                      Expanded(
                                          child: Text(s.title,
                                              style: const TextStyle(
                                                  fontWeight:
                                                      FontWeight
                                                          .w700))),
                                      Text(inr(s.total),
                                          style: const TextStyle(
                                              fontWeight:
                                                  FontWeight.w800)),
                                    ],
                                  ),
                                ),
                              )),
                        const SizedBox(height: 24),
                      ],
                    ),
                  ),
      ),
    );
  }

  Future<void> _addMember() async {
    final ctrl = TextEditingController();
    final userId = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Invite member'),
        content: TextField(
          controller: ctrl,
          decoration: const InputDecoration(
            labelText: 'Member user ID',
            hintText: 'Paste their Studentpe user ID',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () =>
                Navigator.of(ctx).pop(ctrl.text.trim()),
            child: const Text('Invite'),
          ),
        ],
      ),
    );
    final id = userId?.trim() ?? '';
    ctrl.dispose();
    if (id.isEmpty || !mounted) return;
    try {
      await widget.splitRepo
          .addMember(groupId: widget.group.id, userId: id);
      await _reload();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Member added ✓')));
    } catch (e) {
      if (!mounted) return;
      final mapped = e is AppException ? e : AppException.fromSupabase(e);
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(mapped.message)));
    }
  }

  Future<void> _newExpense() {
    return showAppSheet(
      context,
      _ExpenseSheet(
        members: _members,
        labelFor: _label,
        onSubmit: ({
          required String description,
          required double total,
          required List<Map<String, dynamic>> splits,
        }) async {
          final key =
              'gex_${DateTime.now().millisecondsSinceEpoch}_${total.toStringAsFixed(0)}';
          await widget.splitRepo.createGroupExpense(
            groupId: widget.group.id,
            totalAmount: total,
            description: description,
            splits: splits,
            idempotencyKey: key,
          );
          await _reload();
        },
      ),
    );
  }
}

/// Expense composer: total + description + equal/custom/percentage shares.
/// Client-side sum validation mirrors the RPC; the server re-validates.
class _ExpenseSheet extends StatefulWidget {
  final List<GroupMember> members;
  final String Function(String userId) labelFor;
  final Future<void> Function({
    required String description,
    required double total,
    required List<Map<String, dynamic>> splits,
  }) onSubmit;

  const _ExpenseSheet({
    required this.members,
    required this.labelFor,
    required this.onSubmit,
  });

  @override
  State<_ExpenseSheet> createState() => _ExpenseSheetState();
}

class _ExpenseSheetState extends State<_ExpenseSheet> {
  final _desc = TextEditingController();
  final _total = TextEditingController(text: '300');
  _SplitMode _mode = _SplitMode.equal;
  late final Map<String, TextEditingController> _inputs;
  bool _saving = false;
  String? _formError;

  @override
  void initState() {
    super.initState();
    _inputs = {
      for (final m in widget.members)
        m.userId: TextEditingController(),
    };
  }

  @override
  void dispose() {
    _desc.dispose();
    _total.dispose();
    for (final c in _inputs.values) {
      c.dispose();
    }
    super.dispose();
  }

  double get _totalAmt =>
      double.tryParse(_total.text.replaceAll(RegExp(r'[^0-9.]'), '')) ??
      0;

  /// Resolved per-member shares or null with [_formError] set.
  List<double>? _shares() {
    final n = widget.members.length;
    final total = _totalAmt;
    if (total <= 0) {
      _formError = 'Enter a total above ₹0.';
      return null;
    }
    try {
      switch (_mode) {
        case _SplitMode.equal:
          return SplitEngine.equalShares(total, n);
        case _SplitMode.custom:
          final amounts = [
            for (final m in widget.members)
              double.tryParse(_inputs[m.userId]!.text
                      .replaceAll(RegExp(r'[^0-9.]'), '')) ??
                  -1,
          ];
          return SplitEngine.customShares(total, amounts);
        case _SplitMode.percent:
          final percents = [
            for (final m in widget.members)
              double.tryParse(_inputs[m.userId]!.text
                      .replaceAll(RegExp(r'[^0-9.]'), '')) ??
                  -1,
          ];
          return SplitEngine.percentShares(total, percents);
      }
    } on ArgumentError catch (e) {
      _formError = e.message;
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final preview = _sharesPreview();
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SheetHandle(),
        const SizedBox(height: 12),
        Text('New expense',
            textAlign: TextAlign.center,
            style: AppTextStyles.sectionTitle()),
        const SizedBox(height: 12),
        TextField(
          controller: _desc,
          maxLength: 80,
          decoration:
              const InputDecoration(labelText: 'Description'),
          onChanged: (_) => setState(() {}),
        ),
        TextField(
          controller: _total,
          keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          decoration: const InputDecoration(
              labelText: 'Total amount', prefixText: '₹ '),
          onChanged: (_) => setState(() => _formError = null),
        ),
        const SizedBox(height: 12),
        SegmentedButton<_SplitMode>(
          segments: const [
            ButtonSegment(
                value: _SplitMode.equal, label: Text('Equal')),
            ButtonSegment(
                value: _SplitMode.custom, label: Text('Custom')),
            ButtonSegment(
                value: _SplitMode.percent, label: Text('%')),
          ],
          selected: {_mode},
          onSelectionChanged: (s) => setState(() {
            _mode = s.first;
            _formError = null;
          }),
        ),
        const SizedBox(height: 12),
        ...widget.members.map((m) {
          final share = preview?[m.userId];
          return Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Row(
              children: [
                Expanded(
                    child: Text(widget.labelFor(m.userId),
                        style: const TextStyle(
                            fontWeight: FontWeight.w600))),
                if (_mode == _SplitMode.equal)
                  Text(share == null ? '—' : inr(share),
                      style:
                          const TextStyle(fontWeight: FontWeight.w700))
                else
                  SizedBox(
                    width: 110,
                    child: TextField(
                      controller: _inputs[m.userId],
                      keyboardType: TextInputType.number,
                      inputFormatters: [
                        FilteringTextInputFormatter.digitsOnly
                      ],
                      decoration: InputDecoration(
                        labelText:
                            _mode == _SplitMode.percent ? '%' : '₹',
                      ),
                      onChanged: (_) =>
                          setState(() => _formError = null),
                    ),
                  ),
              ],
            ),
          );
        }),
        if (_formError != null) ...[
          const SizedBox(height: 4),
          Text(_formError!,
              textAlign: TextAlign.center,
              style: const TextStyle(
                  color: AppColors.critical,
                  fontWeight: FontWeight.w600)),
        ],
        const SizedBox(height: 12),
        PrimaryButton(
          label: _saving ? 'Saving...' : 'Create expense',
          onPressed: _saving ? null : _submit,
        ),
      ],
    );
  }

  Map<String, double>? _sharesPreview() {
    if (_mode != _SplitMode.equal) return null;
    final shares = _shares();
    if (shares == null) return null;
    return {
      for (var i = 0; i < widget.members.length; i++)
        widget.members[i].userId: shares[i],
    };
  }

  Future<void> _submit() async {
    final desc = _desc.text.trim();
    if (desc.isEmpty) {
      setState(() => _formError = 'Add a short description.');
      return;
    }
    setState(() {
      _formError = null;
      _saving = true;
    });
    final shares = _shares();
    if (shares == null) {
      setState(() => _saving = false);
      return;
    }
    final splits = [
      for (var i = 0; i < widget.members.length; i++)
        {'user_id': widget.members[i].userId, 'share': shares[i]},
    ];
    try {
      await widget.onSubmit(
        description: desc,
        total: _totalAmt,
        splits: splits,
      );
      if (!mounted) return;
      Navigator.of(context).pop();
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Expense created ✓')));
    } catch (e) {
      if (!mounted) return;
      final mapped = e is AppException ? e : AppException.fromSupabase(e);
      setState(() {
        _formError = mapped.message;
        _saving = false;
      });
    }
  }
}
