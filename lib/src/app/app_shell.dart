import '../features/memos/infrastructure/note_images.dart';
import 'dart:async';
import 'startup_page.dart';
import '../features/updates/application/desktop_updater.dart';
import '../features/updates/domain/desktop_release.dart';
import '../features/updates/presentation/update_dialog.dart';
import '../features/sync/application/desktop_clipboard.dart';
import '../features/clipboard/presentation/history_page.dart';
import '../features/vault/application/vault_service.dart';
import '../features/vault/presentation/vault_page.dart';
import '../features/sync/presentation/sync_settings_page.dart';
import '../features/sync/domain/sync_remote.dart';
import 'package:flutter/material.dart';
import 'package:flutter/cupertino.dart';
import '../features/memos/presentation/memo_editor_page.dart';
import '../features/memos/presentation/recently_deleted_page.dart';
import '../features/memos/presentation/memo_settings_page.dart';
import 'package:secure_memo_app/src/app/app_bootstrap_state.dart';
import 'package:secure_memo_app/src/app/app_config.dart';
import 'package:secure_memo_app/src/app/app_config_store.dart';
import 'package:secure_memo_app/src/app/app_service_factory.dart';
import 'package:secure_memo_app/src/app/cloudbase_bootstrap_service.dart';
import 'package:secure_memo_app/src/features/auth/domain/auth_state.dart';
import 'package:secure_memo_app/src/features/auth/infrastructure/auth_repository.dart';
import 'package:secure_memo_app/src/features/memos/application/memo_service.dart';
import 'package:secure_memo_app/src/features/memos/domain/memo.dart';
import 'package:secure_memo_app/src/features/memos/presentation/memo_home_page.dart';

class AppShell extends StatefulWidget {
  const AppShell({
    super.key,
    this.clipboard,
    this.updater,
    required this.vault,
    required this.initialConfig,
    required this.configStore,
    required this.serviceFactory,
    required this.authRepository,
    required this.memoService,
    required this.bootstrapService,
  });

  final DesktopClipboard? clipboard;
  final DesktopUpdater? updater;
  final VaultService? vault;
  final AppConfig initialConfig;
  final AppConfigStore configStore;
  final AppServiceFactory serviceFactory;
  final AuthRepository authRepository;
  final MemoService memoService;
  final CloudBaseBootstrapService bootstrapService;

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  final _home = GlobalKey<MemoHomePageState>();
  bool _manualCheck = false;
  Completer<void>? _activeSync;

  Future<bool> _prepareUpdate() async {
    if (!mounted || _loadFailed) return false;
    if (!_settings && await _home.currentState?.saveBeforeUpdate() != true) {
      return false;
    }
    if (_isSyncing) {
      _activeSync ??= Completer<void>();
      try {
        await _activeSync!.future.timeout(const Duration(seconds: 15));
      } on TimeoutException {
        throw const UpdateFailure('备忘录仍在同步，请等同步结束后再试。');
      }
    }
    return mounted && !_loadFailed && !_isSyncing;
  }

  Future<void> _checkUpdate({
    bool manual = false,
    bool fromMenu = false,
  }) async {
    final updater = widget.updater;
    if (!mounted || updater == null || _manualCheck) return;
    if (manual) setState(() => _manualCheck = true);
    try {
      final result = await updater.check();
      if (!mounted ||
          _loadFailed ||
          !_foreground ||
          ModalRoute.of(context)?.isCurrent != true ||
          (!manual && (_manualCheck || _settings || _trashOpen)) ||
          (manual && !fromMenu && (!_settings || _legacy))) {
        return;
      }
      final release = result.release;
      if (release != null) {
        unawaited(
          showDialog<void>(
            context: context,
            builder: (_) => UpdateDialog(
              updater: updater,
              current: result.current,
              release: release,
              prepareExit: _prepareUpdate,
            ),
          ),
        );
      } else if (manual) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              updater.platform == UpdatePlatform.macOS
                  ? 'Memoir ${result.current} · 暂无可用的 Mac 更新'
                  : 'Memoir ${result.current} 已是最新版本',
            ),
          ),
        );
      }
    } on UpdateFailure catch (failure) {
      if (manual && mounted && (_settings || fromMenu)) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(failure.message)));
      }
    } finally {
      if (manual && mounted) setState(() => _manualCheck = false);
    }
  }

  DesktopClipboard? get _clipboard => widget.clipboard;
  int _clipChange = 0;

  Future<void> _clipboardMode([bool? enable]) async {
    final desktop = _clipboard;
    if (desktop == null) return;
    final ticket = ++_clipChange;
    if (enable == false) desktop.stop();
    try {
      final sync = _memoService.sync;
      final link = enable == null
          ? await sync.clipboardLink()
          : await sync.setClipboard(enable);
      if (mounted && ticket == _clipChange && link != null) {
        desktop.start(link);
      }
    } catch (_) {
      if (mounted && ticket == _clipChange) {
        desktop.stop();
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('剪贴板已停止，未能读取或保存设置')));
      }
    }
  }

  bool _settings = false;
  bool _trashOpen = false;
  final _departing = <String>{};
  Timer? _expiry;
  bool _loadFailed = false;
  late final TextEditingController _envController;
  late final TextEditingController _regionController;

  late AuthRepository _authRepository;
  late MemoService _memoService;
  late CloudBaseBootstrapService _bootstrapService;

  late LibraryView _view;
  bool _legacy = false;
  bool _foreground = true;
  bool _repeat = false;
  String? _problem;
  Timer? _poll;
  final _updates = StreamController<List<Memo>>.broadcast();
  StreamSubscription<void>? _events;
  Timer? _retry;
  Timer? _burst;
  int _delay = 3;
  bool _live = false;

  void _stopEvents() {
    _retry?.cancel();
    _retry = null;
    _burst?.cancel();
    unawaited(_events?.cancel());
    _events = null;
    _live = false;
    _delay = 3;
  }

  void _listen() {
    if (!mounted ||
        !_foreground ||
        _loadFailed ||
        _view.endpoint == null ||
        _events != null ||
        _retry != null) {
      return;
    }
    _events = _memoService.sync.notifications().listen(
      (_) {
        _live = true;
        _delay = 3;
        if (_burst?.isActive == true) return;
        _burst = Timer(
          const Duration(milliseconds: 150),
          () => unawaited(_sync()),
        );
      },
      onDone: () {
        _events = null;
        if (!mounted || !_foreground || _loadFailed || _view.endpoint == null) {
          return;
        }
        final wasLive = _live;
        _live = false;
        _retry = Timer(Duration(seconds: _delay), () {
          _retry = null;
          _listen();
        });
        _delay = (_delay * 2).clamp(3, 120);
        if (wasLive) unawaited(_sync());
      },
    );
  }

  late final AppLifecycleListener _lifecycle;
  bool _isLoading = true;
  bool _isSyncing = false;
  bool _showConfigForm = false;
  bool _hasCompletedInitialLoad = false;
  String _statusMessage = '本地离线模式已就绪';
  AppBootstrapState _bootstrapState = const AppBootstrapState.initial();

  @override
  void initState() {
    super.initState();
    _authRepository = widget.authRepository;
    _memoService = widget.memoService;
    _bootstrapService = widget.bootstrapService;
    _envController = TextEditingController(
      text: widget.initialConfig.cloudBaseEnv,
    );
    _regionController = TextEditingController(
      text: widget.initialConfig.cloudBaseRegion,
    );
    _lifecycle = AppLifecycleListener(
      onHide: () {
        _foreground = false;
        _poll?.cancel();
        _stopEvents();
      },
      onResume: () {
        _foreground = true;
        if (!_isLoading && !_loadFailed) {
          if (_view.trash.isNotEmpty) {
            unawaited(_changeLibrary());
          } else if (_view.endpoint != null) {
            unawaited(_sync());
          }
        }
      },
    );
    _clipboard?.onPause = () => unawaited(_clipboardMode(false));
    _initializeApp();
  }

  @override
  void dispose() {
    widget.updater?.bindMenu(null);
    _clipboard?.dispose();
    _expiry?.cancel();
    _poll?.cancel();
    _stopEvents();
    unawaited(_updates.close());
    _lifecycle.dispose();
    _envController.dispose();
    _regionController.dispose();
    super.dispose();
  }

  Future<void> _initializeApp() async {
    if (!_isLoading) setState(() => _isLoading = true);
    final AppBootstrapState bootstrapState = await _bootstrapService
        .initialize();
    _memoService.configureSyncAdapter(_bootstrapService.syncService);
    if (!mounted) {
      return;
    }
    setState(() {
      _bootstrapState = bootstrapState;
      _statusMessage = bootstrapState.cloudBaseConfigured
          ? (bootstrapState.cloudBaseReady
                ? 'CloudBase 已初始化'
                : 'CloudBase 初始化未完成')
          : 'CloudBase 未配置，当前以本地离线模式运行';
    });

    try {
      await _loadMemos(seedIfEmpty: !_hasCompletedInitialLoad);
    } catch (_) {
      if (!mounted) {
        return;
      }
      setState(() {
        _isLoading = false;

        _loadFailed = true;
      });
      return;
    }
    if (!mounted) return;
    if (!_hasCompletedInitialLoad &&
        Theme.of(context).platform == TargetPlatform.iOS) {
      final last = widget.configStore.editorPosition;
      if (last != null && last.open) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          final memo = _view.memos.where((m) => m.id == last.id).firstOrNull;
          if (memo != null) _openMemo(memo, null);
        });
      }
    }
    if (!_hasCompletedInitialLoad) unawaited(_clipboard?.history?.load());
    if (!_hasCompletedInitialLoad &&
        _view.endpoint != null &&
        _view.shareClipboard) {
      unawaited(_clipboardMode());
    }
    if (!_hasCompletedInitialLoad && widget.updater != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        widget.updater!.bindMenu(
          () => _checkUpdate(manual: true, fromMenu: true),
        );
        unawaited(widget.updater!.cleanCache());
        unawaited(_checkUpdate());
      });
    }
    _hasCompletedInitialLoad = true;
    if (_view.endpoint != null) unawaited(_sync());

    if (bootstrapState.cloudBaseReady &&
        bootstrapState.authState.isAuthenticated) {
      final int syncedCount = await _memoService.syncPendingMemos();
      await _loadMemos();
      if (mounted) {
        setState(() {
          _statusMessage = '检测到已登录，已自动同步 $syncedCount 条待同步备忘录。';
        });
      }
    }
  }

  Future<void> _loadMemos({bool seedIfEmpty = false}) async {
    if (seedIfEmpty && await _memoService.initialize()) {
      _statusMessage = '已为你创建一条本地离线示例备忘录';
    }
    final view = await _memoService.snapshot();
    if (!mounted) return;
    _expiry?.cancel();
    if (view.trash.isNotEmpty) {
      final now = DateTime.now().toUtc();
      final next = view.trash
          .map((memo) {
            final left = memo.expiresAt.difference(now).inMicroseconds;
            if (left <= 0) return 0;
            return (left - 1) % Duration.microsecondsPerDay + 1;
          })
          .reduce((a, b) => a < b ? a : b);
      _expiry = Timer(
        Duration(microseconds: next + 1000),
        () => unawaited(_changeLibrary()),
      );
    }
    setState(() {
      _view = view;
      _loadFailed = false;
      _isLoading = false;
    });
  }

  Future<void> _changeLibrary([Future<void> Function()? action]) async {
    try {
      await action?.call();
      await _loadMemos();
      if (mounted && _view.endpoint != null) unawaited(_sync());
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            error is StateError ? '记录已更新或已过期，请重新查看' : '无法更新备忘录，请重试',
          ),
        ),
      );
    }
  }

  void _scheduleSync() {
    _poll?.cancel();
    if (!mounted || !_foreground || _loadFailed || _view.endpoint == null) {
      return;
    }
    _listen();
    _poll = Timer(
      Duration(
        seconds: _repeat
            ? 1
            : _problem == null
            ? (_live ? 300 : 30)
            : 60,
      ),
      () => _sync(),
    );
    _repeat = false;
  }

  Future<void> _sync({
    String? endpoint,
    String? key,
    bool disconnect = false,
    String? pair,
    String? invitation,
  }) async {
    if (!mounted || _isLoading || _loadFailed) return;
    if (_isSyncing) {
      _repeat = true;
      return;
    }
    if (endpoint == null && _view.endpoint == null && pair == null) return;
    if (disconnect || endpoint != null || pair != null) {
      ++_clipChange;
      _clipboard?.stop();
      _stopEvents();
    }
    _poll?.cancel();
    void beginSync() {
      _isSyncing = true;
      _problem = null;
    }

    // Only settings displays busy state. Don't rebuild the whole list on
    // every background check unless there's an error badge to clear.
    if (_settings || _problem != null) {
      setState(beginSync);
    } else {
      beginSync();
    }
    try {
      if (disconnect) {
        await _memoService.sync.disconnect();
      } else {
        if (pair != null) await _memoService.sync.join(pair);
        if (endpoint != null) {
          await _memoService.sync.connect(
            endpoint,
            key!,
            invitation: invitation,
          );
        }
        final report = await _memoService.sync.synchronize();
        if (mounted && report.conflicts > 0) {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(const SnackBar(content: Text('发现同时修改，已保留不同版本的内容')));
        }
      }
    } on SyncFailure catch (error) {
      _problem = error.message;
    } catch (_) {
      _problem = '同步未完成，请检查本机存储和网络';
    } finally {
      try {
        await _loadMemos();
        if (mounted) _updates.add(_view.memos);
      } catch (_) {
        if (mounted) setState(() => _loadFailed = true);
      }
      _activeSync?.complete();
      _activeSync = null;
      if (mounted) {
        setState(() => _isSyncing = false);
        _scheduleSync();
      }
    }
  }

  Future<void> _remember(EditorPosition position) async {
    try {
      await widget.configStore.savePosition(position);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('未能记住编辑位置')));
      }
    }
  }

  Future<void> _deleteNotes(List<Memo> notes) async {
    final removed = await _memoService.deleteMany(notes);
    if (!mounted) return;
    final ids = removed.map((m) => m.id).toSet();
    if (ModalRoute.of(context)?.isCurrent == true &&
        !MediaQuery.disableAnimationsOf(context)) {
      // Commit first. Keep only the previous list visible during its exit.
      setState(() => _departing.addAll(ids));
      await Future<void>.delayed(const Duration(milliseconds: 180));
    }
    if (!mounted) return;
    await _changeLibrary();
    if (mounted) setState(() => _departing.removeAll(ids));
    if (!mounted || removed.isEmpty) return;
    final messenger = ScaffoldMessenger.of(context);
    messenger.removeCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        duration: const Duration(seconds: 5),
        persist: false,
        behavior: SnackBarBehavior.floating,
        margin: const EdgeInsets.fromLTRB(16, 0, 16, 64),
        content: Text('已移到最近删除（${removed.length} 条）'),
        action: SnackBarAction(
          label: '撤销',
          onPressed: () {
            if (mounted) {
              _changeLibrary(
                () => _memoService.changeTrashedMany(removed, restore: true),
              );
            }
          },
        ),
      ),
    );
  }

  Future<bool> _batch(List<Memo> notes, String? folder) async {
    try {
      if (folder == null) {
        await _deleteNotes(notes);
      } else {
        await _memoService.moveMany(notes, folder);
        await _changeLibrary();
      }
      return true;
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(error is StateError ? '记录或文件夹已变化，请重新选择' : '操作失败，请重试'),
          ),
        );
      }
      return false;
    }
  }

  MemoEditorPage _editor(
    Memo? memo,
    String? initialFolder, {
    Key? key,
    VoidCallback? onClose,
    ValueChanged<Memo>? onSaved,
  }) {
    final last = widget.configStore.editorPosition;
    final position = last?.id == memo?.id ? last : null;
    return MemoEditorPage(
      key: key,
      initialOffset: position?.offset,
      initialScroll: position?.scroll ?? 0,
      remember: (id, offset, scroll) =>
          _remember((id: id, offset: offset, scroll: scroll, open: true)),
      memo: memo,
      onClose: onClose == null
          ? null
          : () {
              unawaited(_markClosed());
              onClose();
            },
      onSaved: onSaved,
      getPlacement: (id) => _view.placements[id],
      getFolders: () => _view.folders,
      organize: (id, folder, pinned) => _changeLibrary(
        () => _memoService.organize(id, folderId: folder, pinned: pinned),
      ),
      updates: onClose == null ? _updates.stream : null,
      onRefresh: _view.endpoint == null ? null : () => _sync(),
      importImage: importNoteImage,
      copyImage: copyNoteImage,
      save: (previous, text, images) async {
        final stored = await _memoService.saveMemo(
          editing: previous,
          content: text,
          images: images,
          initialFolder: initialFolder,
        );
        if (onClose != null) {
          await _changeLibrary();
        } else if (mounted && _view.endpoint != null) {
          unawaited(_sync());
        }
        return stored;
      },
      delete: (previous) => _deleteNotes([previous]),
    );
  }

  Future<void> _markClosed() async {
    final last = widget.configStore.editorPosition;
    if (last != null) {
      await _remember((
        id: last.id,
        offset: last.offset,
        scroll: last.scroll,
        open: false,
      ));
    }
  }

  Future<void> _openMemo(Memo? memo, String? initialFolder) async {
    FocusScope.of(context).unfocus();
    await Navigator.of(context).push<bool>(
      CupertinoPageRoute<bool>(builder: (_) => _editor(memo, initialFolder)),
    );
    if (!mounted) return;
    await _markClosed();
    try {
      await _loadMemos();
    } catch (_) {
      if (mounted) setState(() => _loadFailed = true);
    }
  }

  Future<void> _openHistory() async {
    final desktop = _clipboard;
    final history = desktop?.history;
    if (desktop == null ||
        history == null ||
        ModalRoute.isCurrentOf(context) != true) {
      return;
    }
    FocusScope.of(context).unfocus();
    await Navigator.of(context).push<void>(
      PageRouteBuilder<void>(
        pageBuilder: (_, _, _) =>
            HistoryPage(history: history, restore: desktop.restore),
        transitionDuration: Duration.zero,
        reverseTransitionDuration: Duration.zero,
        allowSnapshotting: false,
      ),
    );
  }

  Future<void> _openVault() async {
    final service = widget.vault;
    if (service == null || ModalRoute.of(context)?.isCurrent != true) return;
    FocusScope.of(context).unfocus();
    if (Theme.of(context).platform == TargetPlatform.iOS) {
      await Navigator.of(context).push<void>(
        CupertinoPageRoute<void>(
          allowSnapshotting: false,
          builder: (_) =>
              NavigatorPopHandler<void>(child: VaultPage(service: service)),
        ),
      );
      return;
    }
    await Navigator.of(context).push<void>(
      PageRouteBuilder<void>(
        pageBuilder: (_, _, _) => VaultPage(service: service),
        transitionDuration: Duration.zero,
        reverseTransitionDuration: Duration.zero,
        allowSnapshotting: false,
      ),
    );
  }

  Future<void> _handleSyncNow() async {
    try {
      setState(() {
        _isSyncing = true;
      });
      final int syncedCount = await _memoService.syncPendingMemos();
      await _loadMemos();
      if (!mounted) {
        return;
      }
      setState(() {
        _statusMessage = '已完成 $syncedCount 条待同步备忘录的同步尝试。';
      });
    } catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _statusMessage = '同步失败：$error';
      });
    } finally {
      if (mounted) {
        setState(() {
          _isSyncing = false;
        });
      }
    }
  }

  void _handleCloudBaseAction() {
    if (!_bootstrapState.cloudBaseConfigured) {
      setState(() {
        _showConfigForm = !_showConfigForm;
      });
      return;
    }

    _showPhoneLoginDialog();
  }

  Future<void> _saveCloudBaseConfig() async {
    final AppConfig nextConfig = AppConfig(
      cloudBaseEnv: _envController.text.trim(),
      cloudBaseRegion: _regionController.text.trim().isEmpty
          ? 'ap-shanghai'
          : _regionController.text.trim(),
    );

    await widget.configStore.save(nextConfig);

    final appServices = await widget.serviceFactory.create(nextConfig);

    _authRepository = appServices.authRepository;
    _bootstrapService = appServices.bootstrapService;
    _memoService.configureSyncAdapter(_bootstrapService.syncService);

    setState(() {
      _showConfigForm = false;
      _isLoading = true;
    });

    await _initializeApp();

    if (!mounted) {
      return;
    }
    setState(() {
      _statusMessage = 'CloudBase 配置已保存，并已按新配置重新初始化。';
    });
  }

  Future<void> _showPhoneLoginDialog() async {
    final TextEditingController phoneController = TextEditingController();
    final TextEditingController otpController = TextEditingController();
    AuthState currentAuthState = _bootstrapState.authState;

    await showDialog<void>(
      context: context,
      builder: (BuildContext context) {
        return StatefulBuilder(
          builder:
              (
                BuildContext context,
                void Function(void Function()) setDialogState,
              ) {
                Future<void> beginOtp() async {
                  try {
                    final AuthState nextState = await _authRepository
                        .beginPhoneOtpSignIn(phoneController.text.trim());
                    setDialogState(() {
                      currentAuthState = nextState;
                    });
                  } catch (error) {
                    if (context.mounted) {
                      setState(() {
                        _statusMessage = '发送验证码失败：$error';
                      });
                    }
                  }
                }

                Future<void> verifyOtp() async {
                  try {
                    final AuthState nextState = await _authRepository
                        .verifyPhoneOtp(
                          phone: phoneController.text.trim(),
                          otpCode: otpController.text.trim(),
                        );
                    setState(() {
                      _bootstrapState = AppBootstrapState(
                        cloudBaseConfigured:
                            _bootstrapState.cloudBaseConfigured,
                        cloudBaseReady: _bootstrapState.cloudBaseReady,
                        authState: nextState,
                        errorMessage: _bootstrapState.errorMessage,
                      );
                    });
                    await _memoService.syncPendingMemos();
                    await _loadMemos();
                    if (context.mounted) {
                      Navigator.of(context).pop();
                      setState(() {
                        _statusMessage = '手机号登录成功，已尝试同步本地备忘录。';
                      });
                    }
                  } catch (error) {
                    if (context.mounted) {
                      setState(() {
                        _statusMessage = '验证码登录失败：$error';
                      });
                    }
                  }
                }

                return AlertDialog(
                  title: const Text('手机号登录'),
                  content: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      TextField(
                        controller: phoneController,
                        decoration: const InputDecoration(
                          labelText: '手机号',
                          hintText: '输入手机号，例如 13800138000',
                        ),
                      ),
                      const SizedBox(height: 12),
                      if (currentAuthState.isOtpPending)
                        TextField(
                          controller: otpController,
                          decoration: const InputDecoration(
                            labelText: '验证码',
                            hintText: '输入收到的验证码',
                          ),
                        ),
                    ],
                  ),
                  actions: <Widget>[
                    TextButton(
                      onPressed: () => Navigator.of(context).pop(),
                      child: const Text('取消'),
                    ),
                    if (!currentAuthState.isOtpPending)
                      FilledButton(
                        onPressed: beginOtp,
                        child: const Text('发送验证码'),
                      )
                    else
                      FilledButton(
                        onPressed: verifyOtp,
                        child: const Text('验证登录'),
                      ),
                  ],
                );
              },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final page = _page();
    if (Theme.of(context).platform != TargetPlatform.macOS ||
        page is MemoHomePage) {
      return page;
    }
    return ColoredBox(
      color: Theme.of(context).colorScheme.surface,
      child: Padding(padding: const EdgeInsets.only(top: 30), child: page),
    );
  }

  Widget _page() {
    if (_isLoading) return const StartupPage();
    if (_loadFailed) return StartupPage(onRetry: _initializeApp);
    if (_trashOpen) {
      return RecentlyDeletedPage(
        items: _view.trash,
        onBack: () => setState(() => _trashOpen = false),
        onRestore: (memo) => _changeLibrary(
          () => _memoService.changeTrashed(memo, restore: true),
        ),
        onPurge: (memo) => _changeLibrary(
          () => _memoService.changeTrashed(memo, restore: false),
        ),
      );
    }
    if (!_settings) {
      return MemoHomePage(
        copyImage: copyNoteImage,
        key: widget.updater == null ? null : _home,
        initialId: switch (widget.configStore.editorPosition) {
          (open: true, id: final id, offset: _, scroll: _) => id,
          _ => null,
        },
        batch: _batch,
        onHistory: _clipboard?.history == null ? null : _openHistory,
        onVault: widget.vault == null ? null : _openVault,
        departing: _departing,
        initialWidths: widget.configStore.columnWidths,
        saveWidths: widget.configStore.saveColumnWidths,
        memos: _view.memos,
        folders: _view.folders,
        placements: _view.placements,
        editFolder: (id, name) =>
            _changeLibrary(() => _memoService.editFolder(id, name)),
        move: (note, folder) => _changeLibrary(
          () => _memoService.organize(note.id, folderId: folder),
        ),
        pin: (note, pinned) => _changeLibrary(
          () => _memoService.organize(note.id, pinned: pinned),
        ),
        trashCount: _view.trash.length,
        onTrash: () => setState(() => _trashOpen = true),
        onDelete: (memo) => _batch([memo], null),
        syncProblem: _problem,
        pending: _view.endpoint == null ? 0 : _view.pending,
        onRefresh: _view.endpoint == null ? null : () => _sync(),
        onOpen: _openMemo,
        editor: _editor,
        onSettings: () => setState(() => _settings = true),
      );
    }
    void closeSettings() => setState(() {
      if (_legacy) {
        _legacy = false;
      } else {
        _settings = false;
      }
    });
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop) closeSettings();
      },
      child: !_legacy
          ? SyncSettingsPage(
              updateTile: widget.updater == null
                  ? null
                  : ListTile(
                      leading: const Icon(CupertinoIcons.arrow_down_circle),
                      title: Text(_manualCheck ? '正在检查更新…' : '检查更新'),
                      subtitle: Text(
                        '从 GitHub Releases 检查 ${widget.updater!.platform.label} 版本',
                      ),
                      trailing: _manualCheck
                          ? const CupertinoActivityIndicator()
                          : const Icon(CupertinoIcons.chevron_right, size: 16),
                      onTap: _manualCheck
                          ? null
                          : () => _checkUpdate(manual: true),
                    ),
              view: _view,
              onPair: (code) => _sync(pair: code),
              onIssue: _memoService.sync.issuePair,
              invitation: _memoService.sync.invitation,
              onRegister: (endpoint, code, key) =>
                  _sync(endpoint: endpoint, key: key, invitation: code),
              clipboard: _clipboard,
              onClipboard: _clipboardMode,
              busy: _isSyncing,
              problem: _problem,
              onConnect: (endpoint, key) => _sync(endpoint: endpoint, key: key),
              onRefresh: () => _sync(),
              onDisconnect: () => _sync(disconnect: true),
              onBack: closeSettings,
              onLegacy: () => setState(() => _legacy = true),
            )
          : MemoSettingsPage(
              onBack: closeSettings,
              pendingCount: _view.pending,
              onSyncNow: _handleSyncNow,
              isSyncing: _isSyncing,

              cloudBaseConfigured: _bootstrapState.cloudBaseConfigured,
              cloudBaseReady: _bootstrapState.cloudBaseReady,
              cloudBaseErrorMessage: _bootstrapState.errorMessage,
              authLabel: _bootstrapState.authState.isAuthenticated
                  ? (_bootstrapState.authState.phoneNumber ?? '已登录')
                  : _bootstrapState.authState.isOtpPending
                  ? '验证码登录中'
                  : '手机号登录',
              onCloudBaseAction: _handleCloudBaseAction,
              isAuthenticated: _bootstrapState.authState.isAuthenticated,
              statusMessage: _statusMessage,
              showConfigForm: _showConfigForm,
              envController: _envController,
              regionController: _regionController,
              onSaveConfig: _saveCloudBaseConfig,
            ),
    );
  }
}
