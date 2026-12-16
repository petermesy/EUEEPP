import 'package:campus_eats/bloc/auth_cubit.dart';
import 'package:campus_eats/models/payment_info.dart';
import 'package:campus_eats/models/student.dart';
import 'package:campus_eats/models/guest_access_settings.dart';
import 'package:campus_eats/services/auth_repository.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('registration advances to email verification with entered address',
      () async {
    final repository = _FakeAuthRepository();
    final cubit = AuthCubit(repository);

    await cubit.register(
      name: 'Student Name',
      phone: '+251912345678',
      email: 'student@example.com',
      address: 'Addis Ababa',
      school: 'Example School',
      password: 'secure-password',
    );

    expect(repository.registeredEmail, 'student@example.com');
    expect(repository.registeredPhone, '+251912345678');
    expect(cubit.state.status, AuthStatus.awaitingEmailVerification);
    expect(cubit.state.pendingEmail, 'student@example.com');

    await cubit.verifyEmail('123456');
    expect(repository.verifiedEmail, 'student@example.com');
    expect(cubit.state.status, AuthStatus.authenticated);
    expect(cubit.state.student?.name, 'Student Name');
    await cubit.close();
  });

  test('registration reports API errors and stays signed out', () async {
    final cubit = AuthCubit(_FakeAuthRepository(registrationError: true));

    await cubit.register(
      name: 'Student Name',
      phone: '+251912345678',
      email: 'student@example.com',
      address: 'Addis Ababa',
      school: 'Example School',
      password: 'secure-password',
    );

    expect(cubit.state.status, AuthStatus.signedOut);
    expect(cubit.state.errorMessage, 'Email is already registered.');
    await cubit.close();
  });

  test('guest session enters the app with configured guest limits', () async {
    final cubit = AuthCubit(_FakeAuthRepository());

    await cubit.startGuestSession();

    expect(cubit.state.status, AuthStatus.guest);
    expect(cubit.state.student?.isGuest, isTrue);
    expect(cubit.state.guestAccessSettings?.aiQuestionsPerDay, 3);
    expect(cubit.state.guestAccessSettings?.installationId, isNotEmpty);
    await cubit.close();
  });

  test('email verification waits for admin approval without authenticating',
      () async {
    final repository = _FakeAuthRepository(approvalRequired: true);
    final cubit = AuthCubit(repository);

    await cubit.register(
      name: 'Student Name',
      phone: '+251912345678',
      email: 'student@example.com',
      address: 'Addis Ababa',
      school: 'Example School',
      password: 'secure-password',
    );
    await cubit.verifyEmail('123456');

    expect(cubit.state.status, AuthStatus.awaitingAdminApproval);
    expect(cubit.state.student, isNull);
    await cubit.close();
  });

  test('login remains available to a free account when payment is required',
      () async {
    const payment = PaymentInfo(
      status: 'AWAITING_RECEIPT',
      amountEtb: 200,
      botUsername: 'EUEEPP_bot',
      reference: 'payment-reference',
    );
    final cubit = AuthCubit(_FakeAuthRepository(loginPayment: payment));

    await cubit.login(phone: '+251912345678', password: 'secure-password');

    expect(cubit.state.status, AuthStatus.authenticated);
    expect(cubit.state.student?.hasPaidAccess, isFalse);
    expect(cubit.state.student?.paymentRequired, isTrue);
    await cubit.close();
  });

  test('email verification activates a free account when payment is required',
      () async {
    const payment = PaymentInfo(
      status: 'AWAITING_RECEIPT',
      amountEtb: 200,
      botUsername: 'EUEEPP_bot',
      reference: 'payment-reference',
    );
    final cubit = AuthCubit(_FakeAuthRepository(verificationPayment: payment));

    await cubit.register(
      name: 'Student Name',
      phone: '+251912345678',
      email: 'student@example.com',
      address: 'Addis Ababa',
      school: 'Example School',
      password: 'secure-password',
    );
    await cubit.verifyEmail('123456');

    expect(cubit.state.status, AuthStatus.authenticated);
    expect(cubit.state.student?.hasPaidAccess, isFalse);
    expect(cubit.state.student?.paymentRequired, isTrue);
    await cubit.close();
  });

  test('returning from payment refreshes the account entitlement', () async {
    const paidStudent = Student(
      id: 'student-1',
      name: 'Student Name',
      phone: '+251912345678',
      email: 'student@example.com',
      hasPaidAccess: true,
      paymentRequired: true,
    );
    final repository = _FakeAuthRepository(
      loginPayment: const PaymentInfo(
        status: 'AWAITING_RECEIPT',
        amountEtb: 200,
        botUsername: 'EUEEPP_bot',
        reference: 'payment-reference',
      ),
    )..restoredStudent = paidStudent;
    final cubit = AuthCubit(repository);

    await cubit.login(phone: '+251912345678', password: 'secure-password');
    await cubit.showPaymentRequest();
    final error = await cubit.returnToLearning();

    expect(error, isNull);
    expect(cubit.state.status, AuthStatus.authenticated);
    expect(cubit.state.student?.hasPaidAccess, isTrue);
    await cubit.close();
  });
}

class _FakeAuthRepository implements AuthRepository {
  _FakeAuthRepository({
    this.registrationError = false,
    this.approvalRequired = false,
    this.loginPayment,
    this.verificationPayment,
  });

  final bool registrationError;
  final bool approvalRequired;
  final PaymentInfo? loginPayment;
  final PaymentInfo? verificationPayment;
  Student? restoredStudent;
  String? registeredEmail;
  String? registeredPhone;
  String? verifiedEmail;

  @override
  Future<GuestAccessSettings> startGuestSession() async =>
      const GuestAccessSettings.defaults().withInstallationId(
        '00000000-0000-4000-8000-000000000001',
      );

  @override
  Future<void> consumeGuestSampleExercise() async {}

  @override
  Future<PaymentInfo> getPaymentRequest() async => const PaymentInfo(
        status: 'AWAITING_RECEIPT',
        amountEtb: 200,
        botUsername: 'EUEEPP_bot',
        reference: 'payment-reference',
      );

  @override
  Future<PaymentInfo> submitPaymentVerification({
    required String bank,
    required String reference,
  }) async =>
      const PaymentInfo(
        status: 'VERIFYING',
        amountEtb: 200,
        botUsername: 'EUEEPP_bot',
      );

  @override
  Future<Student?> restoreSession() async => restoredStudent;

  @override
  Future<Student> login({
    required String phone,
    required String password,
  }) async {
    final payment = loginPayment;
    return Student(
      name: 'Student Name',
      phone: phone,
      email: '',
      paymentRequired: payment != null,
    );
  }

  @override
  Future<void> register({
    required String name,
    required String phone,
    required String email,
    required String address,
    required String school,
    required String password,
  }) async {
    if (registrationError) {
      throw Exception('Email is already registered.');
    }
    registeredEmail = email;
    registeredPhone = phone;
  }

  @override
  Future<Student?> verifyEmail({
    required String email,
    required String otp,
  }) async {
    verifiedEmail = email;
    if (approvalRequired) return null;
    final payment = verificationPayment;
    return Student(
      name: 'Student Name',
      phone: '',
      email: email,
      paymentRequired: payment != null,
    );
  }

  @override
  Future<void> resendEmailOtp({required String email}) async {}

  @override
  Future<void> logout() async {}

  @override
  Future<void> requestPasswordReset({required String phone}) async {}

  @override
  Future<void> verifyPasswordResetOtp({
    required String phone,
    required String otp,
  }) async {}

  @override
  Future<void> resetPassword({
    required String phone,
    required String otp,
    required String password,
  }) async {}
}
