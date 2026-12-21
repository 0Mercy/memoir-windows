class AuthState {
  const AuthState({
    required this.isAuthenticated,
    this.userId,
    this.phoneNumber,
    this.pendingPhoneNumber,
  });

  final bool isAuthenticated;
  final String? userId;
  final String? phoneNumber;
  final String? pendingPhoneNumber;

  bool get isSignedOut => !isAuthenticated && pendingPhoneNumber == null;
  bool get isOtpPending => pendingPhoneNumber != null && !isAuthenticated;

  const AuthState.signedOut()
    : isAuthenticated = false,
      userId = null,
      phoneNumber = null,
      pendingPhoneNumber = null;

  const AuthState.signedIn({
    required String this.userId,
    required String this.phoneNumber,
  }) : isAuthenticated = true,
       pendingPhoneNumber = null;

  const AuthState.otpPending({required String phoneNumber})
    : isAuthenticated = false,
      userId = null,
      phoneNumber = null,
      pendingPhoneNumber = phoneNumber;
}
