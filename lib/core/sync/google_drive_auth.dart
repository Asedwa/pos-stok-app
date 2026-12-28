import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:pos_stok_app/core/sync/google_drive_exception.dart';
import 'package:url_launcher/url_launcher.dart';

/// Google Drive hidden app-data folder scope (least-privilege access).
const String kGoogleDriveAppDataScope =
    'https://www.googleapis.com/auth/drive.appdata';

/// OAuth client of type "Desktop app" compiled into releases by CI. Google does
/// not treat a desktop client's secret as confidential.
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

/// Cross-platform Google Drive authentication service for both **Android** and
/// **Windows** using standard OAuth 2.0 loopback redirect (`127.0.0.1`) with
/// persisted refresh token (one single Desktop OAuth Client ID works on both
/// platforms without SHA-1 / release-keystore mismatches).
class GoogleDriveAuthService {
  GoogleDriveAuthService({
    this.tokenFile,
    this.desktopConfigFile,
    this.embeddedConfig = const GoogleDriveDesktopConfig(),
    Future<bool> Function(Uri url)? openBrowser,
    Uri? tokenEndpoint,
    Uri? userInfoEndpoint,
  })  : _desktopConfig = embeddedConfig,
        _openBrowser = openBrowser ?? _openExternalBrowser,
        _tokenEndpoint =
            tokenEndpoint ?? Uri.parse('https://oauth2.googleapis.com/token'),
        _userInfoEndpoint = userInfoEndpoint ??
            Uri.parse('https://www.googleapis.com/oauth2/v2/userinfo');

  static Future<bool> _openExternalBrowser(Uri url) =>
      launchUrl(url, mode: LaunchMode.externalApplication);

  final File? tokenFile;
  final File? desktopConfigFile;

  /// Client shipped with the app. When present it is always used, so a client
  /// typed in by hand in an older version cannot get in the way.
  final GoogleDriveDesktopConfig embeddedConfig;

  final Future<bool> Function(Uri url) _openBrowser;
  final Uri _tokenEndpoint;
  final Uri _userInfoEndpoint;

  GoogleDriveSession? _cachedSession;
  GoogleDriveDesktopConfig _desktopConfig;

  GoogleDriveSession? get currentSession => _cachedSession;
  GoogleDriveDesktopConfig get desktopConfig => _desktopConfig;

  /// Loads the saved session, or returns `null` when no account is connected.
  ///
  /// Works offline: an expired token is renewed by [getValidAccessToken].
  Future<GoogleDriveSession?> restoreSession() async {
    if (_cachedSession != null) return _cachedSession;
    await loadDesktopConfig();
    return _cachedSession = await _readStoredToken();
  }

  Future<GoogleDriveDesktopConfig> loadDesktopConfig() async {
    final file = desktopConfigFile;
    if (embeddedConfig.isConfigured || file == null || !await file.exists()) {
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

  /// Interactive sign-in requesting `drive.appdata` permission via system browser.
  Future<GoogleDriveSession> signIn() async {
    await loadDesktopConfig();
    if (!_desktopConfig.isConfigured) {
      throw GoogleDriveException(
        'Bu sürümde Google bağlantı kimliği yok. Google Cloud Console\'dan '
        '"Desktop app" türünde bir OAuth Client ID oluşturup yukarıdaki kutuya girin.',
      );
    }

    final session = await _signInDesktopLoopback(_desktopConfig);
    _cachedSession = session;
    await _writeStoredToken(session);
    return session;
  }

  /// Returns a fresh, valid access token or `null` if not signed in.
  Future<String?> getValidAccessToken() async {
    final current = await restoreSession();
    if (current == null) return null;
    if (!current.isExpired && current.accessToken.isNotEmpty) {
      return current.accessToken;
    }
    if ((current.refreshToken ?? '').isEmpty || !_desktopConfig.isConfigured) {
      await signOut();
      throw GoogleDriveException(_reconnectMessage);
    }
    final refreshed = await _refreshDesktopToken(current);
    _cachedSession = refreshed;
    await _writeStoredToken(refreshed);
    return refreshed.accessToken;
  }

  static const String _reconnectMessage =
      'Google oturumu sona ermiş. Google hesabınızı yeniden bağlayın.';

  Future<void> signOut() async {
    _cachedSession = null;
    final file = tokenFile;
    if (file != null && await file.exists()) {
      await file.delete();
    }
  }

  static String _randomToken() {
    final random = Random.secure();
    return base64UrlEncode(List.generate(48, (_) => random.nextInt(256)));
  }

  Future<GoogleDriveSession> _signInDesktopLoopback(
    GoogleDriveDesktopConfig config,
  ) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    try {
      final redirectUri = 'http://127.0.0.1:${server.port}';
      final state = _randomToken();
      final codeVerifier = _randomToken();
      final codeChallenge =
          base64UrlEncode(sha256.convert(ascii.encode(codeVerifier)).bytes)
              .replaceAll('=', '');
      final authUri = Uri.https('accounts.google.com', '/o/oauth2/v2/auth', {
        'client_id': config.clientId.trim(),
        'redirect_uri': redirectUri,
        'response_type': 'code',
        'scope': '$kGoogleDriveAppDataScope email',
        'access_type': 'offline',
        'prompt': 'consent',
        'state': state,
        'code_challenge': codeChallenge,
        'code_challenge_method': 'S256',
      });

      if (!await _openBrowser(authUri)) {
        throw GoogleDriveException('Tarayıcı açılamadı.');
      }

      final code = await _waitForCode(server, state).timeout(
        const Duration(minutes: 3),
        onTimeout: () => throw GoogleDriveException(
          'Google girişi 3 dakika içinde tamamlanmadı. Yeniden deneyin.',
        ),
      );
      return await _exchangeCodeForToken(
        code: code,
        codeVerifier: codeVerifier,
        redirectUri: redirectUri,
        config: config,
      );
    } finally {
      await server.close(force: true);
    }
  }

  /// Waits for Google's redirect, ignoring anything else the browser requests
  /// (such as a favicon) and redirects that this sign-in did not start.
  Future<String> _waitForCode(HttpServer server, String state) async {
    await for (final request in server) {
      final query = request.uri.queryParameters;
      final code = query['code'] ?? '';
      final error = query['error'];
      if (query['state'] != state || (code.isEmpty && error == null)) {
        request.response.statusCode = HttpStatus.notFound;
        await request.response.close();
        continue;
      }

      final connected = code.isNotEmpty;
      request.response.headers.contentType = ContentType.html;
      request.response.write(
        '<html><head><meta name="viewport" content="width=device-width"></head>'
        '<body style="font-family:sans-serif;text-align:center;padding:40px">'
        '<h2>${connected ? 'Giriş tamamlandı' : 'Giriş iptal edildi'}</h2>'
        '<p>Bu sayfayı kapatıp POS &amp; Stok uygulamasına dönün.</p>'
        '</body></html>',
      );
      await request.response.close();
      if (connected) return code;
      throw GoogleDriveException(
        error == 'access_denied'
            ? 'Google girişi iptal edildi veya bu hesaba izin verilmedi.'
            : 'Google girişi tamamlanamadı ($error).',
      );
    }
    throw GoogleDriveException('Google girişi tamamlanamadı.');
  }

  Future<GoogleDriveSession> _exchangeCodeForToken({
    required String code,
    required String codeVerifier,
    required String redirectUri,
    required GoogleDriveDesktopConfig config,
  }) async {
    final bodyParams = <String, String>{
      'code': code,
      'code_verifier': codeVerifier,
      'client_id': config.clientId.trim(),
      'redirect_uri': redirectUri,
      'grant_type': 'authorization_code',
    };
    if (config.clientSecret.trim().isNotEmpty) {
      bodyParams['client_secret'] = config.clientSecret.trim();
    }

    final tokenJson = await _postForm(
      _tokenEndpoint,
      bodyParams,
    );
    final accessToken = tokenJson['access_token'] as String? ?? '';
    final refreshToken = tokenJson['refresh_token'] as String?;
    final expiresIn = (tokenJson['expires_in'] as num?)?.toInt() ?? 3600;
    if (accessToken.isEmpty) {
      throw GoogleDriveException('Google erişim izni alınamadı.');
    }
    // Google lets the user leave individual permissions unticked.
    final granted = (tokenJson['scope'] as String? ?? '').split(' ');
    if (!granted.contains(kGoogleDriveAppDataScope)) {
      throw GoogleDriveException(
        'Drive izni verilmedi. Yeniden bağlanın ve Google sayfasında '
        'Google Drive kutusunu işaretleyin.',
      );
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
      _tokenEndpoint,
      bodyParams,
    );
    final accessToken = tokenJson['access_token'] as String? ?? '';
    final expiresIn = (tokenJson['expires_in'] as num?)?.toInt() ?? 3600;
    if (accessToken.isEmpty) {
      throw GoogleDriveException('Google oturumu yenilenemedi.');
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
        _userInfoEndpoint,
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
        final code = decoded is Map ? decoded['error'] : null;
        // Revoked, expired, or issued to a different OAuth client.
        if ((code == 'invalid_grant' || code == 'unauthorized_client') &&
            fields.containsKey('refresh_token')) {
          await signOut();
          throw GoogleDriveException(_reconnectMessage);
        }
        final detail = decoded is Map ? decoded['error_description'] : null;
        throw GoogleDriveException(
          'Google girişi reddetti: ${detail ?? code ?? 'HTTP ${res.statusCode}'}',
        );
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
