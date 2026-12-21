import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../application/vault_service.dart';
import 'vault_access.dart';
import 'vault_browser.dart';
import 'vault_widgets.dart';

class VaultPage extends StatefulWidget {
  const VaultPage({super.key, required this.service});
  final VaultService service;
  @override
  State<VaultPage> createState() => _VaultPageState();
}

/// The whole nested navigator (including menus, edit forms and selection
/// overlays) lives behind the shield and is disposed on lock.
class _VaultPageState extends State<VaultPage> {
  static const timeout = Duration(minutes: 1);
  late final AppLifecycleListener _lifecycle;
  final _elapsed = Stopwatch();
  DateTime _last = DateTime.now();
  Timer? _timer;
  bool _hidden = false;
  bool _ready = false;
  bool _failed = false;
  Timer? _conceal;
  Object? _shown;

  void _reveal(Object? token) {
    if (!mounted || identical(token, _shown) || _hidden) return;
    _conceal?.cancel();
    setState(() => _shown = token);
    if (token != null) {
      _conceal = Timer(const Duration(seconds: 15), () => _reveal(null));
    }
  }

  int _epoch = 0;

  VaultService get service => widget.service;

  @override
  void initState() {
    super.initState();
    service.lock();
    final state = WidgetsBinding.instance.lifecycleState;
    _hidden = state != null && state != AppLifecycleState.resumed;
    _lifecycle = AppLifecycleListener(onStateChange: _state);
    HardwareKeyboard.instance.addHandler(_key);
    _enable();
  }

  Future<void> _enable() async {
    try {
      await service.protectWindow(true);
      if (!mounted) return;
      setState(() => _ready = true);
      _touch();
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  bool _key(KeyEvent event) {
    if (event is KeyDownEvent && !_hidden) {
      _touch();
      final keyboard = HardwareKeyboard.instance;
      if ((keyboard.isMetaPressed || keyboard.isControlPressed) &&
          event.logicalKey == LogicalKeyboardKey.keyL) {
        _lock();
        return true;
      }
    }
    return false;
  }

  bool get _expired =>
      _elapsed.elapsed >= timeout ||
      DateTime.now().difference(_last) >= timeout;

  void _arm() {
    _last = DateTime.now();
    _elapsed
      ..reset()
      ..start();
    _timer?.cancel();
    _timer = Timer(timeout, _lock);
  }

  void _touch() {
    if (!mounted || _hidden) return;
    if (_timer != null && _expired) _lock();
    _arm();
  }

  void _state(AppLifecycleState state) {
    if (state == AppLifecycleState.detached) _lock();
    if (state == AppLifecycleState.resumed) {
      if (_timer != null && _expired) _lock();
      setState(() => _hidden = false);
      _arm();
    } else if (!_hidden) {
      FocusManager.instance.primaryFocus?.unfocus();
      if (_timer != null && _expired) _lock();
      setState(() {
        _hidden = true;
        _conceal?.cancel();
        _shown = null;
      });
      _arm();
    }
  }

  void _lock() {
    _timer?.cancel();
    _timer = null;
    _conceal?.cancel();
    _shown = null;
    service.lock();
    if (mounted) setState(() => _epoch++);
  }

  void _exit() {
    service.lock();
    Navigator.of(context).pop();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _conceal?.cancel();
    HardwareKeyboard.instance.removeHandler(_key);
    _lifecycle.dispose();
    service.lock();
    // Failure to remove a native cover must never disclose the last frame.
    unawaited(
      service.protectWindow(false).catchError((Object _) {
        debugPrint('密码库窗口保护未能解除。');
      }),
    );
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final background = theme.scaffoldBackgroundColor;
    final epoch = _epoch;
    return ColoredBox(
      color: background,
      child: Padding(
        padding: EdgeInsets.only(
          top: theme.platform == TargetPlatform.macOS ? 30 : 0,
        ),
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (_ready)
              Offstage(
                offstage: _hidden,
                child: ExcludeFocus(
                  excluding: _hidden,
                  child: Listener(
                    onPointerDown: (_) => _touch(),
                    onPointerSignal: (_) => _touch(),
                    onPointerMove: (_) => _touch(),
                    child: VaultPrivacy(
                      shown: _shown,
                      passwordRequired: service.passwordRequired,
                      refresh: () => setState(() {}),
                      reveal: _reveal,
                      lock: _lock,
                      touch: _touch,
                      child: ScaffoldMessenger(
                        key: ValueKey(epoch),
                        child: Navigator(
                          onGenerateRoute: (_) => PageRouteBuilder<void>(
                            transitionDuration: Duration.zero,
                            allowSnapshotting: false,
                            pageBuilder: (ctx, _, _) => service.unlocked
                                ? VaultBrowser(service: service, exit: _exit)
                                : VaultAccess(
                                    service: service,
                                    autoOpen: epoch == 0,
                                    exit: _exit,
                                    onUnlocked: () {
                                      if (!mounted ||
                                          epoch != _epoch ||
                                          !service.unlocked) {
                                        return;
                                      }
                                      setState(() => _epoch++);
                                      if (!_hidden) _arm();
                                    },
                                  ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            if (_hidden || !_ready)
              Material(
                color: background,
                child: Center(
                  child: _failed && !_hidden
                      ? Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Text('无法启用密码库隐私保护'),
                            TextButton(
                              onPressed: _exit,
                              child: const Text('返回备忘录'),
                            ),
                          ],
                        )
                      : Icon(
                          CupertinoIcons.lock_shield_fill,
                          size: 52,
                          color: theme.colorScheme.primary,
                        ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
