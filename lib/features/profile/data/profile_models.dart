import 'package:flutter/material.dart';

/// Profile-subsystem data models. Deliberately separate from auth identity
/// ([AuthScope]) and financial truth ([FinanceEngine]):
/// these are user preferences + display data only.

/// Notification preferences. Security-critical rows (payment
/// confirmations, login alerts) are intentionally absent — always on.
class NotificationPrefs {
  final bool heavySpending;
  final bool budgetWarnings;
  final bool goalReminders;
  final bool groupReminders;
  final bool weeklyReview;

  /// Quiet-hours window as minutes-since-midnight. Overnight windows
  /// (e.g. 23:00 → 08:00) are supported by [AlertPolicy].
  final int quietStartMinutes;
  final int quietEndMinutes;
  final int dailyCap;

  const NotificationPrefs({
    this.heavySpending = true,
    this.budgetWarnings = true,
    this.goalReminders = true,
    this.groupReminders = true,
    this.weeklyReview = false,
    this.quietStartMinutes = 23 * 60,
    this.quietEndMinutes = 8 * 60,
    this.dailyCap = 3,
  });

  NotificationPrefs copyWith({
    bool? heavySpending,
    bool? budgetWarnings,
    bool? goalReminders,
    bool? groupReminders,
    bool? weeklyReview,
    int? quietStartMinutes,
    int? quietEndMinutes,
    int? dailyCap,
  }) =>
      NotificationPrefs(
        heavySpending: heavySpending ?? this.heavySpending,
        budgetWarnings: budgetWarnings ?? this.budgetWarnings,
        goalReminders: goalReminders ?? this.goalReminders,
        groupReminders: groupReminders ?? this.groupReminders,
        weeklyReview: weeklyReview ?? this.weeklyReview,
        quietStartMinutes: quietStartMinutes ?? this.quietStartMinutes,
        quietEndMinutes: quietEndMinutes ?? this.quietEndMinutes,
        dailyCap: dailyCap ?? this.dailyCap,
      );

  Map<String, Object> toMap() => {
        'heavy': heavySpending,
        'budget': budgetWarnings,
        'goals': goalReminders,
        'group': groupReminders,
        'weekly': weeklyReview,
        'qStart': quietStartMinutes,
        'qEnd': quietEndMinutes,
        'cap': dailyCap,
      };

  static NotificationPrefs fromMap(Map<String, Object?> m) =>
      NotificationPrefs(
        heavySpending: (m['heavy'] as bool?) ?? true,
        budgetWarnings: (m['budget'] as bool?) ?? true,
        goalReminders: (m['goals'] as bool?) ?? true,
        groupReminders: (m['group'] as bool?) ?? true,
        weeklyReview: (m['weekly'] as bool?) ?? false,
        quietStartMinutes: (m['qStart'] as int?) ?? 23 * 60,
        quietEndMinutes: (m['qEnd'] as int?) ?? 8 * 60,
        dailyCap: (m['cap'] as int?) ?? 3,
      );

  int get quietStartHour => quietStartMinutes ~/ 60;
  int get quietEndHour => quietEndMinutes ~/ 60;

  static String fmt(int minutes) {
    final h = minutes ~/ 60, m = minutes % 60;
    final suffix = h >= 12 ? 'PM' : 'AM';
    final h12 = h % 12 == 0 ? 12 : h % 12;
    return '$h12:${m.toString().padLeft(2, '0')} $suffix';
  }

  static TimeOfDay tod(int minutes) =>
      TimeOfDay(hour: minutes ~/ 60, minute: minutes % 60);

  static int mins(TimeOfDay t) => t.hour * 60 + t.minute;

  @override
  bool operator ==(Object other) =>
      other is NotificationPrefs &&
      heavySpending == other.heavySpending &&
      budgetWarnings == other.budgetWarnings &&
      goalReminders == other.goalReminders &&
      groupReminders == other.groupReminders &&
      weeklyReview == other.weeklyReview &&
      quietStartMinutes == other.quietStartMinutes &&
      quietEndMinutes == other.quietEndMinutes &&
      dailyCap == other.dailyCap;

  @override
  int get hashCode => Object.hash(heavySpending, budgetWarnings,
      goalReminders, groupReminders, weeklyReview, quietStartMinutes,
      quietEndMinutes, dailyCap);
}

/// AI preferences. [masterEnabled] is the kill-switch: when off, no
/// AI-powered explanations, recommendations or generated insights are
/// produced. Deterministic finance, payments, history and security
/// alerts are unaffected (they never were AI).
class AiPrefs {
  final bool masterEnabled;
  final bool personalized;
  final bool simulations;
  final bool weeklyReview;

  const AiPrefs({
    this.masterEnabled = true,
    this.personalized = true,
    this.simulations = true,
    this.weeklyReview = false,
  });

  /// Effective flags: dependents resolve to false when master is off.
  bool get canPersonalize => masterEnabled && personalized;
  bool get canSimulate => masterEnabled && simulations;
  bool get canReview => masterEnabled && weeklyReview;

  AiPrefs copyWith({
    bool? masterEnabled,
    bool? personalized,
    bool? simulations,
    bool? weeklyReview,
  }) =>
      AiPrefs(
        masterEnabled: masterEnabled ?? this.masterEnabled,
        personalized: personalized ?? this.personalized,
        simulations: simulations ?? this.simulations,
        weeklyReview: weeklyReview ?? this.weeklyReview,
      );

  Map<String, Object> toMap() => {
        'master': masterEnabled,
        'personal': personalized,
        'sim': simulations,
        'weekly': weeklyReview,
      };

  static AiPrefs fromMap(Map<String, Object?> m) => AiPrefs(
        masterEnabled: (m['master'] as bool?) ?? true,
        personalized: (m['personal'] as bool?) ?? true,
        simulations: (m['sim'] as bool?) ?? true,
        weeklyReview: (m['weekly'] as bool?) ?? false,
      );

  @override
  bool operator ==(Object other) =>
      other is AiPrefs &&
      masterEnabled == other.masterEnabled &&
      personalized == other.personalized &&
      simulations == other.simulations &&
      weeklyReview == other.weeklyReview;

  @override
  int get hashCode =>
      Object.hash(masterEnabled, personalized, simulations, weeklyReview);
}
