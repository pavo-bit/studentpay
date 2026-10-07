import 'package:flutter/material.dart';
import '../../../app/theme/app_colors.dart';
import '../../../app/theme/app_text_styles.dart';

/// Date-range preset for the Activity transaction filter.
enum DatePreset { all, today, week, month }

/// Immutable transaction filter value. Empty/default means "no filtering".
class ActivityFilter {
  final DatePreset date;
  final Set<String> categories;
  final bool? moneyInOnly; // null = both directions

  const ActivityFilter({
    this.date = DatePreset.all,
    this.categories = const {},
    this.moneyInOnly,
  });

  bool get isActive =>
      date != DatePreset.all ||
      categories.isNotEmpty ||
      moneyInOnly != null;

  ActivityFilter copyWith({
    DatePreset? date,
    Set<String>? categories,
    bool? Function()? moneyInOnly,
  }) =>
      ActivityFilter(
        date: date ?? this.date,
        categories: categories ?? this.categories,
        moneyInOnly:
            moneyInOnly != null ? moneyInOnly() : this.moneyInOnly,
      );
}

const _dateLabels = {
  DatePreset.all: 'All time',
  DatePreset.today: 'Today',
  DatePreset.week: 'This week',
  DatePreset.month: 'This month',
};

const _allCategories = [
  'Food',
  'Transport',
  'Shopping',
  'Education',
  'Utilities',
];

/// Opens the filter bottom sheet. Returns the new filter, or null when
/// dismissed without applying.
Future<ActivityFilter?> showFilterSheet(
    BuildContext context, ActivityFilter current) {
  return showModalBottomSheet<ActivityFilter>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => _FilterSheet(current: current),
  );
}

class _FilterSheet extends StatefulWidget {
  final ActivityFilter current;
  const _FilterSheet({required this.current});

  @override
  State<_FilterSheet> createState() => _FilterSheetState();
}

class _FilterSheetState extends State<_FilterSheet> {
  late DatePreset _date;
  late Set<String> _categories;
  late bool? _moneyInOnly;

  @override
  void initState() {
    super.initState();
    _date = widget.current.date;
    _categories = Set.of(widget.current.categories);
    _moneyInOnly = widget.current.moneyInOnly;
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(24, 12, 24, 32),
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius:
            BorderRadius.vertical(top: Radius.circular(28)),
      ),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                  child: Container(
                      width: 44,
                      height: 5,
                      decoration: BoxDecoration(
                          color: AppColors.divider,
                          borderRadius:
                              BorderRadius.circular(4)))),
              const SizedBox(height: 14),
              Text('Filter activity',
                  style: AppTextStyles.sectionTitle()),
              const SizedBox(height: 14),
              Text('Date', style: AppTextStyles.cardTitle()),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: DatePreset.values
                    .map((d) => FilterChip(
                          label: Text(_dateLabels[d]!),
                          selected: _date == d,
                          onSelected: (_) =>
                              setState(() => _date = d),
                          selectedColor: AppColors.primarySoft,
                          backgroundColor: Colors.white,
                          side: BorderSide(
                              color: _date == d
                                  ? AppColors.primary
                                  : AppColors.divider),
                          labelStyle: TextStyle(
                              color: _date == d
                                  ? AppColors.primaryDark
                                  : AppColors.secondaryText,
                              fontWeight: FontWeight.w600,
                              fontSize: 12),
                        ))
                    .toList(),
              ),
              const SizedBox(height: 14),
              Text('Categories',
                  style: AppTextStyles.cardTitle()),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: _allCategories
                    .map((c) => FilterChip(
                          label: Text(c),
                          selected: _categories.contains(c),
                          onSelected: (_) => setState(() {
                            if (!_categories.remove(c)) {
                              _categories.add(c);
                            }
                          }),
                          selectedColor: AppColors.primarySoft,
                          backgroundColor: Colors.white,
                          side: BorderSide(
                              color: _categories.contains(c)
                                  ? AppColors.primary
                                  : AppColors.divider),
                          labelStyle: TextStyle(
                              color: _categories.contains(c)
                                  ? AppColors.primaryDark
                                  : AppColors.secondaryText,
                              fontWeight: FontWeight.w600,
                              fontSize: 12),
                        ))
                    .toList(),
              ),
              const SizedBox(height: 14),
              Text('Direction',
                  style: AppTextStyles.cardTitle()),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                children: [
                  _dirChip('All', null),
                  _dirChip('Money in', true),
                  _dirChip('Money out', false),
                ],
              ),
              const SizedBox(height: 20),
              Row(
                children: [
                  Expanded(
                    child: SizedBox(
                      height: 52,
                      child: OutlinedButton(
                        onPressed: () => Navigator.of(context)
                            .pop(const ActivityFilter()),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: AppColors.primary,
                          side: const BorderSide(
                              color: AppColors.divider),
                          backgroundColor: Colors.white,
                          shape: RoundedRectangleBorder(
                              borderRadius:
                                  BorderRadius.circular(16)),
                        ),
                        child: const Text('Clear',
                            style: TextStyle(
                                fontWeight: FontWeight.w700)),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: SizedBox(
                      height: 52,
                      child: ElevatedButton(
                        onPressed: () =>
                            Navigator.of(context).pop(
                          ActivityFilter(
                            date: _date,
                            categories: _categories,
                            moneyInOnly: _moneyInOnly,
                          ),
                        ),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppColors.primary,
                          foregroundColor: Colors.white,
                          shape: RoundedRectangleBorder(
                              borderRadius:
                                  BorderRadius.circular(16)),
                        ),
                        child: const Text('Apply',
                            style: TextStyle(
                                fontWeight: FontWeight.w700)),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _dirChip(String label, bool? value) {
    final sel = _moneyInOnly == value;
    return FilterChip(
      label: Text(label),
      selected: sel,
      onSelected: (_) => setState(() => _moneyInOnly = value),
      selectedColor: AppColors.primarySoft,
      backgroundColor: Colors.white,
      side: BorderSide(
          color: sel ? AppColors.primary : AppColors.divider),
      labelStyle: TextStyle(
          color: sel
              ? AppColors.primaryDark
              : AppColors.secondaryText,
          fontWeight: FontWeight.w600,
          fontSize: 12),
    );
  }
}
