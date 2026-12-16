import 'package:campus_eats/main.dart';
import 'package:campus_eats/models/student.dart';
import 'package:campus_eats/models/guest_access_settings.dart';
import 'package:campus_eats/models/payment_info.dart';
import 'package:campus_eats/models/practice_attempt.dart';
import 'package:campus_eats/models/quiz_session.dart';
import 'package:campus_eats/services/auth_repository.dart';
import 'package:campus_eats/services/question_repository.dart';
import 'package:campus_eats/models/exam_question.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('student can navigate between learning sections', (tester) async {
    await tester.pumpWidget(
      CampusEatsApp(authRepository: FakeAuthRepository()),
    );
    await tester.pumpAndSettle();

    expect(find.text('Your next big step\nstarts here.'), findsOneWidget);

    await tester.tap(find.text('Library'));
    await tester.pumpAndSettle();
    expect(find.text('Learning library'), findsOneWidget);

    await tester.tap(find.text('Practice'));
    await tester.pumpAndSettle();
    expect(find.text('Ready when you are'), findsOneWidget);

    await tester.tap(find.text('AI Tutor'));
    await tester.pumpAndSettle();
    expect(find.text('AI chat unavailable'), findsOneWidget);

    await tester.tap(find.text('Home'));
    await tester.pumpAndSettle();
    expect(find.text('Your next big step\nstarts here.'), findsOneWidget);
  });

  testWidgets('onboarding has three slides and starts the app when finished',
      (tester) async {
    var onboardingSaved = false;
    await tester.pumpWidget(
      CampusEatsApp(
        authRepository: FakeAuthRepository(),
        onboardingCompleted: false,
        onCompleteOnboarding: () async => onboardingSaved = true,
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Your Personal AI Tutor Is Here!'), findsOneWidget);
    expect(find.byType(PageView), findsOneWidget);
    expect(find.text('Skip'), findsOneWidget);

    await tester.tap(find.text('Next'));
    await tester.pumpAndSettle();
    expect(find.text('Your Learning Never Stops!'), findsOneWidget);

    await tester.tap(find.text('Next'));
    await tester.pumpAndSettle();
    expect(find.text('Your University Journey Starts Here!'), findsOneWidget);
    expect(find.text('Skip'), findsNothing);
    expect(find.text('Get Started'), findsOneWidget);

    await tester.tap(find.text('Get Started'));
    await tester.pumpAndSettle();
    expect(onboardingSaved, isTrue);
    expect(find.text('Your next big step\nstarts here.'), findsOneWidget);
  });

  testWidgets('home library action opens the library tab', (tester) async {
    await tester.pumpWidget(
      CampusEatsApp(authRepository: FakeAuthRepository()),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Explore library'));
    await tester.pumpAndSettle();

    expect(find.text('Learning library'), findsOneWidget);
  });

  testWidgets('home study tools explain and link to practice and tutor',
      (tester) async {
    await tester.pumpWidget(
      CampusEatsApp(authRepository: FakeAuthRepository()),
    );
    await tester.pumpAndSettle();

    await tester.drag(find.byType(ListView).first, const Offset(0, -520));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Search the saved exam question bank offline'),
      findsOneWidget,
    );
    expect(
      find.textContaining(
          'step-by-step explanations grounded in entrance-exam questions'),
      findsOneWidget,
    );

    await tester.ensureVisible(find.text('Open Practice'));
    await tester.tap(find.text('Open Practice'));
    await tester.pumpAndSettle();
    expect(find.text('Ready when you are'), findsOneWidget);

    await tester.tap(find.text('Home'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Open AI Tutor'));
    await tester.tap(find.text('Open AI Tutor'));
    await tester.pumpAndSettle();
    expect(find.text('AI chat unavailable'), findsOneWidget);
  });

  testWidgets('home profile drawer shows account and security actions',
      (tester) async {
    await tester.pumpWidget(
      CampusEatsApp(authRepository: FakeAuthRepository()),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Profile and settings'));
    await tester.pumpAndSettle();

    expect(find.text('0912345678'), findsOneWidget);
    expect(find.text('student@example.com'), findsOneWidget);
    expect(find.text('Forgot password'), findsOneWidget);
    expect(find.text('Change password'), findsOneWidget);
    expect(find.text('Log out'), findsOneWidget);

    await tester.tap(find.text('Forgot password'));
    await tester.pumpAndSettle();
    expect(find.text('Reset your password'), findsOneWidget);
  });

  testWidgets('signed-out student sees login and can open registration',
      (tester) async {
    await tester.pumpWidget(
      CampusEatsApp(authRepository: FakeAuthRepository(signedIn: false)),
    );
    await tester.pumpAndSettle();

    expect(find.text('Continue your\nstudy journey.'), findsOneWidget);
    await tester.tap(find.text('New here? Create a student account'));
    await tester.pumpAndSettle();

    expect(find.text('Create your\nstudent account.'), findsOneWidget);
    expect(find.text('Residential address'), findsOneWidget);
    expect(find.text('School name'), findsOneWidget);
  });
}

class FakeAuthRepository implements AuthRepository, QuestionRepository {
  FakeAuthRepository({this.signedIn = true});

  final bool signedIn;
  String? registeredEmail;
  String? registeredPhone;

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
  Future<Student?> restoreSession() async => signedIn
      ? const Student(
          name: 'Test Student',
          phone: '0912345678',
          email: 'student@example.com',
        )
      : null;

  @override
  Future<Student> login({
    required String phone,
    required String password,
  }) async {
    return Student(name: 'Test Student', phone: phone, email: '');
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
    registeredEmail = email;
    registeredPhone = phone;
  }

  @override
  Future<Student> verifyEmail({
    required String email,
    required String otp,
  }) async {
    return Student(name: 'Test Student', phone: '', email: email);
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

  @override
  Future<int> cachedQuestionCount() async => 0;

  @override
  Future<List<QuizCategory>> availableQuizCategories() async => const [];

  @override
  Future<int> getQuizDurationMinutes({
    required int year,
    required String subject,
  }) async =>
      120;

  @override
  Future<void> configureQuizDuration({
    required int year,
    required String subject,
    required int durationMinutes,
  }) async {}

  @override
  Future<QuizSession?> findActiveQuizSession({
    required int year,
    required String subject,
    required QuizMode mode,
  }) async =>
      null;

  @override
  Future<QuizSession> startQuizSession({
    required int year,
    required String subject,
    required List<ExamQuestion> questions,
    required QuizMode mode,
    required int durationMinutes,
    DateTime? startedAt,
  }) =>
      throw UnimplementedError();

  @override
  Future<QuizSession> getQuizSession(int sessionId) =>
      throw UnimplementedError();

  @override
  Future<List<ExamQuestion>> getSessionQuestions(QuizSession session) async =>
      const [];

  @override
  Future<void> saveQuizProgress({
    required int sessionId,
    required int currentIndex,
    required Map<String, String> selectedOptions,
  }) async {}

  @override
  Future<PracticeAttemptResult> completeQuizSession({
    required int sessionId,
    required List<ExamQuestion> questions,
    DateTime? completedAt,
  }) =>
      throw UnimplementedError();

  @override
  Future<List<ExamQuestion>> getQuizQuestions({
    required int year,
    required String subject,
  }) async =>
      const [];

  @override
  Future<QuestionBankSyncResult> syncQuestionBank({bool force = false}) async =>
      const QuestionBankSyncResult(questionCount: 0, usedOfflineCache: true);

  @override
  Future<QuestionSearchResult> searchQuestions({
    required String query,
    String? subject,
    int? year,
  }) async {
    return const QuestionSearchResult(
      status: 'no_results',
      answer: 'No matching question was found.',
      generatedContent: false,
      items: [],
    );
  }

  @override
  Future<QuestionAnswerResult> askQuestion({
    required String query,
    String? subject,
    int? year,
    List<Map<String, dynamic>> history = const [],
  }) async =>
      const QuestionAnswerResult(
        status: 'no_results',
        answer: 'No matching question found.',
        generatedContent: false,
        citations: [],
      );

  @override
  Future<PracticeAttemptResult> submitAttempt({
    required List<ExamQuestion> questions,
    required Map<String, String> selectedOptions,
    required DateTime startedAt,
  }) {
    throw UnimplementedError();
  }
}
