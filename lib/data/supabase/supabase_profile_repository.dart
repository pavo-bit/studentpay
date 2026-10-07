import 'dart:io';

import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/error/app_exception.dart';
import '../../features/profile/data/profile_repository.dart';
import '../../features/shared/models.dart';

/// Supabase-backed app profile. RLS (`auth.uid() = user_id`) is the real
/// enforcement; the uid assertion below is defense-in-depth so a wrong-uid
/// call fails loudly in Flutter before touching the network.
///
/// Writes touch ONLY `profiles` (+ the private `avatars` bucket):
/// never wallets, transactions, goals, debts or settlements.
class SupabaseProfileRepository implements ProfileRepository {
  final SupabaseClient _client;
  SupabaseProfileRepository(this._client);

  String _self(String uid) {
    final me = _client.auth.currentUser?.id;
    if (me == null) {
      throw const AppException(
          AppErrorKind.unauthorized, 'Please sign in first.');
    }
    if (me != uid) {
      throw const AppException(
          AppErrorKind.forbidden, 'You can only edit your own profile.');
    }
    return me;
  }

  @override
  Future<ProfileData> load(
      {required String uid,
      required String maskedPhone,
      String? email}) async {
    final me = _self(uid);
    try {
      final row = await _client
          .from('profiles')
          .select()
          .eq('user_id', me)
          .maybeSingle();
      final m = row == null
          ? null
          : Map<String, dynamic>.from(row as Map);
      return ProfileData(
        profile: StudentProfile(
          fullName: (m?['full_name'] as String?) ?? '',
          college: (m?['college_name'] as String?) ?? '',
          course: (m?['course'] as String?) ?? '',
          academicYear: (m?['academic_year'] as String?) ?? '',
          livingSituation:
              (m?['living_situation'] as String?) ?? '',
        ),
        maskedPhone: maskedPhone,
        email: email ?? _client.auth.currentUser?.email,
        avatarRef: m?['avatar_url'] as String?,
      );
    } catch (e) {
      throw AppException.fromSupabase(e);
    }
  }

  @override
  Future<void> saveName(String uid, String name) async {
    final me = _self(uid);
    try {
      await _client.from('profiles').upsert(
          {'user_id': me, 'full_name': name},
          onConflict: 'user_id');
    } catch (e) {
      throw AppException.fromSupabase(e);
    }
  }

  @override
  Future<void> saveStudentInfo(String uid,
      {required String college,
      required String course,
      required String year,
      required String living}) async {
    final me = _self(uid);
    try {
      await _client.from('profiles').upsert({
        'user_id': me,
        'college_name': college,
        'course': course,
        'academic_year': year,
        'living_situation': living,
      }, onConflict: 'user_id');
    } catch (e) {
      throw AppException.fromSupabase(e);
    }
  }

  @override
  Future<String?> pickPhoto() =>
      DemoProfileRepository().pickPhoto();

  @override
  Future<String?> uploadAvatar(
      String uid, String localPath) async {
    final me = _self(uid);
    try {
      final file = File(localPath);
      final bytes = await file.readAsBytes();
      // Client-side storage hygiene: bucket is private per-uid, but reject
      // oversized/non-image uploads before touching the network.
      const maxBytes = 5 * 1024 * 1024;
      if (bytes.length > maxBytes) {
        throw const AppException(AppErrorKind.validation,
            'That photo is too large. Please choose one under 5 MB.');
      }
      final lower = localPath.toLowerCase();
      final isImage = lower.endsWith('.jpg') ||
          lower.endsWith('.jpeg') ||
          lower.endsWith('.png') ||
          lower.endsWith('.webp') ||
          lower.endsWith('.heic');
      if (!isImage) {
        throw const AppException(AppErrorKind.validation,
            'Please choose a JPG, PNG, or WebP photo.');
      }
      const path = 'avatar.jpg';
      await _client.storage.from('avatars').uploadBinary(
            '$me/$path',
            bytes,
            fileOptions: const FileOptions(
                upsert: true, contentType: 'image/jpeg'),
          );
      final signed = await _client.storage
          .from('avatars')
          .createSignedUrl('$me/$path', 60 * 60 * 24 * 365);
      await _client.from('profiles').upsert(
          {'user_id': me, 'avatar_url': signed},
          onConflict: 'user_id');
      return signed;
    } catch (e) {
      throw AppException.fromSupabase(e);
    }
  }

  @override
  Future<void> removeAvatar(String uid) async {
    final me = _self(uid);
    try {
      await _client.storage
          .from('avatars')
          .remove(['$me/avatar.jpg']);
    } catch (_) {
      // Missing object is fine — still clear the reference.
    }
    try {
      await _client.from('profiles').update(
          {'avatar_url': null}).eq('user_id', me);
    } catch (e) {
      throw AppException.fromSupabase(e);
    }
  }

  @override
  Future<void> clearLocal(String uid) async {
    // Server rows are never deleted by sign-out/device-data clearing.
  }
}

/// Supabase-backed financial preferences. Upserts INPUTS ONLY
/// (allowance, fixed costs, target, allowance day) into
/// `financial_profiles`; RLS scopes every row to `auth.uid()`.
class SupabaseFinancialPrefsRepository
    implements FinancialPrefsRepository {
  final SupabaseClient _client;
  SupabaseFinancialPrefsRepository(this._client);

  String _self(String uid) {
    final me = _client.auth.currentUser?.id;
    if (me == null) {
      throw const AppException(
          AppErrorKind.unauthorized, 'Please sign in first.');
    }
    if (me != uid) {
      throw const AppException(AppErrorKind.forbidden,
          'You can only edit your own preferences.');
    }
    return me;
  }

  @override
  Future<FinancialProfile?> load(String uid) async {
    final me = _self(uid);
    try {
      final row = await _client
          .from('financial_profiles')
          .select()
          .eq('user_id', me)
          .maybeSingle();
      if (row == null) return null;
      final m = Map<String, dynamic>.from(row as Map);
      return FinancialProfile(
        monthlyIncome:
            ((m['monthly_income'] as num?) ?? 0).toDouble(),
        fixedCommitments:
            ((m['fixed_commitments'] as num?) ?? 0).toDouble(),
        savingsTarget:
            ((m['monthly_savings_target'] as num?) ?? 0).toDouble(),
        currentBalance: 0, // Ledger truth lives in wallets, not here.
        allowanceDay:
            ((m['allowance_day'] as num?) ?? 1).toInt().clamp(1, 28),
      );
    } catch (e) {
      throw AppException.fromSupabase(e);
    }
  }

  @override
  Future<void> save(String uid, FinancialProfile prefs) async {
    final me = _self(uid);
    try {
      await _client.from('financial_profiles').upsert({
        'user_id': me,
        'monthly_income': prefs.monthlyIncome,
        'fixed_commitments': prefs.fixedCommitments,
        'monthly_savings_target': prefs.savingsTarget,
        'allowance_day': prefs.allowanceDay,
      }, onConflict: 'user_id');
    } catch (e) {
      throw AppException.fromSupabase(e);
    }
  }
}
