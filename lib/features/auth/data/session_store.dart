// ignore_for_file: prefer_interpolation_to_compose_strings
import 'package:shared_preferences/shared_preferences.dart';

import '../../shared/models.dart';

/// Demo-mode persistence for the auth session and onboarding records.
///
/// Keys are namespaced per user id (demo: full phone; prod: auth uid) so a
/// returning user resumes correctly and sign-out never leaks the previous
/// user's data into the next session. Clearly separated from Supabase's own
/// session persistence, which the Supabase client owns.
class SessionStore {
  static const _kSessionPhone = 'sp.session.phone';
  static const _kAuthedPrefix = 'sp.authed.';
  static const _kProfilePrefix = 'sp.profile.';
  static const _kFinancialPrefix = 'sp.financial.';

  final SharedPreferences _prefs;
  SessionStore(this._prefs);

  static Future<SessionStore> load() async {
    final prefs = await SharedPreferences.getInstance();
    return SessionStore(prefs);
  }

  /// Visible for tests.
  SessionStore.debug(this._prefs);

  // ---- session ----
  String? get sessionPhone => _prefs.getString(_kSessionPhone);

  Future<void> saveSession(String uid) async {
    await _prefs.setString(_kSessionPhone, uid);
    await _prefs.setBool(_kAuthedPrefix + uid, true);
  }

  bool isAuthed(String uid) =>
      _prefs.getBool(_kAuthedPrefix + uid) ?? false;

  Future<void> clearSession(String uid) async {
    await _prefs.remove(_kSessionPhone);
    await _prefs.remove(_kAuthedPrefix + uid);
  }

  // ---- profile ----
  bool hasProfile(String uid) =>
      _prefs.getBool(_kProfilePrefix + uid + '.done') ?? false;

  StudentProfile? readProfile(String uid) {
    if (!hasProfile(uid)) return null;
    final p = _prefs;
    final base = _kProfilePrefix + uid;
    final name = p.getString(base + '.name');
    if (name == null || name.isEmpty) return null;
    return StudentProfile(
      fullName: name,
      college: p.getString(base + '.college') ?? '',
      course: p.getString(base + '.course') ?? '',
      academicYear: p.getString(base + '.year') ?? '',
      livingSituation: p.getString(base + '.living') ?? '',
    );
  }

  Future<void> saveProfile(String uid, StudentProfile profile) async {
    final p = _prefs;
    final base = _kProfilePrefix + uid;
    await p.setBool(base + '.done', true);
    await p.setString(base + '.name', profile.fullName);
    await p.setString(base + '.college', profile.college);
    await p.setString(base + '.course', profile.course);
    await p.setString(base + '.year', profile.academicYear);
    await p.setString(base + '.living', profile.livingSituation);
  }

  // ---- financial ----
  bool hasFinancial(String uid) =>
      _prefs.getBool(_kFinancialPrefix + uid + '.done') ?? false;

  Future<void> saveFinancial(String uid, FinancialProfile f) async {
    final p = _prefs;
    final base = _kFinancialPrefix + uid;
    await p.setBool(base + '.done', true);
    await p.setDouble(base + '.income', f.monthlyIncome);
    await p.setDouble(base + '.fixed', f.fixedCommitments);
    await p.setDouble(base + '.savings', f.savingsTarget);
    await p.setDouble(base + '.balance', f.currentBalance);
    await p.setInt(base + '.allowanceDay', f.allowanceDay);
  }

  FinancialProfile? readFinancial(String uid) {
    if (!hasFinancial(uid)) return null;
    final p = _prefs;
    final base = _kFinancialPrefix + uid;
    return FinancialProfile(
      monthlyIncome: p.getDouble(base + '.income') ?? 0,
      fixedCommitments: p.getDouble(base + '.fixed') ?? 0,
      savingsTarget: p.getDouble(base + '.savings') ?? 0,
      currentBalance: p.getDouble(base + '.balance') ?? 0,
      allowanceDay: (p.getInt(base + '.allowanceDay') ?? 1).clamp(1, 28),
    );
  }

  // ---- profile extras (avatar, local-only in demo) ----
  Future<void> saveAvatarRef(String uid, String? ref) async {
    final base = _kProfilePrefix + uid;
    if (ref == null) {
      await _prefs.remove(base + '.avatar');
    } else {
      await _prefs.setString(base + '.avatar', ref);
    }
  }

  String? readAvatarRef(String uid) =>
      _prefs.getString(_kProfilePrefix + uid + '.avatar');

  // ---- device preferences (notifications + AI), namespaced per uid ----
  Future<void> savePrefsMap(String uid, String scope,
      Map<String, Object> map) async {
    final base = 'sp.prefs.' + uid + '.' + scope + '.';
    for (final e in map.entries) {
      final v = e.value;
      if (v is bool) {
        await _prefs.setBool(base + e.key, v);
      } else if (v is int) {
        await _prefs.setInt(base + e.key, v);
      } else if (v is double) {
        await _prefs.setDouble(base + e.key, v);
      } else if (v is String) {
        await _prefs.setString(base + e.key, v);
      }
    }
  }

  Map<String, Object?> readPrefsMap(
      String uid, String scope, Iterable<String> keys) {
    final base = 'sp.prefs.' + uid + '.' + scope + '.';
    return {for (final k in keys) k: _prefs.get(base + k)};
  }

  /// Removes all locally cached profile/prefs data for [uid].
  /// Used by Delete-Account (device scope) before sign-out.
  Future<void> clearProfileData(String uid) async {
    final prefixes = <String>[
      _kProfilePrefix + uid,
      _kFinancialPrefix + uid,
      'sp.prefs.' + uid,
    ];
    final doomed = _prefs
        .getKeys()
        .where((k) => prefixes.any(k.startsWith))
        .toList();
    for (final k in doomed) {
      await _prefs.remove(k);
    }
  }
}
