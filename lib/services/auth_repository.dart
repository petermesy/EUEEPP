import '../models/guest_access_settings.dart';
import '../models/payment_info.dart';
import '../models/student.dart';

abstract interface class AuthRepository {
  Future<GuestAccessSettings> startGuestSession();

  Future<void> consumeGuestSampleExercise();

  Future<PaymentInfo> getPaymentRequest();

  Future<PaymentInfo> submitPaymentVerification({
    required String bank,
    required String reference,
  });

  Future<Student?> restoreSession();

  Future<Student> login({
    required String phone,
    required String password,
  });

  Future<void> register({
    required String name,
    required String phone,
    required String email,
    required String address,
    required String school,
    required String password,
  });

  Future<Student?> verifyEmail({
    required String email,
    required String otp,
  });

  Future<void> resendEmailOtp({required String email});

  Future<void> logout();

  Future<void> requestPasswordReset({required String phone});

  Future<void> verifyPasswordResetOtp({
    required String phone,
    required String otp,
  });

  Future<void> resetPassword({
    required String phone,
    required String otp,
    required String password,
  });
}

class GuestDailyLimitException implements Exception {
  const GuestDailyLimitException(this.message);

  final String message;

  @override
  String toString() => message;
}

class PaidAccessLimitException implements Exception {
  const PaidAccessLimitException(this.message);

  final String message;

  @override
  String toString() => message;
}
