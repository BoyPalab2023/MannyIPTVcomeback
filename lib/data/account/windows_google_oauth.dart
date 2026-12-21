import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';

import 'firebase_auth_service.dart';

/// Google installed-app OAuth flow for Windows.
///
/// Uses a loopback redirect and PKCE. The Desktop OAuth secret is supplied
/// to the Windows release build via an ephemeral dart-define file.
/// Google token-exchange failures include Google's safe error code/description.
class WindowsGoogleOAuth {
  WindowsGoogleOAuth({
    required this.firebaseAuth,
    http.Client? client,
  }) : _client = client ?? http.Client();

  static const _desktopClientId =
      '1086321019607-a9t9vmqk0pmqlfkueir8pjoli8kq4njq.apps.googleusercontent.com';
  static const _desktopClientSecret =
      String.fromEnvironment('WINDOWS_GOOGLE_CLIENT_SECRET');
  static const _authorizationEndpoint =
      'https://accounts.google.com/o/oauth2/v2/auth';
  static const _tokenEndpoint = 'https://oauth2.googleapis.com/token';

  final FirebaseAuthService firebaseAuth;
  final http.Client _client;

  Future<FirebaseIdentity> signIn() async {
    if (!Platform.isWindows) {
      throw UnsupportedError('The desktop OAuth flow is only used on Windows.');
    }

    final verifier = _randomUrlSafe(64);
    final challenge = base64Url.encode(sha256.convert(utf8.encode(verifier)).bytes).replaceAll('=', '');
    final state = _randomUrlSafe(32);
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final redirectUri = 'http://127.0.0.1:${server.port}';

    try {
      final authorizationUri = Uri.parse(_authorizationEndpoint).replace(
        queryParameters: {
          'client_id': _desktopClientId,
          'redirect_uri': redirectUri,
          'response_type': 'code',
          'scope': 'openid email profile',
          'code_challenge': challenge,
          'code_challenge_method': 'S256',
          'state': state,
          'access_type': 'offline',
          'prompt': 'select_account',
        },
      );

      if (!await launchUrl(authorizationUri, mode: LaunchMode.externalApplication)) {
        throw StateError('Could not open the browser for Google sign-in.');
      }

      final callback = await server.first.timeout(const Duration(minutes: 3));
      final query = callback.uri.queryParameters;
      final returnedState = query['state'];
      final code = query['code'];
      final oauthError = query['error'];

      callback.response
        ..statusCode = oauthError == null && code != null ? HttpStatus.ok : HttpStatus.badRequest
        ..headers.contentType = ContentType.html
        ..write('<!doctype html><html><body><h3>${oauthError == null ? 'MannyPlay sign-in received. You can return to the app.' : 'Google sign-in was cancelled or denied.'}</h3></body></html>');
      await callback.response.close();

      if (returnedState != state) {
        throw StateError('Google sign-in state validation failed.');
      }
      if (oauthError != null) throw StateError('Google sign-in failed: $oauthError');
      if (code == null || code.isEmpty) throw StateError('Google did not return an authorization code.');

      final tokenResponse = await _client.post(
        Uri.parse(_tokenEndpoint),
        headers: const {'Content-Type': 'application/x-www-form-urlencoded'},
        body: {
          'client_id': _desktopClientId,
          if (_desktopClientSecret.isNotEmpty) 'client_secret': _desktopClientSecret,
          'code': code,
          'code_verifier': verifier,
          'grant_type': 'authorization_code',
          'redirect_uri': redirectUri,
        },
      );
      if (tokenResponse.statusCode < 200 || tokenResponse.statusCode >= 300) {
        // Google returns a useful OAuth error code/description (for example,
        // invalid_grant or redirect_uri_mismatch). Surface only those fields;
        // never include the authorization code or token response in the UI.
        String detail = '';
        try {
          final error = jsonDecode(tokenResponse.body);
          if (error is Map) {
            final code = error['error'];
            final description = error['error_description'];
            if (code is String && code.isNotEmpty) detail = ': $code';
            if (description is String && description.isNotEmpty) {
              detail = '$detail — $description';
            }
          }
        } catch (_) {
          // Keep the HTTP status if Google returned a non-JSON response.
        }
        throw StateError(
          'Google token exchange failed (HTTP ${tokenResponse.statusCode})$detail.',
        );
      }
      final tokens = jsonDecode(tokenResponse.body) as Map<String, dynamic>;
      final idToken = tokens['id_token'] as String?;
      if (idToken == null || idToken.isEmpty) {
        throw StateError('Google did not return an ID token.');
      }
      return firebaseAuth.signInWithGoogleIdToken(idToken);
    } finally {
      await server.close(force: true);
    }
  }

  String _randomUrlSafe(int bytes) {
    final random = Random.secure();
    return base64Url.encode(List<int>.generate(bytes, (_) => random.nextInt(256))).replaceAll('=', '');
  }

  @visibleForTesting
  void close() => _client.close();
}
