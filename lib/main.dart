import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'bloc/auth_cubit.dart';
import 'config/app_theme.dart';
import 'models/student.dart';
import 'models/guest_access_settings.dart';
import 'screens/auth/auth_screen.dart';
import 'screens/auth/approval_pending_screen.dart';
import 'screens/auth/payment_pending_screen.dart';
import 'screens/ai_tutor/ai_tutor_screen.dart';
import 'screens/library/library_screen.dart';
import 'screens/onboarding_screen.dart';
import 'screens/practice/practice_screen.dart';
import 'screens/student_home_screen.dart';
import 'services/auth_repository.dart';
import 'services/auth_service.dart';
import 'services/ai_chat_repository.dart';
import 'services/question_repository.dart';
import 'services/question_database.dart';
import 'services/study_material_repository.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final questionDatabase = await QuestionDatabase.open();
  final preferences = await SharedPreferences.getInstance();
  final authService = AuthService(questionDatabase: questionDatabase);
  runApp(CampusEatsApp(
    authRepository: authService,
    questionRepository: authService,
    studyMaterialRepository: authService,
    onboardingCompleted:
        preferences.getBool('euee_onboarding_completed') ?? false,
    onCompleteOnboarding: () async {
      final saved =
          await preferences.setBool('euee_onboarding_completed', true);
      if (!saved) {
        throw StateError('The onboarding completion could not be saved.');
      }
    },
  ));
}

class CampusEatsApp extends StatelessWidget {
  const CampusEatsApp({
    super.key,
    this.authRepository,
    this.questionRepository,
    this.studyMaterialRepository,
    this.onboardingCompleted = true,
    this.onCompleteOnboarding,
  });

  final AuthRepository? authRepository;
  final QuestionRepository? questionRepository;
  final StudyMaterialRepository? studyMaterialRepository;
  final bool onboardingCompleted;
  final Future<void> Function()? onCompleteOnboarding;

  @override
  Widget build(BuildContext context) {
    final AuthRepository repository = authRepository ?? AuthService();
    return BlocProvider(
      create: (_) => AuthCubit(repository)..restoreSession(),
      child: MaterialApp(
        title: 'EUEE Prep',
        debugShowCheckedModeBanner: false,
        theme: AppTheme.light,
        home: _AppEntry(
          onboardingCompleted: onboardingCompleted,
          onCompleteOnboarding: onCompleteOnboarding,
          studyMaterialRepository: studyMaterialRepository ??
              (repository is StudyMaterialRepository
                  ? repository as StudyMaterialRepository
                  : null),
          questionRepository: questionRepository ??
              (repository is QuestionRepository
                  ? repository as QuestionRepository
                  : null),
        ),
      ),
    );
  }
}

class _AppEntry extends StatefulWidget {
  const _AppEntry({
    required this.onboardingCompleted,
    required this.onCompleteOnboarding,
    required this.questionRepository,
    required this.studyMaterialRepository,
  });

  final bool onboardingCompleted;
  final Future<void> Function()? onCompleteOnboarding;
  final QuestionRepository? questionRepository;
  final StudyMaterialRepository? studyMaterialRepository;

  @override
  State<_AppEntry> createState() => _AppEntryState();
}

class _AppEntryState extends State<_AppEntry> {
  late bool _onboardingCompleted = widget.onboardingCompleted;

  Future<void> _completeOnboarding() async {
    await widget.onCompleteOnboarding?.call();
    if (mounted) setState(() => _onboardingCompleted = true);
  }

  @override
  Widget build(BuildContext context) {
    if (!_onboardingCompleted) {
      return OnboardingScreen(onComplete: _completeOnboarding);
    }
    return _AuthGate(
      questionRepository: widget.questionRepository,
      studyMaterialRepository: widget.studyMaterialRepository,
    );
  }
}

class _AuthGate extends StatelessWidget {
  const _AuthGate({this.questionRepository, this.studyMaterialRepository});

  final QuestionRepository? questionRepository;
  final StudyMaterialRepository? studyMaterialRepository;

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<AuthCubit, AuthState>(
      builder: (context, state) {
        return switch (state.status) {
          AuthStatus.checkingSession => const Scaffold(
              body: Center(child: CircularProgressIndicator()),
            ),
          AuthStatus.authenticated => StudentShell(
              student: state.student!,
              onLogout: context.read<AuthCubit>().logout,
              questionRepository: questionRepository,
              studyMaterialRepository: studyMaterialRepository,
              chatRepository: questionRepository is AiChatRepository
                  ? questionRepository as AiChatRepository
                  : null,
              onConsumeGuestExercise:
                  context.read<AuthCubit>().consumeGuestSampleExercise,
              onUnlockAccess: () async {
                final error =
                    await context.read<AuthCubit>().showPaymentRequest();
                if (error != null && context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text(error)),
                  );
                }
              },
            ),
          AuthStatus.guest => StudentShell(
              student: state.student!,
              onLogout: context.read<AuthCubit>().showLogin,
              onCreateAccount: context.read<AuthCubit>().showRegistration,
              onConsumeGuestExercise:
                  context.read<AuthCubit>().consumeGuestSampleExercise,
              guestAccessSettings: state.guestAccessSettings,
              isGuest: true,
              questionRepository: questionRepository,
              studyMaterialRepository: studyMaterialRepository,
              chatRepository: questionRepository is AiChatRepository
                  ? questionRepository as AiChatRepository
                  : null,
            ),
          AuthStatus.awaitingEmailVerification => const Scaffold(
              body: SafeArea(child: AuthScreen()),
            ),
          AuthStatus.awaitingAdminApproval => ApprovalPendingScreen(
              onReturnToLogin: context.read<AuthCubit>().showLogin,
            ),
          AuthStatus.awaitingPayment => PaymentPendingScreen(
              payment: state.paymentInfo!,
              onRefreshStatus: () =>
                  context.read<AuthCubit>().refreshPaymentRequest(),
              onReturnToLogin: () async {
                final error =
                    await context.read<AuthCubit>().returnToLearning();
                if (error != null && context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text(error)),
                  );
                }
              },
            ),
          AuthStatus.loadingPayment => const Scaffold(
              body: Center(child: CircularProgressIndicator()),
            ),
          AuthStatus.signedOut || AuthStatus.submitting => const Scaffold(
              body: SafeArea(child: AuthScreen()),
            ),
        };
      },
    );
  }
}

class StudentShell extends StatefulWidget {
  const StudentShell({
    super.key,
    required this.student,
    required this.onLogout,
    this.questionRepository,
    this.chatRepository,
    this.studyMaterialRepository,
    this.isGuest = false,
    this.guestAccessSettings,
    this.onCreateAccount,
    this.onConsumeGuestExercise,
    this.onUnlockAccess,
  });

  final Student student;
  final VoidCallback onLogout;
  final QuestionRepository? questionRepository;
  final AiChatRepository? chatRepository;
  final StudyMaterialRepository? studyMaterialRepository;
  final bool isGuest;
  final GuestAccessSettings? guestAccessSettings;
  final VoidCallback? onCreateAccount;
  final Future<void> Function()? onConsumeGuestExercise;
  final VoidCallback? onUnlockAccess;

  @override
  State<StudentShell> createState() => _StudentShellState();
}

class _StudentShellState extends State<StudentShell> {
  int _selectedIndex = 0;
  String? _aiTutorPrompt;
  int _aiTutorPromptRequestId = 0;

  void _openAiTutorWithPrompt(String prompt) {
    setState(() {
      _selectedIndex = 3;
      _aiTutorPrompt = prompt;
      _aiTutorPromptRequestId += 1;
    });
  }

  @override
  Widget build(BuildContext context) {
    final isLimitedAccount =
        widget.student.paymentRequired && !widget.student.hasPaidAccess;
    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            if (widget.isGuest)
              _StudentAccessBanner(
                label:
                    'Guest mode · ${widget.guestAccessSettings?.aiQuestionsPerDay ?? 3} AI questions per day',
                actionLabel: 'Create account',
                onPressed: widget.onCreateAccount,
              )
            else if (widget.student.paymentRequired &&
                !widget.student.hasPaidAccess)
              _StudentAccessBanner(
                label:
                    'Free account · Unlock the full question and textbook libraries',
                actionLabel: 'Unlock full access',
                onPressed: widget.onUnlockAccess,
              ),
            Expanded(
              child: IndexedStack(
                index: _selectedIndex,
                children: [
                  StudentHomeScreen(
                    onOpenLibrary: () => setState(() => _selectedIndex = 1),
                    onOpenPractice: () => setState(() => _selectedIndex = 2),
                    onOpenAiTutor: () => setState(() => _selectedIndex = 3),
                    studentName: widget.student.name,
                    studentPhone: widget.student.phone,
                    studentEmail: widget.student.email,
                    onForgotPassword: () => showPasswordRecovery(
                      context,
                      initialPhone: widget.student.phone,
                    ),
                    onChangePassword: () => showPasswordRecovery(
                      context,
                      initialPhone: widget.student.phone,
                    ),
                    onLogout: widget.onLogout,
                    isGuest: widget.isGuest,
                    onCreateAccount: widget.onCreateAccount,
                  ),
                  LibraryScreen(
                    repository: widget.studyMaterialRepository,
                    onAskAiTutor: _openAiTutorWithPrompt,
                    isActive: _selectedIndex == 1,
                    isGuest: widget.isGuest,
                    isLimitedAccess: isLimitedAccount,
                    previewPages:
                        widget.guestAccessSettings?.textbookPreviewPages ?? 5,
                    onCreateAccount: widget.onCreateAccount,
                    onUnlockAccess: widget.onUnlockAccess,
                  ),
                  PracticeScreen(
                    repository: widget.questionRepository,
                    onAskAiTutor: _openAiTutorWithPrompt,
                    isGuest: widget.isGuest,
                    isLimitedAccess: isLimitedAccount,
                    guestQuestionLimit:
                        widget.guestAccessSettings?.practiceQuestionLimit ?? 10,
                    onConsumeGuestExercise: widget.onConsumeGuestExercise,
                    sampleExercisesPerDay: isLimitedAccount
                        ? freeAccountPracticeAttemptsPerDay
                        : widget.guestAccessSettings?.sampleExercisesPerDay ??
                            1,
                    onCreateAccount: widget.onCreateAccount,
                    onUnlockAccess: widget.onUnlockAccess,
                  ),
                  AiTutorScreen(
                    student: widget.student,
                    repository: widget.chatRepository,
                    initialPrompt: _aiTutorPrompt,
                    initialPromptRequestId: _aiTutorPromptRequestId,
                    isGuest: widget.isGuest,
                    isLimitedAccess: isLimitedAccount,
                    dailyQuestionLimit:
                        widget.guestAccessSettings?.aiQuestionsPerDay ?? 3,
                    onCreateAccount: widget.onCreateAccount,
                    onUnlockAccess: widget.onUnlockAccess,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _selectedIndex,
        onDestinationSelected: (index) {
          setState(() => _selectedIndex = index);
        },
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.home_outlined),
            selectedIcon: Icon(Icons.home_rounded),
            label: 'Home',
          ),
          NavigationDestination(
            icon: Icon(Icons.menu_book_outlined),
            selectedIcon: Icon(Icons.menu_book_rounded),
            label: 'Library',
          ),
          NavigationDestination(
            icon: Icon(Icons.edit_note_outlined),
            selectedIcon: Icon(Icons.edit_note_rounded),
            label: 'Practice',
          ),
          NavigationDestination(
            icon: Icon(Icons.auto_awesome_outlined),
            selectedIcon: Icon(Icons.auto_awesome_rounded),
            label: 'AI Tutor',
          ),
        ],
      ),
    );
  }
}

class _StudentAccessBanner extends StatelessWidget {
  const _StudentAccessBanner({
    required this.label,
    required this.actionLabel,
    required this.onPressed,
  });

  final String label;
  final String actionLabel;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: const Color(0xFFEAF4EF),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
        child: Row(
          children: [
            const Icon(Icons.visibility_outlined, size: 18),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                label,
                style: const TextStyle(fontSize: 12),
              ),
            ),
            TextButton(
              onPressed: onPressed,
              child: Text(actionLabel),
            ),
          ],
        ),
      ),
    );
  }
}
