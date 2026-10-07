import 'package:image_picker/image_picker.dart';

import '../../shared/models.dart';
import '../../auth/data/session_store.dart';
import 'profile_models.dart';

/// Aggregated profile view: app data + identity facts + photo reference.
/// Identity fields (phone/email/verification) are display-only facts —
/// this object carries no authority to change them.
class ProfileData {
  final StudentProfile profile;
  final String maskedPhone;
  final String? email;
  final bool phoneVerified;
  final bool studentVerified;
  final String? avatarRef;

  const ProfileData({
    required this.profile,
    required this.maskedPhone,
    this.email,
    this.phoneVerified = true,
    this.studentVerified = true,
    this.avatarRef,
  });
}

/// App-profile persistence boundary. Widgets never touch Supabase or
/// SharedPreferences directly; controllers own the save state machine.
abstract class ProfileRepository {
  Future<ProfileData> load({
    required String uid,
    required String maskedPhone,
    String? email,
  });
  Future<void> saveName(String uid, String name);
  Future<void> saveStudentInfo(
    String uid, {
    required String college,
    required String course,
    required String year,
    required String living,
  });

  /// Opens the system photo picker. Returns a local path, or null when
  /// the user cancels. Never uploads by itself.
  Future<String?> pickPhoto();

  /// Persists the picked photo and returns the stored reference
  /// (remote URL in prod, local path in demo).
  Future<String?> uploadAvatar(String uid, String localPath);

  Future<void> removeAvatar(String uid);
  Future<void> clearLocal(String uid);
}

/// Demo implementation: SessionStore-backed, per-uid namespaced.
/// Photo stays a local path — no upload is pretended.
class DemoProfileRepository implements ProfileRepository {
  final SessionStore? sessions;
  final Map<String, String> _memAvatar = {};
  final ImagePicker _picker = ImagePicker();

  DemoProfileRepository([this.sessions]);

  @override
  Future<ProfileData> load(
      {required String uid,
      required String maskedPhone,
      String? email}) async {
    final p = sessions?.readProfile(uid) ??
        const StudentProfile(
          fullName: '',
          college: '',
          course: '',
          academicYear: '1st Year',
          livingSituation: 'Hostel',
        );
    final avatar = sessions?.readAvatarRef(uid) ?? _memAvatar[uid];
    return ProfileData(
      profile: p,
      maskedPhone: maskedPhone,
      email: email,
      avatarRef: avatar,
    );
  }

  @override
  Future<void> saveName(String uid, String name) async {
    final cur = sessions?.readProfile(uid);
    final next = StudentProfile(
      fullName: name,
      college: cur?.college ?? '',
      course: cur?.course ?? '',
      academicYear: cur?.academicYear ?? '1st Year',
      livingSituation: cur?.livingSituation ?? 'Hostel',
    );
    await sessions?.saveProfile(uid, next);
  }

  @override
  Future<void> saveStudentInfo(String uid,
      {required String college,
      required String course,
      required String year,
      required String living}) async {
    final cur = sessions?.readProfile(uid);
    await sessions?.saveProfile(
      uid,
      StudentProfile(
        fullName: cur?.fullName ?? '',
        college: college,
        course: course,
        academicYear: year,
        livingSituation: living,
      ),
    );
  }

  @override
  Future<String?> pickPhoto() async {
    final picked =
        await _picker.pickImage(source: ImageSource.gallery);
    return picked?.path;
  }

  @override
  Future<String?> uploadAvatar(String uid, String localPath) async {
    await sessions?.saveAvatarRef(uid, localPath);
    _memAvatar[uid] = localPath;
    return localPath;
  }

  @override
  Future<void> removeAvatar(String uid) async {
    await sessions?.saveAvatarRef(uid, null);
    _memAvatar.remove(uid);
  }

  @override
  Future<void> clearLocal(String uid) async {
    await sessions?.clearProfileData(uid);
    _memAvatar.remove(uid);
  }
}

/// Financial-preferences persistence. Stores INPUTS ONLY (allowance,
/// fixed costs, target, allowance day) — never balances or projections.
abstract class FinancialPrefsRepository {
  Future<FinancialProfile?> load(String uid);
  Future<void> save(String uid, FinancialProfile prefs);
}

class DemoFinancialPrefsRepository implements FinancialPrefsRepository {
  final SessionStore? sessions;
  FinancialProfile? _mem;

  DemoFinancialPrefsRepository([this.sessions]);

  @override
  Future<FinancialProfile?> load(String uid) async =>
      sessions?.readFinancial(uid) ?? _mem;

  @override
  Future<void> save(String uid, FinancialProfile prefs) async {
    await sessions?.saveFinancial(uid, prefs);
    _mem = prefs;
  }
}

/// Device preferences (notifications + AI). Local, per-uid, both modes —
/// these are device settings, not server data.
class LocalPrefsRepository {
  final SessionStore? sessions;
  final Map<String, Map<String, Object?>> _mem = {};

  LocalPrefsRepository([this.sessions]);

  Map<String, Object?> _read(String uid, String scope,
      Map<String, Object> defaults) {
    final stored = sessions?.readPrefsMap(
        uid, scope, defaults.keys);
    final merged = Map<String, Object?>.of(defaults);
    if (stored != null) {
      for (final e in stored.entries) {
        if (e.value != null) merged[e.key] = e.value;
      }
    }
    final mem = _mem['$uid.$scope'];
    if (mem != null) merged.addAll(mem);
    return merged;
  }

  Future<void> _write(
      String uid, String scope, Map<String, Object> map) async {
    await sessions?.savePrefsMap(uid, scope, map);
    _mem['$uid.$scope'] = Map.of(map);
  }

  Future<NotificationPrefs> loadNotifications(String uid) async =>
      NotificationPrefs.fromMap(_read(
          uid, 'notif', const NotificationPrefs().toMap()));

  Future<void> saveNotifications(
          String uid, NotificationPrefs p) =>
      _write(uid, 'notif', p.toMap());

  Future<AiPrefs> loadAi(String uid) async =>
      AiPrefs.fromMap(
          _read(uid, 'ai', const AiPrefs().toMap()));

  Future<void> saveAi(String uid, AiPrefs p) =>
      _write(uid, 'ai', p.toMap());
}
