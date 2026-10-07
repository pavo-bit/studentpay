import 'package:flutter/material.dart';
import '../../../../app/theme/app_colors.dart';
import '../../../../app/theme/app_text_styles.dart';
import '../../../../core/finance/finance_engine.dart';
import '../../../../core/utils/formatters.dart';
import '../../../../core/widgets/app_card.dart';
import '../../../../core/widgets/buttons.dart';
import '../../../../core/widgets/sheets.dart';
import '../../../../core/widgets/states.dart';
import '../goals_controller.dart';

/// Create goal (full page): name, target, date, starting amount,
/// contribution preference → deterministic feasibility → create.
class CreateGoalPage extends StatefulWidget {
  final GoalsController controller;
  const CreateGoalPage({super.key, required this.controller});

  @override
  State<CreateGoalPage> createState() => _CreateGoalPageState();
}

class _CreateGoalPageState extends State<CreateGoalPage> {
  final _name = TextEditingController();
  final _target = TextEditingController();
  final _date = TextEditingController();
  final _start = TextEditingController(text: '0');
  String _pref = 'Weekly';
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _target.dispose();
    _date.dispose();
    _start.dispose();
    super.dispose();
  }

  double get _targetAmt => parseAmount(_target.text);
  double get _startAmt => parseAmount(_start.text);
  double get _remaining => (_targetAmt - _startAmt).clamp(0, 1e12);

  double get _perWeek {
    switch (_pref) {
      case 'Monthly':
        return _remaining / 4;
      case 'Flexible':
        return _remaining / 8;
      case 'Weekly':
      default:
        return _remaining / 8;
    }
  }

  @override
  Widget build(BuildContext context) {
    final engine = FinanceScope.maybeOf(context);
    final safeWeek = (engine?.safeToday ?? 233.0) * 7;
    final feasible = _remaining <= 0 ||
        (_targetAmt > 0 && _perWeek <= safeWeek);
    final creating = widget.controller.creating;

    return Scaffold(
      appBar: AppBar(
        leading: const BackButton(color: AppColors.ink),
        title: Text('Create Goal', style: AppTextStyles.sectionTitle()),
      ),
      body: SafeArea(
        child: creating
            ? const Center(
                child: LoadingState(message: 'Creating your goal...'))
            : SingleChildScrollView(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const SizedBox(height: 8),
                    Text('What are you saving for?',
                        style: AppTextStyles.sectionTitle()),
                    const SizedBox(height: 12),
                    if (_error != null) ...[
                      ErrorBanner(message: _error!),
                      const SizedBox(height: 10),
                    ],
                    TextField(
                      controller: _name,
                      textCapitalization: TextCapitalization.words,
                      decoration: const InputDecoration(
                          labelText: 'Goal name (e.g. New Phone)'),
                    ),
                    const SizedBox(height: 12),
                    AmountInput(
                        controller: _target,
                        label: 'Target amount',
                        onChanged: (_) => setState(() {})),
                    const SizedBox(height: 12),
                    TextField(
                      controller: _date,
                      decoration: const InputDecoration(
                          labelText:
                              'Target date (optional, e.g. Dec 31, 2026)'),
                    ),
                    const SizedBox(height: 12),
                    AmountInput(
                        controller: _start,
                        label: 'Starting amount',
                        onChanged: (_) => setState(() {})),
                    const SizedBox(height: 14),
                    Text('Contribution preference',
                        style: AppTextStyles.cardTitle()),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      children: ['Weekly', 'Monthly', 'Flexible']
                          .map((p) => ChoiceChip(
                                label: Text(p),
                                selected: _pref == p,
                                selectedColor:
                                    AppColors.primarySoft,
                                onSelected: (_) =>
                                    setState(() => _pref = p),
                              ))
                          .toList(),
                    ),
                    const SizedBox(height: 16),
                    if (_targetAmt > 0)
                      AppCard(
                        color: feasible
                            ? AppColors.successBg
                            : AppColors.warningBg,
                        child: Column(
                          crossAxisAlignment:
                              CrossAxisAlignment.start,
                          children: [
                            Text(
                                'You need approximately ${inr(_perWeek)}/week',
                                style: const TextStyle(
                                    fontWeight: FontWeight.w800,
                                    fontSize: 16)),
                            const SizedBox(height: 4),
                            Text(
                                'Current safe contribution ${inr(safeWeek)}/week',
                                style: AppTextStyles.secondary()),
                            const SizedBox(height: 6),
                            Text(
                              feasible
                                  ? '✓ Feasible at your current pace'
                                  : '⚠ Tight — consider a later date or smaller target',
                              style: TextStyle(
                                  fontWeight: FontWeight.w700,
                                  color: feasible
                                      ? AppColors.success
                                      : AppColors.warning),
                            ),
                          ],
                        ),
                      ),
                    const SizedBox(height: 16),
                    PrimaryButton(
                        label: 'Create goal', onPressed: _submit),
                    const SizedBox(height: 24),
                  ],
                ),
              ),
      ),
    );
  }

  Future<void> _submit() async {
    if (_name.text.trim().isEmpty) {
      setState(() => _error = 'Goal name is required');
      return;
    }
    if (_targetAmt <= 0) {
      setState(() => _error = 'Target amount must be greater than ₹0');
      return;
    }
    setState(() => _error = null);
    final engine = FinanceScope.maybeOf(context);
    await widget.controller.createGoal(
      name: _name.text.trim(),
      target: _targetAmt,
      dateLabel:
          _date.text.trim().isEmpty ? null : _date.text.trim(),
    );
    if (_startAmt > 0) {
      final goals = widget.controller.goals;
      if (goals.isNotEmpty) {
        widget.controller.addSavings(goals.last.id, _startAmt);
        engine?.recordGoalContribution(amount: _startAmt);
      }
    }
    if (!mounted) return;
    Navigator.of(context).pop();
    ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Goal created ✓')));
  }
}
