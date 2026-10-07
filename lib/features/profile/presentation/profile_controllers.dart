import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';

import '../../auth/presentation/auth_controller.dart';
import '../data/profile_repository.dart';
import '../../shared/models.dart';

/// Save/load lifecycle shared by every editable profile screen:
/// idle → loading → idle → saving → success | error → retry.
/// Duplicate submissions are blocked while busy; user input is preserved
/// on failure (controllers live in the page, never cleared here).
enum ProfileOpStatus { idle, loading, saving, success, error }

Future<bool> defaultOnlineCheck() async {
  try {
    final res = await Connectivity().checkConnectivity();
    return !res.contains(ConnectivityResult.none);
  } catch (_) {
    return true; // Fail open: server errors still surface normally.
  }
}

class ProfileController extends ChangeNotifier {
  final AuthFlowController auth;
  final ProfileRepository repo;
  final Future<bool> Function() isOnline;

  ProfileController({
    required this.auth,
    required this.repo,
    Future<bool> Function()? isOnline,
  }) : isOnline = isOnline ?? defaultOnlineCheck;

  ProfileOpStatus status = ProfileOpStatus.idle;
  String? errorMessage;
  ProfileData? data;
  bool _busy = false;
  bool _disposed = false;

  String? get uid => auth.currentUid;
  bool get isLoading => status == ProfileOpStatus.loading;
  bool get isSaving => status == ProfileOpStatus.saving;

  void _set(ProfileOpStatus s, {String? error}) {
    if (_disposed) return;
    status = s;
    errorMessage = error;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  Future<void> load() async {
    final id = uid;
    if (id == null) {
      _set(ProfileOpStatus.error,
          error: 'You need to sign in again to view your profile.');
      return;
    }
    _set(ProfileOpStatus.loading);
    try {
      data = await repo.load(
        uid: id,
        maskedPhone: auth.maskedPhone,
        email: null,
      );
      _set(ProfileOpStatus.idle);
    } catch (e) {
      _set(ProfileOpStatus.error, error: _friendly(e));
    }
  }

  Future<bool> saveName(String name) async {
    final id = uid;
    final clean = name.trim();
    if (clean.isEmpty || clean.length > 80) return false;
    if (id == null || _busy) return false;
    _busy = true;
    _set(ProfileOpStatus.saving);
    try {
      if (!await isOnline()) {
        _set(ProfileOpStatus.error,
            error:
                'You\u2019re offline. Your change is kept — try saving again when reconnected.');
        return false;
      }
      await repo.saveName(id, clean);
      await auth.updateProfile(StudentProfile(
        fullName: clean,
        college: data?.profile.college ?? '',
        course: data?.profile.course ?? '',
        academicYear: data?.profile.academicYear ?? '',
        livingSituation: data?.profile.livingSituation ?? '',
      ));
      await load();
      _set(ProfileOpStatus.success);
      return true;
    } catch (e) {
      _set(ProfileOpStatus.error, error: _friendly(e));
      return false;
    } finally {
      _busy = false;
    }
  }

  Future<bool> saveStudentInfo({
    required String college,
    required String course,
    required String year,
    required String living,
  }) async {
    final id = uid;
    if (id == null || _busy) return false;
    if ([college, course].any((s) => s.trim().isEmpty)) return false;
    _busy = true;
    _set(ProfileOpStatus.saving);
    try {
      if (!await isOnline()) {
        _set(ProfileOpStatus.error,
            error:
                'You\u2019re offline. Your change is kept — try saving again when reconnected.');
        return false;
      }
      await repo.saveStudentInfo(id,
          college: college.trim(),
          course: course.trim(),
          year: year,
          living: living);
      await auth.updateProfile(StudentProfile(
        fullName: data?.profile.fullName ?? '',
        college: college.trim(),
        course: course.trim(),
        academicYear: year,
        livingSituation: living,
      ));
      await load();
      _set(ProfileOpStatus.success);
      return true;
    } catch (e) {
      _set(ProfileOpStatus.error, error: _friendly(e));
      return false;
    } finally {
      _busy = false;
    }
  }

  Future<String?> pickAvatar() async {
    try {
      return await repo.pickPhoto();
    } catch (_) {
      return null;
    }
  }

  Future<bool> uploadAvatar(String localPath) async {
    final id = uid;
    if (id == null || _busy) return false;
    _busy = true;
    _set(ProfileOpStatus.saving);
    try {
      if (!await isOnline()) {
        _set(ProfileOpStatus.error,
            error:
                'You\u2019re offline. Your photo is kept — try uploading again when reconnected.');
        return false;
      }
      await repo.uploadAvatar(id, localPath);
      await load();
      _set(ProfileOpStatus.success);
      return true;
    } catch (e) {
      _set(ProfileOpStatus.error, error: _friendly(e));
      return false;
    } finally {
      _busy = false;
    }
  }

  Future<bool> removeAvatar() async {
    final id = uid;
    if (id == null || _busy) return false;
    _busy = true;
    _set(ProfileOpStatus.saving);
    try {
      await repo.removeAvatar(id);
      await load();
      _set(ProfileOpStatus.success);
      return true;
    } catch (e) {
      _set(ProfileOpStatus.error, error: _friendly(e));
      return false;
    } finally {
      _busy = false;
    }
  }

  String _friendly(Object e) {
    final msg = e.toString();
    if (msg.contains('offline') || msg.contains('SocketException')) {
      return 'You appear to be offline. Check your connection and try again.';
    }
    if (msg.contains('only edit your own')) {
      return 'You can only edit your own profile.';
    }
    if (msg.contains('sign in')) {
      return 'Your session expired. Please sign in again.';
    }
    return 'We couldn\u2019t save that. Please try again.';
  }
}

/// Financial-preferences editing state. Persists INPUTS ONLY; the page
/// applies the saved prefs to [FinanceEngine] afterwards so Home
/// recalculates. This controller never touches balances or projections.
class FinancialPrefsController extends ChangeNotifier {
  final AuthFlowController auth;
  final FinancialPrefsRepository repo;
  final Future<bool> Function() isOnline;

  FinancialPrefsController({
    required this.auth,
    required this.repo,
    Future<bool> Function()? isOnline,
  }) : isOnline = isOnline ?? defaultOnlineCheck;

  ProfileOpStatus status = ProfileOpStatus.idle;
  String? errorMessage;
  FinancialProfile? prefs;
  bool _busy = false;
  bool _disposed = false;

  void _set(ProfileOpStatus s, {String? error}) {
    if (_disposed) return;
    status = s;
    errorMessage = error;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  Future<void> load() async {
    final id = auth.currentUid;
    if (id == null) {
      _set(ProfileOpStatus.error,
          error: 'You need to sign in again to view preferences.');
      return;
    }
    _set(ProfileOpStatus.loading);
    try {
      prefs = await repo.load(id) ?? auth.financialProfile;
      _set(ProfileOpStatus.idle);
    } catch (e) {
      prefs = auth.financialProfile; // Cached fallback, honestly labeled.
      _set(ProfileOpStatus.error,
          error:
              'Couldn\u2019t refresh from the server. Showing your last saved values.');
    }
  }

  Future<bool> save(FinancialProfile next) async {
    final id = auth.currentUid;
    if (id == null || _busy) return false;
    _busy = true;
    _set(ProfileOpStatus.saving);
    try {
      if (!await isOnline()) {
        _set(ProfileOpStatus.error,
            error:
                'You\u2019re offline. Your values are kept — save again when reconnected.');
        return false;
      }
      await repo.save(id, next);
      await auth.updateFinancial(next);
      prefs = next;
      _set(ProfileOpStatus.success);
      return true;
    } catch (e) {
      _set(ProfileOpStatus.error,
          error: 'We couldn\u2019t save that. Please try again.');
      return false;
    } finally {
      _busy = false;
    }
  }
}

/// Draft-based device-preference editing (notifications / AI):
/// load → edit draft → Save (disabled when unchanged) → persisted.
class DraftPrefsController<T> extends ChangeNotifier {
  final AuthFlowController auth;
  final Future<T> Function(String uid) loader;
  final Future<void> Function(String uid, T value) saver;
  final Future<bool> Function() isOnline;

  DraftPrefsController({
    required this.auth,
    required this.loader,
    required this.saver,
    Future<bool> Function()? isOnline,
  }) : isOnline = isOnline ?? defaultOnlineCheck;

  ProfileOpStatus status = ProfileOpStatus.idle;
  String? errorMessage;
  T? saved;
  T? draft;
  bool _busy = false;
  bool _disposed = false;

  bool get dirty => saved != null && draft != null && saved != draft;

  void _set(ProfileOpStatus s, {String? error}) {
    if (_disposed) return;
    status = s;
    errorMessage = error;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  Future<void> load() async {
    final id = auth.currentUid;
    if (id == null) {
      _set(ProfileOpStatus.error,
          error: 'You need to sign in again to view settings.');
      return;
    }
    _set(ProfileOpStatus.loading);
    try {
      saved = await loader(id);
      draft = saved;
      _set(ProfileOpStatus.idle);
    } catch (_) {
      _set(ProfileOpStatus.error,
          error: 'Couldn\u2019t load settings. Try again.');
    }
  }

  void update(T next) {
    draft = next;
    if (status == ProfileOpStatus.success) {
      _set(ProfileOpStatus.idle);
    } else {
      notifyListeners();
    }
  }

  Future<bool> save() async {
    final id = auth.currentUid;
    final value = draft;
    if (id == null || value == null || _busy || !dirty) return false;
    _busy = true;
    _set(ProfileOpStatus.saving);
    try {
      if (!await isOnline()) {
        _set(ProfileOpStatus.error,
            error:
                'You\u2019re offline. Your choices are kept — save again when reconnected.');
        return false;
      }
      await saver(id, value);
      saved = value;
      _set(ProfileOpStatus.success);
      return true;
    } catch (_) {
      _set(ProfileOpStatus.error,
          error: 'We couldn\u2019t save that. Please try again.');
      return false;
    } finally {
      _busy = false;
    }
  }
}
