import 'dart:ffi' show Abi;
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:secure_memo_app/src/app/app_config.dart';
import 'package:secure_memo_app/src/app/app_config_store.dart';
import 'package:secure_memo_app/src/app/device_id_store.dart';
import 'package:secure_memo_app/src/app/app_service_factory.dart';
import 'package:secure_memo_app/src/app/app_shell.dart';
import 'package:secure_memo_app/src/app/cloudbase_bootstrap_service.dart';
import 'package:secure_memo_app/src/core/security/memo_cipher.dart';
import 'package:secure_memo_app/src/core/security/secure_key_store.dart';
import 'package:secure_memo_app/src/features/auth/infrastructure/auth_repository.dart';
import 'package:secure_memo_app/src/features/memos/application/memo_service.dart';
import 'package:secure_memo_app/src/features/memos/infrastructure/local_memo_repository.dart';
import 'package:secure_memo_app/src/features/memos/infrastructure/shared_preferences_memo_store.dart';
import 'package:secure_memo_app/src/features/vault/application/vault_service.dart';
import 'package:secure_memo_app/src/features/vault/infrastructure/vault_storage.dart';
import 'package:secure_memo_app/src/features/vault/infrastructure/vault_platform.dart';
import 'src/features/clipboard/application/clipboard_history.dart';
import 'src/features/clipboard/infrastructure/file_clip_store.dart';
import 'src/features/sync/application/desktop_clipboard.dart';
import 'src/app/notes_theme.dart';
import 'src/app/startup_page.dart';
import 'src/features/updates/application/desktop_updater.dart';
import 'src/features/updates/domain/desktop_release.dart';
import 'src/features/updates/infrastructure/github_releases.dart';

const _menuLocales = [Locale('en'), Locale('zh')];

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const MemoirBootstrap(load: _createApp));
}

Future<MemoirApp> _createApp() async {
  final SharedPreferences preferences = await SharedPreferences.getInstance();
  final cipher = MemoCipher(keyStore: const FlutterSecureKeyStore());
  final SharedPreferencesMemoStore store = SharedPreferencesMemoStore(
    preferences: preferences,
    cipher: cipher,
  );
  final AppConfigStore configStore = AppConfigStore(preferences);
  final DeviceIdStore deviceIdStore = DeviceIdStore(preferences);
  final AppConfig appConfig = await configStore.load();
  final String deviceId = await deviceIdStore.getOrCreate();
  final AppServiceFactory serviceFactory = AppServiceFactory();
  final appServices = await serviceFactory.create(appConfig);

  final dir = await getApplicationSupportDirectory();
  final repository = LocalMemoRepository(
    file: File.fromUri(dir.uri.resolve('memoir-v2.enc')),
    cipher: cipher,
    legacy: store,
  );
  final MemoService memoService = MemoService(
    repository: repository,
    syncAdapter: appServices.bootstrapService.syncService,
    deviceId: deviceId,
  );

  return MemoirApp(
    clipboard: DesktopClipboard.supported
        ? DesktopClipboard(
            history: ClipboardHistory(
              FileClipStore(
                Directory.fromUri(dir.uri.resolve('clipboard-history/')),
                const FlutterSecureKeyStore(),
              ),
            ),
          )
        : null,
    updater: Platform.isMacOS
        ? DesktopUpdater(GitHubReleases(UpdatePlatform.macOS))
        : Platform.isWindows && Abi.current() == Abi.windowsX64
        ? DesktopUpdater(GitHubReleases())
        : null,
    vault: Platform.isMacOS || Platform.isIOS || Platform.isWindows
        ? VaultService(
            FileVaultStorage(
              File.fromUri(dir.uri.resolve('memoir-vault-v1.enc')),
              keys: const FlutterSecureKeyStore(),
            ),
            const NativeVaultPlatform(),
          )
        : null,
    appConfig: appConfig,
    configStore: configStore,
    serviceFactory: serviceFactory,
    authRepository: appServices.authRepository,
    memoService: memoService,
    bootstrapService: appServices.bootstrapService,
  );
}

class MemoirBootstrap extends StatefulWidget {
  const MemoirBootstrap({super.key, required this.load});
  final Future<Widget> Function() load;

  @override
  State<MemoirBootstrap> createState() => _MemoirBootstrapState();
}

class _MemoirBootstrapState extends State<MemoirBootstrap> {
  late Future<Widget> _app = widget.load();

  @override
  Widget build(BuildContext context) => FutureBuilder<Widget>(
    future: _app,
    builder: (context, snapshot) {
      if (snapshot.hasData) return snapshot.requireData;
      return MaterialApp(
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        supportedLocales: _menuLocales,
        debugShowCheckedModeBanner: false,
        theme: notesTheme(Brightness.light),
        darkTheme: notesTheme(Brightness.dark),
        home: StartupPage(
          onRetry: snapshot.hasError
              ? () => setState(() {
                  _app = widget.load();
                })
              : null,
        ),
      );
    },
  );
}

class MemoirApp extends StatelessWidget {
  const MemoirApp({
    super.key,
    this.clipboard,
    this.updater,
    this.vault,
    required this.appConfig,
    required this.configStore,
    required this.serviceFactory,
    required this.authRepository,
    required this.memoService,
    required this.bootstrapService,
  });

  final DesktopClipboard? clipboard;
  final DesktopUpdater? updater;
  final VaultService? vault;
  final AppConfig appConfig;
  final AppConfigStore configStore;
  final AppServiceFactory serviceFactory;
  final AuthRepository authRepository;
  final MemoService memoService;
  final CloudBaseBootstrapService bootstrapService;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      supportedLocales: _menuLocales,
      debugShowCheckedModeBanner: false,
      title: 'Memoir',
      theme: notesTheme(Brightness.light),
      darkTheme: notesTheme(Brightness.dark),
      home: AppShell(
        clipboard: clipboard,
        updater: updater,
        vault: vault,
        initialConfig: appConfig,
        configStore: configStore,
        serviceFactory: serviceFactory,
        authRepository: authRepository,
        memoService: memoService,
        bootstrapService: bootstrapService,
      ),
    );
  }
}
