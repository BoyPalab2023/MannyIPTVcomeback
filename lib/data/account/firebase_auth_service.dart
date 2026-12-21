import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:http/http.dart' as http;

/// Firebase identity returned by the Identity Toolkit API.
class FirebaseIdentity {
  const FirebaseIdentity({
    required this.uid,
    required this.email,
    required this.displayName,
    required this.idToken,
  });

  final String uid;
  final String email;
  final String displayName;

  /// Short-lived token. Keep in memory; never persist it.
  final String idToken;
}

/// Firebase Authentication bridge shared by the Android and Windows sign-in flows.
///
/// Android obtains a Google ID token with the native Google Sign-In SDK.
/// Windows must obtain its Google ID token through the installed-app OAuth/PKCE
/// flow and pass it to [signInWithGoogleIdToken]. No OAuth client secret belongs
/// in this application.
class FirebaseAuthService {
  FirebaseAuthService({
    http.Client? client,
    FlutterSecureStorage? storage,
  }) : _client = client ?? http.Client(),
       _storage = storage ?? const FlutterSecureStorage();

  static const _apiKey = 'AIzaSyBx9Dx60PjDmPMeSEF1V-5mEG_4JAMa7rM';
  static const _webClientId =
      '1086321019607-9o38ft3dh6b5sfdnh5im0l27k55s67h7.apps.googleusercontent.com';
  static const _refreshTokenKey = 'mannyplay.firebase.refresh_token';
  static const _identityToolkit =
      'https://identitytoolkit.googleapis.com/v1/accounts:signInWithIdp';
  static const _secureToken =
      'https://securetoken.googleapis.com/v1/token';
  static const _requestUri =
      'https://mannyplay-89c6f.firebaseapp.com/__/auth/handler';

  final http.Client _client;
  final FlutterSecureStorage _storage;
  FirebaseIdentity? _identity;
  static Future<void>? _googleInitialization;
  static bool _googleInitialized = false;

  FirebaseIdentity? get currentIdentity => _identity;

  /// Native Google sign-in for Android Phone and Android TV.
  Future<FirebaseIdentity> signInWithGoogleAndroid() async {
    if (defaultTargetPlatform != TargetPlatform.android) {
      throw UnsupportedError('Native Google sign-in is only used on Android.');
    }

    final google = GoogleSignIn.instance;
    await (_googleInitialization ??= google.initialize(serverClientId: _webClientId));
    _googleInitialized = true;
    final account = await google.authenticate();
    final idToken = account.authentication.idToken;
    if (idToken == null || idToken.isEmpty) {
      throw StateError('Google did not return an ID token. Check the Android OAuth SHA fingerprints and Web client ID.');
    }
    return signInWithGoogleIdToken(idToken);
  }

  /// Exchanges a Google ID token for a Firebase session.
  ///
  /// This is also the hand-off point for the Windows OAuth/PKCE implementation.
  Future<FirebaseIdentity> signInWithGoogleIdToken(String googleIdToken) async {
    final response = await _client.post(
      Uri.parse('$_identityToolkit?key=$_apiKey'),
      headers: const {'Content-Type': 'application/json'},
      body: jsonEncode({
        'postBody': 'id_token=${Uri.encodeComponent(googleIdToken)}&providerId=google.com',
        'requestUri': _requestUri,
        'returnSecureToken': true,
        'returnIdpCredential': true,
      }),
    );
    final json = _decodeResponse(response);
    final identity = _identityFrom(json);
    final refreshToken = json['refreshToken'] as String?;
    if (refreshToken == null || refreshToken.isEmpty) {
      throw StateError('Firebase did not return a refresh token.');
    }
    await _storage.write(key: _refreshTokenKey, value: refreshToken);
    _identity = identity;
    return identity;
  }

  /// Refreshes the current Firebase ID token before a Firestore request.
  /// The refresh token remains in secure storage; ID tokens stay in memory only.
  Future<FirebaseIdentity> refreshSession() async {
    final refreshToken = await _storage.read(key: _refreshTokenKey);
    if (refreshToken == null || refreshToken.isEmpty) {
      throw StateError('Your Google session has expired. Please sign in again.');
    }
    return _refresh(refreshToken);
  }

  /// Restores the Firebase session without asking the user to sign in again.
  Future<FirebaseIdentity?> restoreSession() async {
    final refreshToken = await _storage.read(key: _refreshTokenKey);
    if (refreshToken == null || refreshToken.isEmpty) return null;
    try {
      return await _refresh(refreshToken);
    } catch (_) {
      // A network error must not erase a potentially valid refresh token.
      rethrow;
    }
  }

  Future<FirebaseIdentity> _refresh(String refreshToken) async {
    final response = await _client.post(
      Uri.parse('$_secureToken?key=$_apiKey'),
      headers: const {'Content-Type': 'application/x-www-form-urlencoded'},
      body: {
        'grant_type': 'refresh_token',
        'refresh_token': refreshToken,
      },
    );
    final json = _decodeResponse(response);
    final nextRefreshToken = json['refresh_token'] as String?;
    if (nextRefreshToken != null && nextRefreshToken.isNotEmpty) {
      await _storage.write(key: _refreshTokenKey, value: nextRefreshToken);
    }
    final identity = FirebaseIdentity(
      uid: json['user_id'] as String,
      email: json['user_email'] as String? ?? '',
      displayName: '',
      idToken: json['id_token'] as String,
    );
    _identity = identity;
    return identity;
  }

  Future<void> signOut() async {
    _identity = null;
    await _storage.delete(key: _refreshTokenKey);
    if (defaultTargetPlatform == TargetPlatform.android && _googleInitialized) {
      await GoogleSignIn.instance.signOut();
    }
  }

  Map<String, dynamic> _decodeResponse(http.Response response) {
    final body = response.body.isEmpty
        ? <String, dynamic>{}
        : jsonDecode(response.body) as Map<String, dynamic>;
    if (response.statusCode < 200 || response.statusCode >= 300) {
      final error = body['error'];
      final message = error is Map
          ? (error['message'] as String? ?? 'Firebase authentication failed.')
          : 'Firebase authentication failed (HTTP ${response.statusCode}).';
      throw FirebaseAuthException(message);
    }
    return body;
  }

  FirebaseIdentity _identityFrom(Map<String, dynamic> json) {
    final uid = json['localId'] as String?;
    final token = json['idToken'] as String?;
    if (uid == null || token == null) {
      throw StateError('Firebase returned an incomplete identity response.');
    }
    return FirebaseIdentity(
      uid: uid,
      email: json['email'] as String? ?? '',
      displayName: json['displayName'] as String? ?? '',
      idToken: token,
    );
  }

  @visibleForTesting
  Future<void> clearStoredSessionForTest() => _storage.delete(key: _refreshTokenKey);

  @visibleForTesting
  void close() => _client.close();
}

class FirebaseAuthException implements Exception {
  const FirebaseAuthException(this.message);
  final String message;

  @override
  String toString() => message;
}
