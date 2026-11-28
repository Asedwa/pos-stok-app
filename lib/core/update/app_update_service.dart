import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:open_filex/open_filex.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';

/// Build-time default GitHub repository slug (`owner/repo`) passed via
/// `--dart-define=GITHUB_REPO=owner/repo`.
const String kDefaultGitHubRepo = String.fromEnvironment(
  'GITHUB_REPO',
  defaultValue: 'Asedwa/pos-stok-app',
);

/// Parsed semantic version (`major.minor.patch`) supporting `v` prefixes and
/// `+build` / `-prerelease` suffixes.
class AppVersion implements Comparable<AppVersion> {
  const AppVersion(this.major, this.minor, this.patch);

  final int major;
  final int minor;
  final int patch;

  static AppVersion? tryParse(String raw) {
    var cleaned = raw.trim();
    if (cleaned.startsWith('v') || cleaned.startsWith('V')) {
      cleaned = cleaned.substring(1);
    }
    final plusIndex = cleaned.indexOf('+');
    if (plusIndex >= 0) {
      cleaned = cleaned.substring(0, plusIndex);
    }
    final dashIndex = cleaned.indexOf('-');
    if (dashIndex >= 0) {
      cleaned = cleaned.substring(0, dashIndex);
    }
    final parts = cleaned.split('.');
    if (parts.isEmpty || parts.length > 3) {
      return null;
    }
    final major = int.tryParse(parts[0]);
    final minor = parts.length > 1 ? int.tryParse(parts[1]) : 0;
    final patch = parts.length > 2 ? int.tryParse(parts[2]) : 0;
    if (major == null || minor == null || patch == null) {
      return null;
    }
    if (major < 0 || minor < 0 || patch < 0) {
      return null;
    }
    return AppVersion(major, minor, patch);
  }

  bool isNewerThan(AppVersion other) => compareTo(other) > 0;

  @override
  int compareTo(AppVersion other) {
    if (major != other.major) return major.compareTo(other.major);
    if (minor != other.minor) return minor.compareTo(other.minor);
    return patch.compareTo(other.patch);
  }

  @override
  String toString() => '$major.$minor.$patch';

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is AppVersion &&
        other.major == major &&
        other.minor == minor &&
        other.patch == patch;
  }

  @override
  int get hashCode => Object.hash(major, minor, patch);
}

/// Metadata extracted from a GitHub Release for the active platform.
class ReleaseInfo {
  const ReleaseInfo({
    required this.version,
    required this.tagName,
    required this.releaseNotes,
    required this.htmlUrl,
    this.assetDownloadUrl,
    this.assetFileName,
    this.assetSizeBytes,
  });

  final AppVersion version;
  final String tagName;
  final String releaseNotes;
  final String htmlUrl;
  final String? assetDownloadUrl;
  final String? assetFileName;
  final int? assetSizeBytes;

  bool get hasDirectInstaller =>
      assetDownloadUrl != null && assetDownloadUrl!.isNotEmpty;
}

enum UpdateStatus {
  upToDate,
  updateAvailable,
  notConfigured,
  error,
}

/// Result of checking GitHub Releases for a newer application version.
class UpdateCheckResult {
  const UpdateCheckResult({
    required this.status,
    required this.currentVersion,
    this.release,
    this.errorMessage,
  });

  final UpdateStatus status;
  final String currentVersion;
  final ReleaseInfo? release;
  final String? errorMessage;
}

/// Parses a GitHub Releases API JSON response and selects the best installer
/// asset for [devicePlatform] (`'android'` -> `.apk`, `'windows'` -> `.exe`/`.msix`/`.zip`).
ReleaseInfo? parseGitHubRelease(
  Map<String, dynamic> json, {
  required String devicePlatform,
}) {
  final tagName = (json['tag_name'] as String?)?.trim() ?? '';
  final version = AppVersion.tryParse(tagName);
  if (version == null) {
    return null;
  }

  final rawAssets = json['assets'] as List<dynamic>? ?? const [];
  final assets = rawAssets
      .whereType<Map>()
      .map((e) => Map<String, dynamic>.from(e))
      .toList();

  Map<String, dynamic>? chosen;
  if (devicePlatform == 'android') {
    chosen = _pickFirstMatching(assets, (name) => name.endsWith('.apk'));
  } else if (devicePlatform == 'windows') {
    chosen = _pickFirstMatching(assets, (name) => name.endsWith('.exe')) ??
        _pickFirstMatching(assets, (name) => name.endsWith('.msix')) ??
        _pickFirstMatching(assets, (name) => name.endsWith('.zip'));
  }

  return ReleaseInfo(
    version: version,
    tagName: tagName,
    releaseNotes: ((json['body'] as String?) ?? '').trim(),
    htmlUrl: (json['html_url'] as String?) ?? '',
    assetDownloadUrl: chosen?['browser_download_url'] as String?,
    assetFileName: chosen?['name'] as String?,
    assetSizeBytes: (chosen?['size'] as num?)?.toInt(),
  );
}

Map<String, dynamic>? _pickFirstMatching(
  List<Map<String, dynamic>> assets,
  bool Function(String lowerName) predicate,
) {
  for (final asset in assets) {
    final name = (asset['name'] as String?)?.toLowerCase() ?? '';
    if (predicate(name)) {
      return asset;
    }
  }
  return null;
}

/// Normalizes a GitHub repository input so full URLs like
/// `https://github.com/owner/repo` or `github.com/owner/repo.git` become `owner/repo`.
String normalizeGitHubRepoSlug(String raw) {
  var value = raw.trim();
  if (value.isEmpty) return '';
  value = value.replaceFirst(RegExp(r'^https?://', caseSensitive: false), '');
  value = value.replaceFirst(RegExp(r'^www\.', caseSensitive: false), '');
  value = value.replaceFirst(RegExp(r'^github\.com/', caseSensitive: false), '');
  while (value.endsWith('/')) {
    value = value.substring(0, value.length - 1);
  }
  value = value.replaceFirst(RegExp(r'\.git$', caseSensitive: false), '');
  final parts = value.split('/');
  if (parts.length >= 2) {
    return '${parts[0]}/${parts[1]}';
  }
  return value;
}

/// Validates a GitHub `owner/repo` slug.
bool isValidGitHubRepoSlug(String raw) {
  final trimmed = normalizeGitHubRepoSlug(raw);
  final parts = trimmed.split('/');
  if (parts.length != 2) return false;
  final segmentPattern = RegExp(r'^[A-Za-z0-9_.-]+$');
  return segmentPattern.hasMatch(parts[0]) && segmentPattern.hasMatch(parts[1]);
}

typedef JsonGetFetcher = Future<Map<String, dynamic>> Function(Uri uri);

/// GitHub Releases auto-update checker and platform installer for Android & Windows.
class AppUpdateService {
  AppUpdateService({
    JsonGetFetcher? fetchJson,
    Future<String> Function()? readCurrentVersion,
    this.requestTimeout = const Duration(seconds: 10),
  })  : _fetchJson = fetchJson ?? _defaultFetchJson,
        _readCurrentVersion = readCurrentVersion ?? _defaultReadCurrentVersion;

  final JsonGetFetcher _fetchJson;
  final Future<String> Function() _readCurrentVersion;
  final Duration requestTimeout;

  static Future<String> _defaultReadCurrentVersion() async {
    final info = await PackageInfo.fromPlatform();
    return info.version;
  }

  static Future<Map<String, dynamic>> _defaultFetchJson(Uri uri) async {
    final client = HttpClient();
    try {
      final request = await client.getUrl(uri);
      request.headers.set(HttpHeaders.acceptHeader, 'application/vnd.github+json');
      request.headers.set(HttpHeaders.userAgentHeader, 'pos_stok_app');
      final response = await request.close();
      final body = await response.transform(utf8.decoder).join();
      if (response.statusCode == 404) {
        throw const HttpException(
          'GitHub deposu veya yayınlanmış sürüm (Release) bulunamadı.',
        );
      }
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw HttpException(
          'GitHub sunucusu hata döndürdü (HTTP ${response.statusCode}).',
        );
      }
      final decoded = jsonDecode(body);
      if (decoded is! Map<String, dynamic>) {
        throw const FormatException('Beklenmeyen GitHub API yanıtı.');
      }
      return decoded;
    } finally {
      client.close(force: true);
    }
  }

  /// Returns the running application's version string (e.g. `1.0.0`).
  Future<String> getCurrentVersion() async {
    try {
      return await _readCurrentVersion();
    } on Object {
      return '1.0.0';
    }
  }

  /// Checks GitHub `releases/latest` for [repoSlug] (`owner/repo`).
  Future<UpdateCheckResult> checkForUpdate({
    required String repoSlug,
    required String devicePlatform,
  }) async {
    final currentVersionStr = await getCurrentVersion();
    final trimmedSlug = normalizeGitHubRepoSlug(repoSlug);
    if (trimmedSlug.isEmpty) {
      return UpdateCheckResult(
        status: UpdateStatus.notConfigured,
        currentVersion: currentVersionStr,
        errorMessage:
            'GitHub deposu tanımlı değil. Ayarlar bölümünden "kullanici/repo" girin.',
      );
    }
    if (!isValidGitHubRepoSlug(trimmedSlug)) {
      return UpdateCheckResult(
        status: UpdateStatus.error,
        currentVersion: currentVersionStr,
        errorMessage:
            'Geçersiz GitHub depo formatı. Örnek: kullanici-adi/pos-stok-app',
      );
    }

    final currentVersion =
        AppVersion.tryParse(currentVersionStr) ?? const AppVersion(1, 0, 0);
    final uri =
        Uri.parse('https://api.github.com/repos/$trimmedSlug/releases/latest');

    try {
      final json = await _fetchJson(uri).timeout(requestTimeout);
      final release =
          parseGitHubRelease(json, devicePlatform: devicePlatform);
      if (release == null) {
        return UpdateCheckResult(
          status: UpdateStatus.error,
          currentVersion: currentVersionStr,
          errorMessage: 'Yayınlanan sürüm numarası okunamadı.',
        );
      }
      if (release.version.isNewerThan(currentVersion)) {
        return UpdateCheckResult(
          status: UpdateStatus.updateAvailable,
          currentVersion: currentVersionStr,
          release: release,
        );
      }
      return UpdateCheckResult(
        status: UpdateStatus.upToDate,
        currentVersion: currentVersionStr,
        release: release,
      );
    } on TimeoutException {
      return UpdateCheckResult(
        status: UpdateStatus.error,
        currentVersion: currentVersionStr,
        errorMessage:
            'Güncelleme sunucusuna erişilemedi (zaman aşımı). İnternet bağlantınızı kontrol edin.',
      );
    } on SocketException {
      return UpdateCheckResult(
        status: UpdateStatus.error,
        currentVersion: currentVersionStr,
        errorMessage: 'İnternet bağlantısı yok. Çevrimiçi olduğunuzda tekrar deneyin.',
      );
    } on HttpException catch (e) {
      return UpdateCheckResult(
        status: UpdateStatus.error,
        currentVersion: currentVersionStr,
        errorMessage: e.message,
      );
    } on Object catch (e) {
      return UpdateCheckResult(
        status: UpdateStatus.error,
        currentVersion: currentVersionStr,
        errorMessage: 'Güncelleme kontrolü başarısız: $e',
      );
    }
  }

  /// Downloads [release]'s platform installer asset to a temporary file while
  /// reporting progress (`0.0` to `1.0`), then launches the native installer.
  Future<String> downloadAndInstall({
    required ReleaseInfo release,
    required String devicePlatform,
    void Function(double progress)? onProgress,
  }) async {
    final downloadUrl = release.assetDownloadUrl;
    if (downloadUrl == null || downloadUrl.isEmpty) {
      throw StateError(
        'Bu sürümde $devicePlatform için kurulum dosyası bulunamadı.',
      );
    }

    final tempDir = await getTemporaryDirectory();
    final safeFileName = (release.assetFileName ??
            (devicePlatform == 'android' ? 'update.apk' : 'update_installer.exe'))
        .replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
    final targetFile = File('${tempDir.path}/$safeFileName');

    final client = HttpClient();
    try {
      final request = await client.getUrl(Uri.parse(downloadUrl));
      request.headers.set(HttpHeaders.userAgentHeader, 'pos_stok_app');
      final response = await request.close();
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw HttpException(
          'Kurulum dosyası indirilemedi (HTTP ${response.statusCode}).',
        );
      }

      final totalBytes = response.contentLength > 0
          ? response.contentLength
          : (release.assetSizeBytes ?? -1);
      var receivedBytes = 0;

      final sink = targetFile.openWrite();
      try {
        await for (final chunk in response) {
          sink.add(chunk);
          receivedBytes += chunk.length;
          if (totalBytes > 0 && onProgress != null) {
            onProgress((receivedBytes / totalBytes).clamp(0.0, 1.0));
          }
        }
        await sink.flush();
      } finally {
        await sink.close();
      }
      onProgress?.call(1.0);
    } finally {
      client.close(force: true);
    }

    if (devicePlatform == 'android') {
      final openResult = await OpenFilex.open(
        targetFile.path,
        type: 'application/vnd.android.package-archive',
      );
      if (openResult.type != ResultType.done) {
        throw StateError(
          'APK kurulum ekranı açılamadı: ${openResult.message}',
        );
      }
    } else if (devicePlatform == 'windows') {
      if (targetFile.path.toLowerCase().endsWith('.exe')) {
        await Process.start(
          targetFile.path,
          const [],
          mode: ProcessStartMode.detached,
        );
      } else {
        await OpenFilex.open(targetFile.path);
      }
    } else {
      await OpenFilex.open(targetFile.path);
    }

    return targetFile.path;
  }
}

/// Persists the configured GitHub `owner/repo` slug in a small local file so
/// users can configure auto-updates directly from Settings without rebuilding.
class UpdateRepoConfigStore {
  UpdateRepoConfigStore(this._file);

  final File _file;

  Future<String> load() async {
    if (!await _file.exists()) {
      return kDefaultGitHubRepo;
    }
    try {
      final raw = (await _file.readAsString()).trim();
      return raw.isEmpty ? kDefaultGitHubRepo : raw;
    } on Object {
      return kDefaultGitHubRepo;
    }
  }

  Future<void> save(String repoSlug) async {
    final parent = _file.parent;
    if (!await parent.exists()) {
      await parent.create(recursive: true);
    }
    await _file.writeAsString(repoSlug.trim(), flush: true);
  }
}
