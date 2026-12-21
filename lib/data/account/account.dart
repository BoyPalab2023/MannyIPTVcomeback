import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:pocketbase/pocketbase.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'firebase_auth_service.dart';
import 'windows_google_oauth.dart';

import '../net.dart';
import '../server_config.dart';

// The account server's address is this build's own and is not in the repository:
// see server_config.example.dart.
export '../server_config.dart' show accountServer;

class AccountUser {
  const AccountUser({
    required this.id,
    required this.email,
    required this.username,
    required this.name,
    required this.verified,
    this.created,
  });
  final String id;
  final String email;
  final String username;
  final String name;
  final bool verified;

  final DateTime? created;
}

/// Sign-up, sign-in and sign-out. The session and display profile stay on this device.
class Account {
  static late final PocketBase pb;
  static final user = ValueNotifier<AccountUser?>(null);
  static const _key = 'vyse.auth';
  static final firebase = FirebaseAuthService();
  static bool _firebaseMode = false;
  static bool get isFirebaseAccount => _firebaseMode && firebase.currentIdentity != null;

  static Future<void> initialize() async {
    final prefs = await SharedPreferences.getInstance();
    pb = PocketBase(
      accountServer,
      // gets through even where the local DNS won't answer for the server's name
      httpClientFactory: resilientClient,
      authStore: AsyncAuthStore(
        save: (data) => prefs.setString(_key, data),
        initial: prefs.getString(_key),
        clear: () => prefs.remove(_key),
      ),
    );
    _fromStore();
    pb.authStore.onChange.listen((_) => _fromStore());
    // Restore Google/Firebase identity when possible. A network failure leaves the
    // refresh token intact and does not destroy the local guest data.
    try {
      final identity = await firebase.restoreSession();
      if (identity != null) _setFirebaseIdentity(identity);
    } catch (_) {
      // Keep the saved refresh token; the next online launch can retry.
    }
    // Refresh the saved session; only a real "no longer valid" signs out, not being offline.
    if (pb.authStore.isValid) {
      unawaited(
        pb.collection('users').authRefresh().then((_) {}, onError: (Object e) {
          if (e is ClientException && (e.statusCode == 401 || e.statusCode == 403 || e.statusCode == 404)) pb.authStore.clear();
        }),
      );
    }
  }

  /// Takes up the session saved now (another profile's is in place): signed in as it, or
  /// signed out when it has none.
  static Future<void> reload() async {
    final raw = (await SharedPreferences.getInstance()).getString(_key);
    if (raw == null || raw.isEmpty) {
      if (pb.authStore.isValid || pb.authStore.token.isNotEmpty) pb.authStore.clear();
      _fromStore();
      return;
    }
    try {
      final j = jsonDecode(raw) as Map<String, dynamic>;
      final r = j['record'] ?? j['model'];
      pb.authStore.save('${j['token'] ?? ''}', r is Map ? RecordModel.fromJson(Map<String, dynamic>.from(r)) : null);
    } catch (_) {
      pb.authStore.clear();
    }
    _fromStore();
  }

  static bool get signedIn => user.value != null;

  static void _fromStore() {
    if (_firebaseMode) {
      final identity = firebase.currentIdentity;
      if (identity != null) {
        _setFirebaseIdentity(identity);
        return;
      }
      _firebaseMode = false;
    }
    final r = pb.authStore.isValid ? pb.authStore.record : null;
    if (r == null) {
      user.value = null;
      return;
    }
    user.value = AccountUser(
      id: r.id,
      email: r.getStringValue('email'),
      username: r.getStringValue('username'),
      name: r.getStringValue('name'),
      verified: r.getBoolValue('verified'),
      created: DateTime.tryParse(r.getStringValue('created')),
    );
  }

  static Future<void> signIn(String identity, String password) async {
    _firebaseMode = false;
    await pb.collection('users').authWithPassword(identity.trim().toLowerCase(), password);
  }

  /// Google sign-in shared by Android Phone, Android TV and Windows.
  static Future<void> signInWithGoogle() async {
    final identity = defaultTargetPlatform == TargetPlatform.windows
        ? await WindowsGoogleOAuth(firebaseAuth: firebase).signIn()
        : await firebase.signInWithGoogleAndroid();
    // Do not leave an older PocketBase session active beside the Firebase identity.
    await pb.authStore.clear();
    _setFirebaseIdentity(identity);
  }

  static void _setFirebaseIdentity(FirebaseIdentity identity) {
    _firebaseMode = true;
    final display = identity.displayName.trim();
    final email = identity.email.trim();
    final fallback = email.contains('@') ? email.split('@').first : 'MannyPlay user';
    user.value = AccountUser(
      id: identity.uid,
      email: email,
      username: fallback,
      name: display.isNotEmpty ? display : fallback,
      verified: true,
    );
  }

  /// Creates the account with the profile already set up on this device, then signs in.
  static Future<void> register({required String email, required String username, required String name, required String password}) async {
    await pb.collection('users').create(body: {
      'email': email.trim().toLowerCase(),
      'username': username.trim().toLowerCase(),
      'name': name.trim().isNotEmpty ? name.trim() : username.trim(),
      'password': password,
      'passwordConfirm': password,
      'emailVisibility': false,
    });
    await signIn(email, password);
  }

  /// Fetches the account again (after the server changed something on it).
  static Future<void> refresh() async {
    if (pb.authStore.isValid) await pb.collection('users').authRefresh();
  }

  /// Forgot password, step 1: emails a 6-digit code if the email or username has an account.
  static Future<void> requestPasswordReset(String identity) =>
      pb.send('/api/vyse/reset/request', method: 'POST', body: {'login': identity.trim().toLowerCase()});

  /// Step 2: sets the new password with the emailed code, then signs in with it.
  static Future<void> resetPassword(String identity, String code, String password) async {
    await pb.send('/api/vyse/reset/confirm', method: 'POST', body: {'login': identity.trim().toLowerCase(), 'code': code.trim(), 'password': password});
    await signIn(identity, password);
  }

  /// Changes the password (other devices get signed out), then signs in again here.
  static Future<void> changePassword(String current, String next) async {
    final u = user.value;
    if (u == null) return;
    await pb.collection('users').update(u.id, body: {'oldPassword': current, 'password': next, 'passwordConfirm': next});
    await signIn(u.email, next);
  }

  /// Null once it's gone; otherwise why not.
  static Future<String?> deleteAccount(String password) async {
    final u = user.value;
    if (u == null) return null;
    try {
      await pb.collection('users').authWithPassword(u.email.isNotEmpty ? u.email : u.username, password);
    } catch (e) {
      return e is ClientException && e.statusCode == 400 ? "That password isn't right." : describe(e);
    }
    try {
      await pb.collection('users').delete(u.id);
    } catch (e) {
      return describe(e);
    }
    signOut();
    return null;
  }

  /// Back to a guest profile on this device.
  static void signOut() {
    _firebaseMode = false;
    pb.authStore.clear();
    user.value = null;
    unawaited(firebase.signOut());
  }

  /// Null when the username can be taken; otherwise why not ("taken", "reserved", "invalid").
  static Future<String?> usernameProblem(String name) async {
    final n = name.trim().toLowerCase();
    if (!RegExp(r'^[a-z0-9_.]{3,20}$').hasMatch(n)) return 'invalid';
    try {
      final r = await netClient.get(Uri.parse('$accountServer/api/vyse/username/${Uri.encodeComponent(n)}')).timeout(const Duration(seconds: 15));
      final j = json.decode(r.body) as Map<String, dynamic>;
      return j['available'] == true ? null : (j['reason'] as String? ?? 'taken');
    } catch (_) {
      return 'unknown'; // can't check right now; the server still refuses duplicates on sign-up
    }
  }

  /// A plain-language message for a failed request.
  static String describe(Object e, {bool signingIn = false}) {
    if (e is FirebaseAuthException) return e.message;
    if (e is StateError) return e.message;
    if (e is UnsupportedError) return e.message;
    if (e is! ClientException) return 'Something went wrong. Try again.';
    if (e.statusCode == 0) return "Can't reach the server. Check your connection.";
    if (e.statusCode == 429) return 'Too many attempts. Wait a minute and try again.';
    final data = (e.response['data'] as Map?) ?? const {};
    String? code(String field) => ((data[field] as Map?)?['code']) as String?;
    switch (code('username')) {
      case 'validation_not_unique':
        return 'That username is taken.';
      case 'validation_reserved':
        return "That username isn't available.";
      case null:
        break;
      default:
        return 'Usernames are 3–20 characters: letters, numbers, _ and .';
    }
    switch (code('email')) {
      case 'validation_not_unique':
        return 'An account already uses that email.';
      case null:
        break;
      default:
        return 'Enter a valid email address.';
    }
    if (code('oldPassword') != null) return 'Your current password is wrong.';
    if (code('password') != null) return 'Passwords need at least 8 characters.';
    if (signingIn && e.statusCode == 400) return 'Wrong email, username or password.';
    final msg = e.response['message'];
    return msg is String && msg.isNotEmpty ? msg : 'Something went wrong. Try again.';
  }
}
