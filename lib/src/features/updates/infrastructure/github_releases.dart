import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:path_provider/path_provider.dart';

import '../domain/desktop_release.dart';

class GitHubReleases {
  GitHubReleases([this.platform = UpdatePlatform.windows]);
  final UpdatePlatform platform;

  late final _latest = Uri.https(
    'api.github.com',
    platform == UpdatePlatform.macOS
        ? '/repos/$repository/releases'
        : '/repos/$repository/releases/latest',
  );
  static const _timeout = Duration(seconds: 12);
  static const _invalid = UpdateFailure('安装包校验失败，已停止更新。');
  HttpClient? _download;

  // Never use the memo transport, its credentials or cookies.
  HttpClient _client() => HttpClient()
    ..userAgent = 'Memoir-${platform.name}'
    ..connectionTimeout = _timeout
    ..autoUncompress = false;

  static bool allowedRedirect(Uri uri) =>
      uri.scheme == 'https' &&
      uri.port == 443 &&
      uri.userInfo.isEmpty &&
      !uri.hasFragment &&
      const {
        'release-assets.githubusercontent.com',
        'objects.githubusercontent.com',
      }.contains(uri.host);

  Future<HttpClientResponse> _get(
    HttpClient client,
    Uri uri, {
    int redirects = 0,
  }) async {
    final request = await client.getUrl(uri).timeout(_timeout);
    request.followRedirects = false;
    request.headers.set('Accept-Encoding', 'identity');
    if (uri == _latest) {
      request.headers.set('Accept', 'application/vnd.github+json');
    }
    final response = await request.close().timeout(_timeout);
    if (response.isRedirect && redirects > 0) {
      final next = uri.resolve(response.headers.value('location') ?? '');
      if (!allowedRedirect(next)) throw _invalid;
      // Close the redirect response without buffering its body.
      await response.listen(null).cancel();
      return _get(client, next, redirects: redirects - 1);
    }
    if (response.statusCode == 403 || response.statusCode == 429) {
      throw const UpdateFailure('GitHub 暂时限制了访问，请稍后再试。');
    }
    if (response.statusCode != 200) {
      throw const UpdateFailure('无法从 GitHub 获取更新，请稍后再试。');
    }
    return response;
  }

  Future<Object?> latest() async {
    final client = _client();
    try {
      return await _metadata(client).timeout(_timeout);
    } finally {
      client.close(force: true);
    }
  }

  Future<Object?> _metadata(HttpClient client) async {
    final response = await _get(client, _latest);
    final data = BytesBuilder(copy: false);
    await for (final bytes in response) {
      if (data.length + bytes.length > 1024 * 1024) {
        throw const FormatException();
      }
      data.add(bytes);
    }
    return jsonDecode(utf8.decode(data.takeBytes()));
  }

  void cancel() => _download?.close(force: true);

  Stream<List<int>> bytesFor(DesktopRelease release) async* {
    final client = _download = _client();
    final deadline = Timer(
      const Duration(minutes: 5),
      () => client.close(force: true),
    );
    try {
      final response = await _get(client, release.url, redirects: 3);
      if (response.contentLength >= 0 &&
          response.contentLength != release.size) {
        throw _invalid;
      }
      yield* response.timeout(const Duration(seconds: 30));
    } finally {
      deadline.cancel();
      client.close(force: true);
      _download = null;
    }
  }

  Future<Directory> cache() async {
    final root = Directory.fromUri(
      (await getApplicationCacheDirectory()).uri.resolve('updates/'),
    );
    return root.create(recursive: true);
  }

  // Only clean our own old installers, never another running instance's download.
  Future<void> cleanCache() async {
    try {
      final root = await cache();
      final cutoff = DateTime.now().subtract(const Duration(days: 1));
      await for (final entry in root.list(followLinks: false)) {
        if (entry is! Directory ||
            !entry.uri.pathSegments
                .where((s) => s.isNotEmpty)
                .last
                .startsWith('setup-')) {
          continue;
        }
        if ((await entry.stat()).modified.isAfter(cutoff)) continue;
        await for (final file in entry.list(followLinks: false)) {
          if (file is File &&
              RegExp(
                r'^Memoir-(?:Setup-\d+\.\d+\.\d+-x64\.exe|\d+\.\d+\.\d+-macOS-universal\.dmg)$',
              ).hasMatch(file.uri.pathSegments.last)) {
            await file.delete();
          }
        }
        await entry.delete();
      }
    } on Exception {
      // A locked installer can be removed on a later launch.
    }
  }

  Future<void> download(
    DesktopRelease release, {
    required bool Function() cancelled,
    required void Function(double) onProgress,
    required Future<void> Function(File) launch,
  }) async {
    final dir = await (await cache()).createTemp('setup-');
    final file = File.fromUri(dir.uri.resolve(release.filename));
    var launched = false;
    try {
      if (cancelled()) return;
      final output = await file.open(mode: FileMode.writeOnly);
      var received = 0;
      try {
        await for (final chunk in bytesFor(release)) {
          if (cancelled()) return;
          received += chunk.length;
          if (received > release.size) throw _invalid;
          await output.writeFrom(chunk);
          onProgress(received / release.size);
        }
      } finally {
        await output.close();
      }
      if (received != release.size) throw _invalid;
      final hash = Sha256().newHashSink();
      await for (final chunk in file.openRead()) {
        if (cancelled()) return;
        hash.add(chunk);
      }
      hash.close();
      final digest = (await hash.hash()).bytes
          .map((b) => b.toRadixString(16).padLeft(2, '0'))
          .join();
      if (digest != release.digest) throw _invalid;
      if (cancelled()) return;
      await launch(file);
      launched = true;
    } finally {
      if (!launched) {
        if (await file.exists()) await file.delete();
        await dir.delete();
      }
    }
  }
}
