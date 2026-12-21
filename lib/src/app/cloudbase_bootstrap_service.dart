import 'package:secure_memo_app/src/app/app_bootstrap_state.dart';
import 'package:secure_memo_app/src/app/app_config.dart';
import 'package:secure_memo_app/src/features/auth/domain/auth_state.dart';
import 'package:secure_memo_app/src/features/auth/infrastructure/auth_repository.dart';
import 'package:secure_memo_app/src/features/memos/infrastructure/cloudbase_sync_service.dart';

class CloudBaseBootstrapService {
  CloudBaseBootstrapService({
    required this._config,
    required this._authRepository,
    this._syncService,
    this._initializationError,
  });

  final AppConfig _config;
  final AuthRepository _authRepository;
  final String? _initializationError;

  final CloudBaseSyncService? _syncService;

  CloudBaseSyncService? get syncService => _syncService;
  AppConfig get config => _config;

  Future<AppBootstrapState> initialize() async {
    if (!_config.isConfigured) {
      return const AppBootstrapState.initial();
    }

    if (_syncService == null) {
      return AppBootstrapState(
        cloudBaseConfigured: true,
        cloudBaseReady: false,
        authState: const AuthState.signedOut(),
        errorMessage: _initializationError ?? 'CloudBase 同步服务不可用',
      );
    }

    try {
      final AuthState authState = await _authRepository.getCurrentState();

      return AppBootstrapState(
        cloudBaseConfigured: true,
        cloudBaseReady: true,
        authState: authState,
      );
    } catch (error) {
      return AppBootstrapState(
        cloudBaseConfigured: true,
        cloudBaseReady: false,
        authState: const AuthState.signedOut(),
        errorMessage: error.toString(),
      );
    }
  }
}
