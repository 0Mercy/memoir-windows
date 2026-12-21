import 'package:secure_memo_app/src/app/app_config.dart';
import 'package:secure_memo_app/src/app/cloudbase_bootstrap_service.dart';
import 'package:secure_memo_app/src/features/auth/infrastructure/auth_repository.dart';

class AppServiceBundle {
  const AppServiceBundle({
    required this.config,
    required this.authRepository,
    required this.bootstrapService,
  });

  final AppConfig config;
  final AuthRepository authRepository;
  final CloudBaseBootstrapService bootstrapService;
}
