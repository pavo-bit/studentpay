import 'dart:io';

import 'package:flutter/material.dart';

import '../../../../app/theme/app_colors.dart';
import '../../../../app/theme/app_text_styles.dart';
import '../../../../core/widgets/app_card.dart';

/// Avatar that renders a stored photo reference (remote URL or local file)
/// or falls back to the user's initial. Never fabricates imagery.
class ProfileAvatar extends StatelessWidget {
  final String? ref;
  final String name;
  final double radius;
  const ProfileAvatar(
      {super.key, required this.ref, required this.name, this.radius = 40});

  @override
  Widget build(BuildContext context) {
    final r = ref;
    if (r != null && r.startsWith('http')) {
      return CircleAvatar(
        radius: radius,
        backgroundColor: AppColors.primarySoft,
        backgroundImage: NetworkImage(r),
        onBackgroundImageError: (_, err) {},
        child: _initial(name, radius),
      );
    }
    if (r != null && r.isNotEmpty) {
      final f = File(r);
      if (f.existsSync()) {
        return CircleAvatar(
          radius: radius,
          backgroundColor: AppColors.primarySoft,
          backgroundImage: FileImage(f),
          onBackgroundImageError: (_, err) {},
          child: _initial(name, radius),
        );
      }
    }
    return CircleAvatar(
      radius: radius,
      backgroundColor: AppColors.primarySoft,
      child: Text(
        name.isNotEmpty ? name[0].toUpperCase() : '?',
        style: TextStyle(
            color: AppColors.primary,
            fontWeight: FontWeight.w800,
            fontSize: radius * 0.8),
      ),
    );
  }

  Widget _initial(String name, double radius) => Text(
        name.isNotEmpty ? name[0].toUpperCase() : '?',
        style: TextStyle(
            color: AppColors.primary,
            fontWeight: FontWeight.w800,
            fontSize: radius * 0.8),
      );
}

/// Navigation row: label + current value + chevron.
class PrefRow extends StatelessWidget {
  final IconData icon;
  final String label;
  final String? value;
  final VoidCallback onTap;
  const PrefRow(
      {super.key,
      required this.icon,
      required this.label,
      this.value,
      required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: AppCard(
        padding: const EdgeInsets.all(14),
        onTap: onTap,
        child: Row(
          children: [
            Icon(icon, color: AppColors.primary),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(label,
                      style:
                          const TextStyle(fontWeight: FontWeight.w700)),
                  if (value != null && value!.isNotEmpty)
                    Text(value!,
                        style: AppTextStyles.secondary(),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis),
                ],
              ),
            ),
            const Icon(Icons.chevron_right_rounded,
                color: AppColors.caption),
          ],
        ),
      ),
    );
  }
}

/// Locked identity row: value + lock icon, never an editable field.
/// Optional [onChange] opens a verification-gated flow, never a TextField.
class LockedRow extends StatelessWidget {
  final IconData icon;
  final String label;
  final String value;
  final String? changeLabel;
  final VoidCallback? onChange;
  const LockedRow({
    super.key,
    required this.icon,
    required this.label,
    required this.value,
    this.changeLabel,
    this.onChange,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: AppCard(
        padding: const EdgeInsets.all(14),
        child: Row(
          children: [
            Icon(icon, color: AppColors.secondaryText),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(label,
                      style:
                          const TextStyle(fontWeight: FontWeight.w700)),
                  const SizedBox(height: 2),
                  Row(
                    children: [
                      Expanded(
                        child: Text(value,
                            style: AppTextStyles.secondary()),
                      ),
                      const Icon(Icons.lock_outline_rounded,
                          size: 16, color: AppColors.caption),
                    ],
                  ),
                ],
              ),
            ),
            if (changeLabel != null)
              TextButton(
                onPressed: onChange,
                child: Text(changeLabel!,
                    style: const TextStyle(
                        color: AppColors.primary,
                        fontWeight: FontWeight.w700)),
              ),
          ],
        ),
      ),
    );
  }
}

class SectionLabel extends StatelessWidget {
  final String title;
  const SectionLabel(this.title, {super.key});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 6, bottom: 8),
      child: Text(title, style: AppTextStyles.sectionTitle()),
    );
  }
}

/// Read-only system block: verification / engine-derived facts.
/// Rendered distinctly (no chevron, no edit affordance) so it can never
/// be mistaken for editable preferences.
class SystemBlock extends StatelessWidget {
  final IconData icon;
  final String title;
  final String body;
  final String badge;
  const SystemBlock({
    super.key,
    required this.icon,
    required this.title,
    required this.body,
    this.badge = 'System-controlled',
  });

  @override
  Widget build(BuildContext context) {
    return AppCard(
      color: AppColors.background,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: AppColors.success),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(title,
                          style: const TextStyle(
                              fontWeight: FontWeight.w800)),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: AppColors.successBg,
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Text(badge,
                          style: const TextStyle(
                              color: AppColors.success,
                              fontSize: 11,
                              fontWeight: FontWeight.w700)),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(body, style: AppTextStyles.secondary()),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
