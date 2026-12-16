import 'package:equatable/equatable.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../models/student.dart';
import '../models/payment_info.dart';
import '../models/guest_access_settings.dart';
import '../services/auth_repository.dart';

enum AuthStatus {
  checkingSession,
  signedOut,
  submitting,
  awaitingEmailVerification,
  awaitingAdminApproval,
  awaitingPayment,
  loadingPayment,
  guest,
  authenticated,
}

enum AuthFlowStep { login, registration, verifyEmail }

class AuthState extends Equatable {
  const AuthState({
    this.status = AuthStatus.checkingSession,
    this.flowStep = AuthFlowStep.login,
    this.student,
    this.pendingEmail,
    this.pendingPhone,
    this.paymentInfo,
    this.guestAccessSettings,
    this.errorMessage,
  });

  final AuthStatus status;
  final AuthFlowStep flowStep;
  final Student? student;
  final String? pendingEmail;
  final String? pendingPhone;
  final PaymentInfo? paymentInfo;
  final GuestAccessSettings? guestAccessSettings;
  final String? errorMessage;

  AuthState copyWith({
    AuthStatus? status,
    AuthFlowStep? flowStep,
    Student? student,
    String? pendingEmail,
    String? pendingPhone,
    PaymentInfo? paymentInfo,
    GuestAccessSettings? guestAccessSettings,
    String? errorMessage,
    bool clearError = false,
    bool clearPayment = false,
    bool clearGuestAccess = false,
  }) {
    return AuthState(
      status: status ?? this.status,
      flowStep: flowStep ?? this.flowStep,
      student: student ?? this.student,
      pendingEmail: pendingEmail ?? this.pendingEmail,
      pendingPhone: pendingPhone ?? this.pendingPhone,
      paymentInfo: clearPayment ? null : paymentInfo ?? this.paymentInfo,
      guestAccessSettings: clearGuestAccess
          ? null
          : guestAccessSettings ?? this.guestAccessSettings,
      errorMessage: clearError ? null : errorMessage ?? this.errorMessage,
    );
  }

  @override
  List<Object?> get props => [
        status,
        flowStep,
        student,
        pendingEmail,
        pendingPhone,
        paymentInfo,
        guestAccessSettings,
        errorMessage,
      ];
}

class AuthCubit extends Cubit<AuthState> {
  AuthCubit(this._repository) : super(const AuthState());

  final AuthRepository _repository;

  String _message(Object error) {
    return error.toString().replaceFirst(RegExp(r'^Exception: '), '');
  }

  void showLogin() {
    emit(
      state.copyWith(
        status: AuthStatus.signedOut,
        flowStep: AuthFlowStep.login,
        clearPayment: true,
        clearGuestAccess: true,
        clearError: true,
      ),
    );
  }

  void showRegistration() {
    emit(
      state.copyWith(
        status: AuthStatus.signedOut,
        flowStep: AuthFlowStep.registration,
        clearPayment: true,
        clearGuestAccess: true,
        clearError: true,
      ),
    );
  }

  Future<void> startGuestSession() async {
    emit(
      state.copyWith(
        status: AuthStatus.submitting,
        clearError: true,
      ),
    );
    try {
      final settings = await _repository.startGuestSession();
      final installationId = settings.installationId;
      if (installationId == null || installationId.isEmpty) {
        throw const FormatException('The guest installation ID is missing.');
      }
      emit(
        state.copyWith(
          status: AuthStatus.guest,
          student: Student(
            id: 'guest:$installationId',
            name: 'Guest learner',
            phone: '',
            email: '',
            isGuest: true,
          ),
          guestAccessSettings: settings,
          clearError: true,
        ),
      );
    } catch (error) {
      emit(
        state.copyWith(
          status: AuthStatus.signedOut,
          errorMessage: _message(error),
        ),
      );
    }
  }

  Future<void> consumeGuestSampleExercise() =>
      _repository.consumeGuestSampleExercise();

  Future<String?> showPaymentRequest() async {
    final student = state.student;
    if (student == null || student.isGuest) {
      return 'Sign in or create an account before purchasing full access.';
    }
    emit(state.copyWith(status: AuthStatus.loadingPayment, clearError: true));
    try {
      final payment = await _repository.getPaymentRequest();
      emit(
        state.copyWith(
          status: AuthStatus.awaitingPayment,
          paymentInfo: payment,
          clearError: true,
        ),
      );
      return null;
    } catch (error) {
      emit(
        state.copyWith(
          status: AuthStatus.authenticated,
          errorMessage: _message(error),
        ),
      );
      return _message(error);
    }
  }

  Future<PaymentInfo> submitPaymentVerification({
    required String bank,
    required String reference,
  }) async {
    final payment = await _repository.submitPaymentVerification(
      bank: bank,
      reference: reference,
    );
    emit(state.copyWith(paymentInfo: payment, clearError: true));
    return payment;
  }

  Future<PaymentInfo> refreshPaymentRequest() async {
    final payment = await _repository.getPaymentRequest();
    if (payment.approved) {
      final student = await _repository.restoreSession();
      if (student != null) {
        emit(
          state.copyWith(
            status: AuthStatus.authenticated,
            student: student,
            clearPayment: true,
            clearError: true,
          ),
        );
        return payment;
      }
    }
    emit(state.copyWith(paymentInfo: payment, clearError: true));
    return payment;
  }

  Future<String?> returnToLearning() async {
    try {
      final student = await _repository.restoreSession();
      if (student == null) {
        emit(const AuthState(status: AuthStatus.signedOut));
        return null;
      }
      emit(
        state.copyWith(
          status: AuthStatus.authenticated,
          student: student,
          clearPayment: true,
          clearError: true,
        ),
      );
      return null;
    } catch (error) {
      final message = _message(error);
      emit(
        state.copyWith(
          status: state.student == null
              ? AuthStatus.signedOut
              : AuthStatus.authenticated,
          clearPayment: true,
          errorMessage: message,
        ),
      );
      return message;
    }
  }

  Future<void> restoreSession() async {
    try {
      final student = await _repository.restoreSession();
      emit(
        state.copyWith(
          status:
              student == null ? AuthStatus.signedOut : AuthStatus.authenticated,
          student: student,
        ),
      );
    } catch (error) {
      if (error is PaymentRequiredException) {
        emit(
          state.copyWith(
            status: AuthStatus.awaitingPayment,
            paymentInfo: error.payment,
            clearError: true,
          ),
        );
        return;
      }
      emit(
        state.copyWith(
          status: AuthStatus.signedOut,
          errorMessage: _message(error),
        ),
      );
    }
  }

  Future<void> login({
    required String phone,
    required String password,
  }) async {
    emit(
      state.copyWith(
        status: AuthStatus.submitting,
        flowStep: AuthFlowStep.login,
        clearError: true,
      ),
    );
    try {
      final student = await _repository.login(phone: phone, password: password);
      emit(state.copyWith(
        status: AuthStatus.authenticated,
        student: student,
        clearGuestAccess: true,
      ));
    } catch (error) {
      if (error is PaymentRequiredException) {
        emit(
          state.copyWith(
            status: AuthStatus.awaitingPayment,
            paymentInfo: error.payment,
            clearError: true,
          ),
        );
        return;
      }
      emit(
        state.copyWith(
          status: AuthStatus.signedOut,
          errorMessage: _message(error),
        ),
      );
    }
  }

  Future<void> register({
    required String name,
    required String phone,
    required String email,
    required String address,
    required String school,
    required String password,
  }) async {
    emit(
      state.copyWith(
        status: AuthStatus.submitting,
        flowStep: AuthFlowStep.registration,
        clearError: true,
      ),
    );
    try {
      await _repository.register(
        name: name,
        phone: phone,
        email: email,
        address: address,
        school: school,
        password: password,
      );
      emit(
        state.copyWith(
          status: AuthStatus.awaitingEmailVerification,
          flowStep: AuthFlowStep.verifyEmail,
          pendingEmail: email,
          pendingPhone: phone,
        ),
      );
    } catch (error) {
      emit(
        state.copyWith(
          status: AuthStatus.signedOut,
          errorMessage: _message(error),
        ),
      );
    }
  }

  Future<void> verifyEmail(String otp) async {
    final email = state.pendingEmail;
    if (email == null) return;
    emit(state.copyWith(status: AuthStatus.submitting, clearError: true));
    try {
      final student = await _repository.verifyEmail(email: email, otp: otp);
      if (student == null) {
        emit(
          state.copyWith(
            status: AuthStatus.awaitingAdminApproval,
            flowStep: AuthFlowStep.login,
          ),
        );
        return;
      }
      emit(state.copyWith(
        status: AuthStatus.authenticated,
        student: student,
        clearGuestAccess: true,
      ));
    } catch (error) {
      if (error is PaymentRequiredException) {
        emit(
          state.copyWith(
            status: AuthStatus.awaitingPayment,
            paymentInfo: error.payment,
            clearError: true,
          ),
        );
        return;
      }
      emit(
        state.copyWith(
          status: AuthStatus.awaitingEmailVerification,
          errorMessage: _message(error),
        ),
      );
    }
  }

  Future<void> resendEmailOtp() async {
    final email = state.pendingEmail;
    if (email == null) return;
    emit(state.copyWith(status: AuthStatus.submitting, clearError: true));
    try {
      await _repository.resendEmailOtp(email: email);
      emit(state.copyWith(status: AuthStatus.awaitingEmailVerification));
    } catch (error) {
      emit(
        state.copyWith(
          status: AuthStatus.awaitingEmailVerification,
          errorMessage: _message(error),
        ),
      );
    }
  }

  Future<String?> requestPasswordReset(String phone) async {
    try {
      await _repository.requestPasswordReset(phone: phone);
      return null;
    } catch (error) {
      return _message(error);
    }
  }

  Future<String?> verifyPasswordResetOtp({
    required String phone,
    required String otp,
  }) async {
    try {
      await _repository.verifyPasswordResetOtp(phone: phone, otp: otp);
      return null;
    } catch (error) {
      return _message(error);
    }
  }

  Future<String?> resetPassword({
    required String phone,
    required String otp,
    required String password,
  }) async {
    try {
      await _repository.resetPassword(
        phone: phone,
        otp: otp,
        password: password,
      );
      return null;
    } catch (error) {
      return _message(error);
    }
  }

  Future<void> logout() async {
    String? errorMessage;
    try {
      await _repository.logout();
    } catch (error) {
      errorMessage = _message(error);
    }
    emit(
      AuthState(
        status: AuthStatus.signedOut,
        flowStep: AuthFlowStep.login,
        errorMessage: errorMessage,
      ),
    );
  }
}
