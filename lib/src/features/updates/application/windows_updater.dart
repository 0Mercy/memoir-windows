import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';

import '../domain/windows_release.dart';
import '../infrastructure/github_releases.dart';

typedef UpdateCheck = ({String current, WindowsRelease? release});

class WindowsUpdater {
  WindowsUpdater(this._github);
  final GitHubReleases _github;
  static const _channel = MethodChannel('memoir/windows_updates');

  Future<UpdateCheck>? _checking;
  bool _installing = false;
  bool _cancelled = false;

  Future<void> cleanCache() => _github.cleanCache();

  Future<UpdateCheck> check() =>
      _checking ??= _check().whenComplete(() => _checking = null);

  Future<UpdateCheck> _check() async {
    try {
      final current = await _channel.invokeMethod<String>('version');
      if (current == null) throw const UpdateFailure('无法读取当前版本。');
      final release = WindowsRelease.newerThan(current, await _github.latest());
      return (current: current, release: release);
    } on UpdateFailure {
      rethrow;
    } catch (_) {
      throw const UpdateFailure('无法检查更新，请检查网络或稍后重试。');
    }
  }

  void cancel() {
    _cancelled = true;
    _github.cancel();
  }

  Future<void> install(
    WindowsRelease release, {
    required void Function(double) progress,
    required Future<bool> Function() prepareExit,
  }) async {
    if (_installing) throw const UpdateFailure('更新正在进行中。');
    _installing = true;
    _cancelled = false;
    try {
      await _github.download(
        release,
        cancelled: () => _cancelled,
        onProgress: progress,
        launch: (file) async {
          if (!await prepareExit() || _cancelled) {
            throw const UpdateFailure('请完成输入、确认笔记已保存后再试。');
          }
          // Windows opens the interactive wizard, then closes the app on success.
          await _channel.invokeMethod<void>('launchInstaller', file.path);
        },
      );
    } on UpdateFailure {
      rethrow;
    } on PlatformException {
      throw const UpdateFailure('安装向导未启动。请检查 Windows 提示后再试。');
    } on FileSystemException {
      throw const UpdateFailure('无法保存安装包，请检查可用磁盘空间和写入权限。');
    } catch (_) {
      throw const UpdateFailure('下载未完成，请检查网络后重试。');
    } finally {
      _installing = false;
    }
  }
}
