import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:url_launcher/url_launcher.dart';

/// Google Drive hidden app-data folder scope (least-privilege access).
const String kGoogleDriveAppDataScope =
    'https://www.googleapis.com/auth/drive.appdata';

/// Build-time optional Google Desktop OAuth credentials for Windows.
const String kDefaultGoogleDesktopClientId = String.fromEnvironment(
  'GOOGLE_DESKTOP_CLIENT_ID',
  defaultValue: '',
);
const String kDefaultGoogleDesktopClientSecret = String.fromEnvironment(
  'GOOGLE_DESKTOP_CLIENT_SECRET',
  defaultValue: '',
);

/// Active Google Drive OAuth session.
class GoogleDriveSession {
  const GoogleDriveSession({
    required this.email,
    required this.accessToken,
    this.refreshToken,
    this.expiresAt,
  });

  final String email;
  final String accessToken;
  final String? refreshToken;
  final DateTime? expiresAt;

  bool get isExpired {
    if (expiresAt == null) return false;
    return DateTime.now().isAfter(
      expiresAt!.subtract(const Duration(minutes: 2)),
    );
  }

  Map<String, dynamic> toMap() => {
        'email': email,
        'accessToken': accessToken,
        'refreshToken': refreshToken,
        'expiresAt': expiresAt?.toIso8601String(),
      };

  factory GoogleDriveSession.fromMap(Map<String, dynamic> map) {
    final rawExpiry = map['expiresAt'] as String?;
    return GoogleDriveSession(
      email: (map['email'] as String?) ?? '',
      accessToken: (map['accessToken'] as String?) ?? '',
      refreshToken: map['refreshToken'] as String?,
      expiresAt: rawExpiry == null ? null : DateTime.tryParse(rawExpiry),
    );
  }
}

/// Persisted Desktop OAuth configuration (`clientId` + `clientSecret`) for Windows.
class GoogleDriveDesktopConfig {
  const GoogleDriveDesktopConfig({
    this.clientId = kDefaultGoogleDesktopClientId,
    this.clientSecret = kDefaultGoogleDesktopClientSecret,
  });

  final String clientId;
  final String clientSecret;

  bool get isConfigured => clientId.trim().isNotEmpty;

  Map<String, dynamic> toMap() => {
        'clientId': clientId.trim(),
        'clientSecret': clientSecret.trim(),
      };

  factory GoogleDriveDesktopConfig.fromMap(Map<String, dynamic> map) {
    return GoogleDriveDesktopConfig(
      clientId: (map['clientId'] as String?) ?? kDefaultGoogleDesktopClientId,
      clientSecret: (map['clientSecret'] as String?) ??
          kDefaultGoogleDesktopClientSecret,
    );
  }
}

/// Cross-platform Google Drive authentication service:
/// - **Android:** Uses native `google_sign_in` (Google Play Services).
/// - **Windows / Desktop:** Uses standard OAuth 2.0 loopback redirect (`127.0.0.1`)
///   with persisted refresh token so the user signs in once.
class GoogleDriveAuthService {
  GoogleDriveAuthService({
    this.tokenFile,
    this.desktopConfigFile,
  });

  final File? tokenFile;
  final File? desktopConfigFile;

  bool _androidInitialized = false;
  GoogleSignInAccount? _androidAccount;
  GoogleDriveSession? _cachedSession;
  GoogleDriveDesktopConfig _desktopConfig = const GoogleDriveDesktopConfig();

  GoogleDriveSession? get currentSession => _cachedSession;
  GoogleDriveDesktopConfig get desktopConfig => _desktopConfig;

  bool get _isAndroid => defaultTargetPlatform == TargetPlatform.android;

  Future<void> _ensureAndroidInit() async {
    if (_androidInitialized) return;
    await GoogleSignIn.instance.initialize();
    _androidInitialized = true;
  }

  /// Loads saved desktop OAuth config (if any) and restores a prior session silently.
  Future<GoogleDriveSession?> restoreSession() async {
    await loadDesktopConfig();

    if (_isAndroid) {
      try {
        await _ensureAndroidInit();
        final account =
            await GoogleSignIn.instance.attemptLightweightAuthentication();
        if (account == null) return null;
        _androidAccount = account;
        final auth = await account.authorizationClient.authorizationForScopes(
          const [kGoogleDriveAppDataScope],
        );
        if (auth == null) return null;
        _cachedSession = GoogleDriveSession(
          email: account.email,
          accessToken: auth.accessToken,
        );
        return _cachedSession;
      } on Object {
        return null;
      }
    }

    // Desktop: restore token file and refresh if expired.
    final stored = await _readStoredToken();
    if (stored == null) return null;
    if (!stored.isExpired && stored.accessToken.isNotEmpty) {
      _cachedSession = stored;
      return stored;
    }
    if (stored.refreshToken != null &&
        stored.refreshToken!.isNotEmpty &&
        _desktopConfig.isConfigured) {
      try {
        final refreshed = await _refreshDesktopToken(stored);
        _cachedSession = refreshed;
        await _writeStoredToken(refreshed);
        return refreshed;
      } on Object {
        return null;
      }
    }
    return null;
  }

  Future<GoogleDriveDesktopConfig> loadDesktopConfig() async {
    final file = desktopConfigFile;
    if (file == null || !await file.exists()) {
      return _desktopConfig;
    }
    try {
      final raw = await file.readAsString();
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      _desktopConfig = GoogleDriveDesktopConfig.fromMap(decoded);
    } on Object {
      // Keep default config on parse error.
    }
    return _desktopConfig;
  }

  Future<void> saveDesktopConfig(GoogleDriveDesktopConfig config) async {
    _desktopConfig = config;
    final file = desktopConfigFile;
    if (file == null) return;
    if (!await file.parent.exists()) {
      await file.parent.create(recursive: true);
    }
    await file.writeAsString(jsonEncode(config.toMap()), flush: true);
  }

  /// Interactive sign-in requesting `drive.appdata` permission.
  Future<GoogleDriveSession> signIn() async {
    if (_isAndroid) {
      await _ensureAndroidInit();
      final account = await GoogleSignIn.instance.authenticate(
        scopeHint: const [kGoogleDriveAppDataScope],
      );
      _androidAccount = account;
      final auth = await account.authorizationClient.authorizeScopes(
        const [kGoogleDriveAppDataScope],
      );
      final session = GoogleDriveSession(
        email: account.email,
        accessToken: auth.accessToken,
      );
      _cachedSession = session;
      return session;
    }

    // Windows / Desktop OAuth 2.0 loopback flow.
    await loadDesktopConfig();
    if (!_desktopConfig.isConfigured) {
      throw StateError(
        'Windows için Google OAuth Client ID tanımlı değil. Ayarlar bölümünden Google Cloud Desktop Client ID bilgisini girin.',
      );
    }

    final session = await _signInDesktopLoopback(_desktopConfig);
    _cachedSession = session;
    await _writeStoredToken(session);
    return session;
  }

  /// Returns a fresh, valid access token or `null` if not signed in.
  Future<String?> getValidAccessToken() async {
    if (_isAndroid) {
      final account = _androidAccount;
      if (account == null) {
        final restored = await restoreSession();
        return restored?.accessToken;
      }
      final auth = await account.authorizationClient.authorizationForScopes(
            const [kGoogleDriveAppDataScope],
          ) ??
          await account.authorizationClient.authorizeScopes(
            const [kGoogleDriveAppDataScope],
          );
      _cachedSession = GoogleDriveSession(
        email: account.email,
        accessToken: auth.accessToken,
      );
      return auth.accessToken;
    }

    final current = _cachedSession ?? await restoreSession();
    if (current == null) return null;
    if (!current.isExpired && current.accessToken.isNotEmpty) {
      return current.accessToken;
    }
    if (current.refreshToken != null &&
        current.refreshToken!.isNotEmpty &&
        _desktopConfig.isConfigured) {
      final refreshed = await _refreshDesktopToken(current);
      _cachedSession = refreshed;
      await _writeStoredToken(refreshed);
      return refreshed.accessToken;
    }
    return null;
  }

  Future<void> signOut() async {
    _cachedSession = null;
    _androidAccount = null;
    if (_isAndroid) {
      try {
        await _ensureAndroidInit();
        await GoogleSignIn.instance.signOut();
      } on Object {
        // Ignore sign-out errors if already signed out.
      }
    }
    final file = tokenFile;
    if (file != null && await file.exists()) {
      await file.delete();
    }
  }

  Future<GoogleDriveSession> _signInDesktopLoopback(
    GoogleDriveDesktopConfig config,
  ) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final redirectUri = 'http://127.0.0.1:${server.port}';
    final authUri = Uri.https('accounts.google.com', '/o/oauth2/v2/auth', {
      'client_id': config.clientId.trim(),
      'redirect_uri': redirectUri,
      'response_type': 'code',
      'scope': '$kGoogleDriveAppDataScope email',
      'access_type': 'offline',
      'prompt': 'consent',
    });

    final launched = await launchUrl(
      authUri,
      mode: LaunchMode.externalApplication,
    );
    if (!launched) {
      await server.close(force: true);
      throw StateError('Tarayıcı açılamadı.');
    }

    try {
      final request = await server.first.timeout(const Duration(minutes: 3));
      final code = request.uri.queryParameters['code'];
      final error = request.uri.queryParameters['error'];

      request.response.headers.contentType = ContentType.html;
      if (code != null && code.isNotEmpty) {
        request.response.write(
          '<html><body style="font-family:sans-serif;text-align:center;padding:40px">'
          '<h2>Google Drive Bağlandı</h2>'
          '<p>Bu pencereyi kapatıp POS &amp; Stok uygulamasına dönebilirsiniz.</p>'
          '</body></html>',
        );
      } else {
        request.response.write(
          '<html><body style="font-family:sans-serif;text-align:center;padding:40px">'
          '<h2>Bağlantı İptal Edildi</h2>'
          '<p>Hata: ${error ?? 'Bilinmiyor'}</p>'
          '</body></html>',
        );
      }
      await request.response.close();

      if (code == null || code.isEmpty) {
        throw StateError(
          'Google oturum açma iptal edildi (${error ?? 'kod alınamadı'}).',
        );
      }

      return await _exchangeCodeForToken(
        code: code,
        redirectUri: redirectUri,
        config: config,
      );
    } finally {
      await server.close(force: true);
    }
  }

  Future<GoogleDriveSession> _exchangeCodeForToken({
    required String code,
    required String redirectUri,
    required GoogleDriveDesktopConfig config,
  }) async {
    final bodyParams = <String, String>{
      'code': code,
      'client_id': config.clientId.trim(),
      'redirect_uri': redirectUri,
      'grant_type': 'authorization_code',
    };
    if (config.clientSecret.trim().isNotEmpty) {
      bodyParams['client_secret'] = config.clientSecret.trim();
    }

    final tokenJson = await _postForm(
      Uri.parse('https://oauth2.googleapis.com/token'),
      bodyParams,
    );
    final accessToken = tokenJson['access_token'] as String? ?? '';
    final refreshToken = tokenJson['refresh_token'] as String?;
    final expiresIn = (tokenJson['expires_in'] as num?)?.toInt() ?? 3600;
    if (accessToken.isEmpty) {
      throw StateError('Google erişim belirteci (access_token) alınamadı.');
    }

    final email = await _fetchUserEmail(accessToken);
    return GoogleDriveSession(
      email: email,
      accessToken: accessToken,
      refreshToken: refreshToken,
      expiresAt: DateTime.now().add(Duration(seconds: expiresIn)),
    );
  }

  Future<GoogleDriveSession> _refreshDesktopToken(
    GoogleDriveSession prior,
  ) async {
    final bodyParams = <String, String>{
      'client_id': _desktopConfig.clientId.trim(),
      'refresh_token': prior.refreshToken!,
      'grant_type': 'refresh_token',
    };
    if (_desktopConfig.clientSecret.trim().isNotEmpty) {
      bodyParams['client_secret'] = _desktopConfig.clientSecret.trim();
    }

    final tokenJson = await _postForm(
      Uri.parse('https://oauth2.googleapis.com/token'),
      bodyParams,
    );
    final accessToken = tokenJson['access_token'] as String? ?? '';
    final expiresIn = (tokenJson['expires_in'] as num?)?.toInt() ?? 3600;
    if (accessToken.isEmpty) {
      throw StateError('Google oturumu yenilenemedi.');
    }
    return GoogleDriveSession(
      email: prior.email,
      accessToken: accessToken,
      refreshToken: prior.refreshToken,
      expiresAt: DateTime.now().add(Duration(seconds: expiresIn)),
    );
  }

  Future<String> _fetchUserEmail(String accessToken) async {
    final client = HttpClient();
    try {
      final req = await client.getUrl(
        Uri.parse('https://www.googleapis.com/oauth2/v2/userinfo'),
      );
      req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $accessToken');
      final res = await req.close();
      final body = await res.transform(utf8.decoder).join();
      if (res.statusCode >= 200 && res.statusCode < 300) {
        final decoded = jsonDecode(body) as Map<String, dynamic>;
        return (decoded['email'] as String?) ?? 'Google Hesabı';
      }
      return 'Google Hesabı';
    } on Object {
      return 'Google Hesabı';
    } finally {
      client.close(force: true);
    }
  }

  Future<Map<String, dynamic>> _postForm(
    Uri uri,
    Map<String, String> fields,
  ) async {
    final client = HttpClient();
    try {
      final req = await client.postUrl(uri);
      req.headers.contentType = ContentType(
        'application',
        'x-www-form-urlencoded',
        charset: 'utf-8',
      );
      req.write(Uri(queryParameters: fields).query);
      final res = await req.close();
      final body = await res.transform(utf8.decoder).join();
      final decoded = jsonDecode(body);
      if (res.statusCode < 200 || res.statusCode >= 300) {
        final errDesc = decoded is Map ? decoded['error_description'] : body;
        throw HttpException('Google OAuth hatası: $errDesc');
      }
      return Map<String, dynamic>.from(decoded as Map);
    } finally {
      client.close(force: true);
    }
  }

  Future<GoogleDriveSession?> _readStoredToken() async {
    final file = tokenFile;
    if (file == null || !await file.exists()) return null;
    try {
      final raw = await file.readAsString();
      return GoogleDriveSession.fromMap(
        jsonDecode(raw) as Map<String, dynamic>,
      );
    } on Object {
      return null;
    }
  }

  Future<void> _writeStoredToken(GoogleDriveSession session) async {
    final file = tokenFile;
    if (file == null) return;
    if (!await file.parent.exists()) {
      await file.parent.create(recursive: true);
    }
    await file.writeAsString(jsonEncode(session.toMap()), flush: true);
  }
}
