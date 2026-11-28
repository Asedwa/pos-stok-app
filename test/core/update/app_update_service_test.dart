import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pos_stok_app/core/update/app_update_service.dart';

void main() {
  test('AppVersion parses prefixes/suffixes and compares semantically', () {
    final v1 = AppVersion.tryParse('1.0.0');
    final v11 = AppVersion.tryParse('v1.1.0+5');
    final v2 = AppVersion.tryParse('V2.0.0-beta');

    expect(v1, const AppVersion(1, 0, 0));
    expect(v11, const AppVersion(1, 1, 0));
    expect(v2, const AppVersion(2, 0, 0));
    expect(v11!.isNewerThan(v1!), isTrue);
    expect(v2!.isNewerThan(v11), isTrue);
    expect(v1.isNewerThan(v11), isFalse);
    expect(AppVersion.tryParse('not-a-version'), isNull);
  });

  test('parseGitHubRelease selects .apk for Android and .exe for Windows', () {
    final payload = <String, dynamic>{
      'tag_name': 'v1.2.0',
      'body': 'Yeni barkod hızlandırması',
      'html_url': 'https://github.com/acme/pos-stok/releases/tag/v1.2.0',
      'assets': [
        {
          'name': 'pos-stok-android.apk',
          'browser_download_url':
              'https://github.com/acme/pos-stok/releases/download/v1.2.0/pos-stok-android.apk',
          'size': 25000000,
        },
        {
          'name': 'pos-stok-windows-setup.exe',
          'browser_download_url':
              'https://github.com/acme/pos-stok/releases/download/v1.2.0/pos-stok-windows-setup.exe',
          'size': 18000000,
        },
      ],
    };

    final androidRelease =
        parseGitHubRelease(payload, devicePlatform: 'android');
    expect(androidRelease, isNotNull);
    expect(androidRelease!.version, const AppVersion(1, 2, 0));
    expect(androidRelease.assetFileName, 'pos-stok-android.apk');
    expect(androidRelease.hasDirectInstaller, isTrue);

    final windowsRelease =
        parseGitHubRelease(payload, devicePlatform: 'windows');
    expect(windowsRelease, isNotNull);
    expect(windowsRelease!.assetFileName, 'pos-stok-windows-setup.exe');
    expect(windowsRelease.hasDirectInstaller, isTrue);
  });

  test('AppUpdateService.checkForUpdate reports updateAvailable, upToDate, notConfigured, and timeout', () async {
    final serviceAvailable = AppUpdateService(
      readCurrentVersion: () async => '1.0.0',
      fetchJson: (uri) async {
        expect(
          uri.toString(),
          'https://api.github.com/repos/acme/pos-stok/releases/latest',
        );
        return {
          'tag_name': 'v1.1.0',
          'body': 'Hata düzeltmeleri',
          'html_url': 'https://github.com/acme/pos-stok/releases/tag/v1.1.0',
          'assets': [
            {
              'name': 'app.apk',
              'browser_download_url': 'https://example.com/app.apk',
              'size': 1024,
            },
          ],
        };
      },
    );

    final unconfigured = await serviceAvailable.checkForUpdate(
      repoSlug: '',
      devicePlatform: 'android',
    );
    expect(unconfigured.status, UpdateStatus.notConfigured);

    final invalidSlug = await serviceAvailable.checkForUpdate(
      repoSlug: 'invalid-no-slash',
      devicePlatform: 'android',
    );
    expect(invalidSlug.status, UpdateStatus.error);

    final available = await serviceAvailable.checkForUpdate(
      repoSlug: 'acme/pos-stok',
      devicePlatform: 'android',
    );
    expect(available.status, UpdateStatus.updateAvailable);
    expect(available.release?.version, const AppVersion(1, 1, 0));

    final serviceUpToDate = AppUpdateService(
      readCurrentVersion: () async => '1.1.0',
      fetchJson: (_) async => {
        'tag_name': 'v1.1.0',
        'body': '',
        'html_url': 'https://github.com/acme/pos-stok/releases/tag/v1.1.0',
        'assets': const <dynamic>[],
      },
    );
    final upToDate = await serviceUpToDate.checkForUpdate(
      repoSlug: 'acme/pos-stok',
      devicePlatform: 'android',
    );
    expect(upToDate.status, UpdateStatus.upToDate);

    final serviceTimeout = AppUpdateService(
      readCurrentVersion: () async => '1.0.0',
      requestTimeout: const Duration(milliseconds: 20),
      fetchJson: (_) => Completer<Map<String, dynamic>>().future,
    );
    final timedOut = await serviceTimeout.checkForUpdate(
      repoSlug: 'acme/pos-stok',
      devicePlatform: 'android',
    );
    expect(timedOut.status, UpdateStatus.error);
  });

  test('UpdateRepoConfigStore persists configured slug on disk', () async {
    final dir = await Directory.systemTemp.createTemp('pos_update_cfg_');
    try {
      final store = UpdateRepoConfigStore(File('${dir.path}/repo.txt'));
      expect(await store.load(), kDefaultGitHubRepo);
      await store.save('myorg/pos-stok-app');
      expect(await store.load(), 'myorg/pos-stok-app');
    } finally {
      await dir.delete(recursive: true);
    }
  });
}
