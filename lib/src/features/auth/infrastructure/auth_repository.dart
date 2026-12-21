import 'package:cloudbase_flutter/cloudbase_flutter.dart';
import 'package:secure_memo_app/src/features/auth/domain/auth_state.dart';

abstract class AuthRepository {
  Future<AuthState> getCurrentState();
  Future<bool> canUseCloudBase();
  Future<AuthState> beginPhoneOtpSignIn(String phone);
  Future<AuthState> verifyPhoneOtp({
    required String phone,
    required String otpCode,
  });
}

class AuthUnavailableException implements Exception {
  const AuthUnavailableException(this.message);

  final String message;

  @override
  String toString() => message;
}

class UnavailableAuthRepository implements AuthRepository {
  @override
  Future<AuthState> getCurrentState() async {
    return const AuthState.signedOut();
  }

  @override
  Future<bool> canUseCloudBase() async {
    return false;
  }

  @override
  Future<AuthState> beginPhoneOtpSignIn(String phone) async {
    throw const AuthUnavailableException('CloudBase 尚未就绪，无法发送验证码');
  }

  @override
  Future<AuthState> verifyPhoneOtp({
    required String phone,
    required String otpCode,
  }) async {
    throw const AuthUnavailableException('CloudBase 尚未就绪，无法验证登录');
  }
}

class CloudBaseAuthRepository implements AuthRepository {
  CloudBaseAuthRepository(this._app);

  final CloudBase _app;
  SignInWithOtpResData? _pendingOtp;

  @override
  Future<bool> canUseCloudBase() async {
    return true;
  }

  @override
  Future<AuthState> getCurrentState() async {
    final SignInRes result = await _app.auth.getSession();
    final Session? session = result.data?.session;
    final String? userId = session?.user?.id;
    final String? phone = session?.user?.phone;

    if (session == null) {
      return const AuthState.signedOut();
    }

    if (userId == null || userId.isEmpty || phone == null || phone.isEmpty) {
      throw const AuthUnavailableException('CloudBase 会话缺少用户标识或手机号');
    }

    return AuthState.signedIn(userId: userId, phoneNumber: phone);
  }

  @override
  Future<AuthState> beginPhoneOtpSignIn(String phone) async {
    final SignInWithOtpRes result = await _app.auth.signInWithOtp(
      SignInWithOtpReq(phone: phone),
    );
    _pendingOtp = result.data;
    return AuthState.otpPending(phoneNumber: phone);
  }

  @override
  Future<AuthState> verifyPhoneOtp({
    required String phone,
    required String otpCode,
  }) async {
    if (_pendingOtp?.verifyOtp == null) {
      return const AuthState.signedOut();
    }

    final SignInRes result = await _pendingOtp!.verifyOtp!(
      VerifyOtpParams(token: otpCode),
    );
    final User? user = result.data?.session?.user;
    final String? userId = user?.id;
    if (userId == null || userId.isEmpty) {
      throw const AuthUnavailableException('验证码通过，但 CloudBase 未返回用户标识');
    }
    final String confirmedPhone = user?.phone ?? phone;
    return AuthState.signedIn(userId: userId, phoneNumber: confirmedPhone);
  }
}
