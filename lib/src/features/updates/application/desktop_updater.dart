import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';

import '../domain/desktop_release.dart';
import '../infrastructure/github_releases.dart';

typedef UpdateCheck = ({String current, DesktopRelease? release});

class DesktopUpdater {
  DesktopUpdater(this._github);
  final GitHubReleases _github;
  UpdatePlatform get platform => _github.platform;
  late final _channel = MethodChannel(
    platform == UpdatePlatform.macOS
        ? 'memoir/macos_updates'
        : 'memoir/windows_updates',
  );

  void bindMenu(Future<void> Function()? onCheck) {
    if (platform != UpdatePlatform.macOS) return;
    _channel.setMethodCallHandler(
      onCheck == null
          ? null
          : (call) async {
              if (call.method == 'checkForUpdates') await onCheck();
            },
    );
  }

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
      final data = await _github.latest();
      final release = platform == UpdatePlatform.macOS
          ? DesktopRelease.latestMac(current, data)
          : DesktopRelease.newerThan(current, data);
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
    DesktopRelease release, {
    required void Function(double) progress,
    required Future<bool> Function() prepareExit,
  }) async {
    if (release.platform != platform) throw const UpdateFailure('安装包与当前系统不匹配。');
    if (_installing) throw const UpdateFailure('更新正在进行中。');
    _installing = true;
    _cancelled = false;
    try {
      await _github.download(
        release,
        cancelled: () => _cancelled,
        onProgress: progress,
        launch: (file) async {
          if (platform == UpdatePlatform.macOS) {
            if (_cancelled) throw const UpdateFailure('下载已取消。');
            await _channel.invokeMethod<void>('revealDiskImage', file.path);
            return;
          }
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
      if (platform == UpdatePlatform.macOS) {
        throw const UpdateFailure('未能在访达中显示安装包，请重试。');
      }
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
