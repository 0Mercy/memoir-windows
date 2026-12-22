const repository = '0Mercy/memoir-windows';

class UpdateFailure implements Exception {
  const UpdateFailure(this.message);
  final String message;
}

enum UpdatePlatform {
  windows('Windows x64'),
  macOS('macOS');

  const UpdatePlatform(this.label);
  final String label;

  String filename(String version) => switch (this) {
    windows => 'Memoir-Setup-$version-x64.exe',
    macOS => 'Memoir-$version-macOS-universal.dmg',
  };
}

class DesktopRelease {
  const DesktopRelease._(this.platform, this.version, this.size, this.digest);

  final UpdatePlatform platform;

  final String version;
  final int size;
  final String digest;
  String get filename => platform.filename(version);
  Uri get url => Uri.https(
    'github.com',
    '/$repository/releases/download/v$version/$filename',
  );

  static List<int> _parts(String value) {
    if (!RegExp(
      r'^(0|[1-9]\d{0,8})\.(0|[1-9]\d{0,8})\.(0|[1-9]\d{0,8})$',
    ).hasMatch(value)) {
      throw const UpdateFailure('版本号无效，请稍后再检查。');
    }
    return value.split('.').map(int.parse).toList();
  }

  // A newer Windows-only tag must not hide an available Mac update.
  static DesktopRelease? latestMac(String installed, Object? response) {
    if (response is! List) throw const UpdateFailure('无法读取 Mac 版本列表。');
    DesktopRelease? newest;
    for (final item in response) {
      if (item is! Map ||
          item['draft'] != false ||
          item['prerelease'] != false) {
        continue;
      }
      final tag = item['tag_name'];
      final assets = item['assets'];
      if (tag is! String || !tag.startsWith('v') || assets is! List) continue;
      final expected = UpdatePlatform.macOS.filename(tag.substring(1));
      if (!assets.whereType<Map>().any((asset) => asset['name'] == expected)) {
        continue;
      }
      final candidate = newerThan(
        newest?.version ?? installed,
        item,
        UpdatePlatform.macOS,
      );
      if (candidate != null) newest = candidate;
    }
    return newest;
  }

  static DesktopRelease? newerThan(
    String installed,
    Object? json, [
    UpdatePlatform platform = UpdatePlatform.windows,
  ]) {
    const invalid = UpdateFailure('发布信息不完整或无法核验，请稍后再检查。');
    if (json is! Map || json['draft'] != false || json['prerelease'] != false) {
      throw invalid;
    }
    final tag = json['tag_name'];
    if (tag is! String || !tag.startsWith('v')) throw invalid;
    final version = tag.substring(1);
    final local = _parts(installed);
    final remote = _parts(version);
    for (var i = 0; i < 3; i++) {
      if (remote[i] > local[i]) break;
      if (remote[i] < local[i] || i == 2) return null;
    }
    final assets = json['assets'];
    if (assets is! List) throw invalid;
    final matches = assets.whereType<Map>().where(
      (a) => a['name'] == platform.filename(version),
    );
    if (matches.length != 1) throw invalid;
    final asset = matches.single;
    final size = asset['size'];
    final digest = asset['digest'];
    if (asset['state'] != 'uploaded' ||
        size is! int ||
        size <= 0 ||
        size > 128 * 1024 * 1024 ||
        digest is! String ||
        !RegExp(r'^sha256:[0-9a-f]{64}$').hasMatch(digest)) {
      throw invalid;
    }
    final release = DesktopRelease._(
      platform,
      version,
      size,
      digest.substring(7),
    );
    if (asset['browser_download_url'] != release.url.toString()) throw invalid;
    return release;
  }
}
