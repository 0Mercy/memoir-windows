import 'package:secure_memo_app/src/app/app_config.dart';
import 'package:secure_memo_app/src/app/app_service_bundle.dart';
import 'package:secure_memo_app/src/app/cloudbase_bootstrap_service.dart';
import 'package:secure_memo_app/src/features/auth/infrastructure/auth_repository.dart';
import 'package:secure_memo_app/src/features/memos/infrastructure/cloudbase_sync_service.dart';

class AppServiceFactory {
  const AppServiceFactory({this.enableExperimentalCloudSync = false});

  final bool enableExperimentalCloudSync;

  Future<AppServiceBundle> create(AppConfig config) async {
    AuthRepository authRepository = UnavailableAuthRepository();
    CloudBaseSyncService? syncService;
    String? initializationError;

    if (config.isConfigured && enableExperimentalCloudSync) {
      try {
        syncService = await CloudBaseSyncService.create(config);
        if (syncService != null) {
          authRepository = CloudBaseAuthRepository(syncService.app);
        }
      } catch (error) {
        initializationError = 'CloudBase 初始化失败：$error';
      }
    } else if (config.isConfigured) {
      initializationError = 'CloudBase 同步在服务端安全验收完成前已禁用';
    }

    final CloudBaseBootstrapService bootstrapService =
        CloudBaseBootstrapService(
          config: config,
          authRepository: authRepository,
          syncService: syncService,
          initializationError: initializationError,
        );

    return AppServiceBundle(
      config: config,
      authRepository: authRepository,
      bootstrapService: bootstrapService,
    );
  }
}
