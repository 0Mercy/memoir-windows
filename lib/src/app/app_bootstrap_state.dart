import 'package:secure_memo_app/src/features/auth/domain/auth_state.dart';

class AppBootstrapState {
  const AppBootstrapState({
    required this.cloudBaseConfigured,
    required this.cloudBaseReady,
    required this.authState,
    this.errorMessage,
  });

  final bool cloudBaseConfigured;
  final bool cloudBaseReady;
  final AuthState authState;
  final String? errorMessage;

  const AppBootstrapState.initial()
    : cloudBaseConfigured = false,
      cloudBaseReady = false,
      authState = const AuthState.signedOut(),
      errorMessage = null;
}
