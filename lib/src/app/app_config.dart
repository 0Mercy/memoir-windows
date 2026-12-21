class AppConfig {
  const AppConfig({required this.cloudBaseEnv, required this.cloudBaseRegion});

  final String cloudBaseEnv;
  final String cloudBaseRegion;

  bool get isConfigured => cloudBaseEnv.isNotEmpty;
}

const AppConfig defaultAppConfig = AppConfig(
  cloudBaseEnv: '',
  cloudBaseRegion: 'ap-shanghai',
);
