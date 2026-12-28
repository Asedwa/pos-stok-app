import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pos_stok_app/core/sync/google_drive_auth.dart';
import 'package:pos_stok_app/core/sync/google_drive_exception.dart';

void main() {
  late Directory dir;
  late HttpServer google;
  late Map<String, String> tokenRequest;
  late (int, Map<String, dynamic>) tokenResponse;
  late Uri openedUrl;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('pos_drive_auth_');
    tokenRequest = {};
    tokenResponse = (
      200,
      {
        'access_token': 'access-1',
        'refresh_token': 'refresh-1',
        'expires_in': 3600,
        'scope': 'openid $kGoogleDriveAppDataScope',
      },
    );
    google = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    google.listen((request) async {
      request.response.headers.contentType = ContentType.json;
      if (request.uri.path == '/token') {
        tokenRequest =
            Uri.splitQueryString(await utf8.decoder.bind(request).join());
        request.response.statusCode = tokenResponse.$1;
        request.response.write(jsonEncode(tokenResponse.$2));
      } else {
        request.response.write('{"email":"dukkan@example.com"}');
      }
      await request.response.close();
    });
  });
  tearDown(() async {
    await google.close(force: true);
    await dir.delete(recursive: true);
  });

  Future<int> visit(Uri url) async {
    final client = HttpClient();
    final response = await (await client.getUrl(url)).close();
    await response.drain<void>();
    client.close();
    return response.statusCode;
  }

  GoogleDriveAuthService service({
    Future<void> Function(Uri redirect, String state)? user,
    GoogleDriveDesktopConfig embedded =
        const GoogleDriveDesktopConfig(clientId: 'client-1'),
  }) {
    final base = Uri.parse('http://127.0.0.1:${google.port}');
    return GoogleDriveAuthService(
      tokenFile: File('${dir.path}/token.json'),
      desktopConfigFile: File('${dir.path}/config.json'),
      embeddedConfig: embedded,
      tokenEndpoint: base.replace(path: '/token'),
      userInfoEndpoint: base.replace(path: '/me'),
      openBrowser: (url) async {
        openedUrl = url;
        final redirect = Uri.parse(url.queryParameters['redirect_uri']!);
        final state = url.queryParameters['state']!;
        unawaited(
          user?.call(redirect, state) ??
              visit(
                redirect.replace(
                  queryParameters: {'code': 'code-1', 'state': state},
                ),
              ),
        );
        return true;
      },
    );
  }

  Matcher failsWith(String text) => throwsA(
        isA<GoogleDriveException>()
            .having((e) => e.toString(), 'message', contains(text)),
      );

  test('signs in with PKCE and keeps the session across restarts', () async {
    final session = await service().signIn();
    expect(session.email, 'dukkan@example.com');
    expect(tokenRequest['code'], 'code-1');
    expect(
      openedUrl.queryParameters['code_challenge'],
      base64UrlEncode(
        sha256.convert(ascii.encode(tokenRequest['code_verifier']!)).bytes,
      ).replaceAll('=', ''),
    );
    expect(await service().getValidAccessToken(), 'access-1');
  });

  test('ignores favicon and foreign redirects while waiting', () async {
    final statuses = <int>[];
    final session = await service(
      user: (redirect, state) async {
        statuses
          ..add(await visit(redirect.replace(path: '/favicon.ico')))
          ..add(
            await visit(
              redirect.replace(
                queryParameters: {'code': 'evil', 'state': 'x'},
              ),
            ),
          );
        await visit(
          redirect.replace(
            queryParameters: {'code': 'code-2', 'state': state},
          ),
        );
      },
    ).signIn();
    expect(statuses, [404, 404]);
    expect(tokenRequest['code'], 'code-2');
    expect(session.accessToken, 'access-1');
  });

  test('explains cancelled sign-in and an unticked Drive permission', () async {
    await expectLater(
      service(
        user: (redirect, state) => visit(
          redirect.replace(
            queryParameters: {'error': 'access_denied', 'state': state},
          ),
        ),
      ).signIn(),
      failsWith('iptal edildi'),
    );
    tokenResponse.$2['scope'] = 'openid';
    final auth = service();
    await expectLater(auth.signIn(), failsWith('Drive izni verilmedi'));
    expect(auth.currentSession, isNull);
  });

  test('a client typed into an older version never beats the built-in one',
      () async {
    await File('${dir.path}/config.json')
        .writeAsString('{"clientId":"yanlis","clientSecret":"x"}');
    await service().signIn();
    expect(tokenRequest['client_id'], 'client-1');
  });

  test('release without a client id says so', () async {
    await expectLater(
      service(embedded: const GoogleDriveDesktopConfig(clientId: '')).signIn(),
      failsWith('bağlantı kimliği yok'),
    );
  });

  group('expired access token', () {
    setUp(() async {
      await File('${dir.path}/token.json').writeAsString(
        jsonEncode(
          GoogleDriveSession(
            email: 'dukkan@example.com',
            accessToken: 'old',
            refreshToken: 'refresh-1',
            expiresAt: DateTime.now().subtract(const Duration(hours: 1)),
          ).toMap(),
        ),
      );
    });

    test('is renewed', () async {
      expect(await service().getValidAccessToken(), 'access-1');
      expect(tokenRequest['grant_type'], 'refresh_token');
    });

    test('stays connected when offline', () async {
      final auth = service();
      await google.close(force: true);
      await expectLater(auth.getValidAccessToken(), throwsA(anything));
      expect(auth.currentSession?.email, 'dukkan@example.com');
    });

    test('asks to reconnect when Google revoked it', () async {
      tokenResponse = (400, {'error': 'invalid_grant'});
      final auth = service();
      await expectLater(
        auth.getValidAccessToken(),
        failsWith('yeniden bağlayın'),
      );
      expect(await auth.restoreSession(), isNull);
    });
  });
}
