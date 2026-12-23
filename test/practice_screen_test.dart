import 'package:campus_eats/models/exam_question.dart';
import 'package:campus_eats/models/practice_attempt.dart';
import 'package:campus_eats/models/quiz_session.dart';
import 'package:campus_eats/screens/practice/practice_screen.dart';
import 'package:campus_eats/services/question_repository.dart';
import 'package:flutter/material.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('shows a labeled AI action and answers on a narrow screen',
      (tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final repository = _FakeQuestionRepository();
    await tester.pumpWidget(_app(repository));
    await tester.pumpAndSettle();

    expect(find.text('Ask AI tutor'), findsOneWidget);
    expect(
        find.text('AI answers need an internet connection.'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'Photosynthesis');
    await tester.tap(find.text('Ask AI tutor'));
    await tester.pumpAndSettle();

    expect(repository.askedQuery, 'Photosynthesis');
    expect(tester.takeException(), isNull);
  });

  testWidgets('renders practice AI answers as formatted Markdown',
      (tester) async {
    _configureTestSize(tester);
    final repository = _FakeQuestionRepository()
      ..answer = '**Key idea:** Plants use photosynthesis.\n\n'
          '- They absorb sunlight.\n'
          '- They make glucose.';
    await tester.pumpWidget(_app(repository));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), 'Photosynthesis');
    await tester.tap(find.text('Ask AI tutor'));
    await tester.pumpAndSettle();

    expect(find.byType(MarkdownBody), findsOneWidget);
    expect(find.textContaining('**'), findsNothing);
    expect(find.textContaining('Key idea:'), findsOneWidget);
    expect(find.textContaining('They absorb sunlight.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('practice content stays scrollable with the keyboard open',
      (tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    tester.view.viewInsets = const FakeViewPadding(bottom: 340);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetViewInsets);
    final repository = _FakeQuestionRepository();

    await tester.pumpWidget(_app(repository));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
  });

  testWidgets('guest sync prompts the student to create an account',
      (tester) async {
    _configureTestSize(tester);
    final repository = _FakeQuestionRepository()..cachedCount = 10;
    var accountRequests = 0;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PracticeScreen(
            repository: repository,
            isGuest: true,
            guestQuestionLimit: 10,
            onCreateAccount: () => accountRequests += 1,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(repository.syncForceValues, isEmpty);
    expect(
      find.textContaining(
        'Create an account or sign in to sync the question bank.',
      ),
      findsOneWidget,
    );
    await tester.tap(find.text('Sign up / Log in'));
    expect(accountRequests, 1);
  });

  testWidgets('hands the search and selected filters to the AI tutor',
      (tester) async {
    _configureTestSize(tester);
    final repository = _FakeQuestionRepository();
    String? handedOffPrompt;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PracticeScreen(
            repository: repository,
            onAskAiTutor: (prompt) => handedOffPrompt = prompt,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), 'Photosynthesis');
    await tester.tap(find.text('Any subject'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Biology').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Any year'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('2018').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ask AI tutor'));

    expect(
      handedOffPrompt,
      'Photosynthesis\nSubject: Biology\nExam year: 2018',
    );
    expect(repository.askedQuery, isNull);
  });

  testWidgets('shows results in a focused view and supports another search',
      (tester) async {
    _configureTestSize(tester);
    final repository = _FakeQuestionRepository();
    await tester.pumpWidget(_app(repository));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), 'Lenz law');
    await tester.tap(find.text('Find questions offline'));
    await tester.pumpAndSettle();

    expect(find.text('Search results'), findsOneWidget);
    expect(find.text('1 question found · available offline'), findsOneWidget);
    expect(find.text('Take a quiz by year and subject'), findsNothing);

    await tester.enterText(find.byType(TextField), 'photosynthesis');
    await tester.tap(find.text('Find questions offline'));
    await tester.pumpAndSettle();
    expect(repository.query, 'photosynthesis');
    expect(find.text('Search results'), findsOneWidget);

    await tester.tap(find.text('New search'));
    await tester.pumpAndSettle();
    expect(find.text('Practice'), findsOneWidget);
  });

  testWidgets('sends the selected offline question to a fresh tutor prompt',
      (tester) async {
    _configureTestSize(tester);
    final repository = _FakeQuestionRepository();
    String? handedOffPrompt;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PracticeScreen(
            repository: repository,
            onAskAiTutor: (prompt) => handedOffPrompt = prompt,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), 'Lenz law');
    await tester.tap(find.text('Find questions offline'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ask AI tutor about this question'));

    expect(
      handedOffPrompt,
      contains('Question source: Physics, 2017, question 8'),
    );
    expect(handedOffPrompt, contains('Question: Lenz law question'));
    expect(handedOffPrompt, contains('A. Option A'));
    expect(handedOffPrompt, contains('D. Option D'));
    expect(handedOffPrompt, contains('explain the reasoning step by step'));
    expect(repository.askedQuery, isNull);
  });

  testWidgets(
      'limited accounts can search only synced questions in the free preview',
      (tester) async {
    _configureTestSize(tester);
    final repository = _FakeQuestionRepository()
      ..searchItems = [
        const ExamQuestion(
          id: 'quiz-question-11',
          questionText: 'Locked full-access question',
          options: {'A': 'Option A'},
          reviewStatus: 'PUBLISHED',
          sourceYear: 2017,
          subject: 'Physics',
          sourceFile: '2017/physics.jsonl',
        ),
      ];
    var unlockRequests = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PracticeScreen(
            repository: repository,
            isLimitedAccess: true,
            onUnlockAccess: () => unlockRequests += 1,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), 'locked question');
    await tester.tap(find.text('Find questions offline'));
    await tester.pumpAndSettle();

    expect(find.text('Locked full-access question'), findsNothing);
    expect(
      find.text(
        'Matching questions are locked. Unlock full access to practise them.',
      ),
      findsOneWidget,
    );
    await tester.tap(find.text('Unlock full access'));
    expect(unlockRequests, 1);
  });

  testWidgets(
      'practice quiz can ask the AI Tutor to explain its current question',
      (tester) async {
    _configureTestSize(tester);
    final repository = _FakeQuestionRepository();
    await tester.pumpWidget(_app(repository));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Take a quiz by year and subject'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Start practice'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Explain with AI Tutor'));
    await tester.pumpAndSettle();

    expect(
        repository.askedQuery, contains('Question: Chemistry quiz question'));
    expect(repository.askedQuery, contains('Verified answer key: D'));
    expect(find.text('AI Tutor explanation'), findsOneWidget);
    expect(find.byType(MarkdownBody), findsOneWidget);
    expect(find.text('Plants use photosynthesis [S1].'), findsOneWidget);
  });

  testWidgets('practice mode reveals feedback immediately and supports review',
      (tester) async {
    _configureTestSize(tester);
    final repository = _FakeQuestionRepository();
    await tester.pumpWidget(_app(repository));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), 'Lenz law');
    await tester.tap(find.text('Find questions offline'));
    await tester.pumpAndSettle();
    expect(repository.query, 'Lenz law');
    expect(find.text('Verified answer: D'), findsNothing);
    expect(
      find.byKey(const ValueKey(
        'question-image-https://res.cloudinary.com/demo/image/upload/diagram.png',
      )),
      findsOneWidget,
    );

    await tester.tap(find.byTooltip('Ask AI tutor (online)'));
    await tester.pumpAndSettle();
    expect(repository.askedQuery, 'Lenz law');
    expect(find.text('Plants use photosynthesis [S1].'), findsOneWidget);

    await tester.tap(find.text('Build full Physics 2017 quiz'));
    await tester.pumpAndSettle();
    expect(find.text('12 questions · 2 hr 30 min'), findsOneWidget);
    await tester.tap(find.text('Start practice'));
    await tester.pumpAndSettle();
    expect(find.text('Question 1 of 12'), findsWidgets);
    final questionImage = find.byKey(const ValueKey(
      'quiz-question-image-https://res.cloudinary.com/demo/image/upload/quiz-diagram.png',
    ));
    expect(questionImage, findsOneWidget);
    expect(
      tester.getTopLeft(questionImage).dy,
      lessThan(tester.getTopLeft(find.text('D. Option D').first).dy),
    );

    await tester.tap(find.text('D. Option D'));
    await tester.pumpAndSettle();
    expect(find.text('Correct — D'), findsOneWidget);
    expect(find.text('Lenz law is verified.'), findsOneWidget);

    await tester.tap(find.text('Next'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Question 2 of 12'), findsWidgets);
    expect(find.text('Lenz law is the explanation.'), findsNothing);
    await tester.tap(find.text('D. Option D'));
    await tester.pumpAndSettle();
    expect(find.text('Lenz law is the explanation.'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('question-nav-0')));
    await tester.pumpAndSettle();
    expect(find.text('Correct — D'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('question-nav-11')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Finish practice'));
    await tester.pumpAndSettle();
    expect(find.textContaining('2 / 12 correct'), findsOneWidget);
    expect(find.textContaining('10 unanswered'), findsOneWidget);
    expect(repository.attemptSaved, isTrue);
  });

  testWidgets('examination hides answers until confirmed submission',
      (tester) async {
    _configureTestSize(tester);
    final repository = _FakeQuestionRepository();
    await tester.pumpWidget(_app(repository));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Take a quiz by year and subject'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Examination'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Start examination'));
    await tester.pumpAndSettle();

    expect(find.text('Question 1 of 12'), findsWidgets);
    expect(find.text('150:00'), findsOneWidget);
    expect(find.text('Explain with AI Tutor'), findsNothing);
    await tester.tap(find.text('D. Option D'));
    await tester.pumpAndSettle();
    expect(find.text('Correct — D'), findsNothing);
    expect(find.text('Lenz law is verified.'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('question-nav-11')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Submit examination'));
    await tester.pumpAndSettle();
    expect(find.text('Submit examination?'), findsOneWidget);
    expect(
      find.textContaining('11 of 12 questions are unanswered'),
      findsOneWidget,
    );
    await tester.tap(find.text('Submit'));
    await tester.pumpAndSettle();

    expect(find.textContaining('1 / 12 correct'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('question-nav-0')));
    await tester.pumpAndSettle();
    expect(find.text('Correct — D'), findsOneWidget);
    expect(repository.completedMode, QuizMode.examination);
    expect(repository.activeSession?.status, 'completed');
  });

  testWidgets('limited practice shows locked questions and offers full access',
      (tester) async {
    _configureTestSize(tester);
    final repository = _FakeQuestionRepository()
      ..categories = const [
        QuizCategory(year: 2017, subject: 'Physics', questionCount: 12),
      ];
    var unlockRequests = 0;
    var attemptsUsed = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PracticeScreen(
            repository: repository,
            isLimitedAccess: true,
            guestQuestionLimit: 10,
            onConsumeGuestExercise: () async {
              attemptsUsed += 1;
            },
            onUnlockAccess: () => unlockRequests += 1,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Take a quiz by year and subject'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Start practice'));
    await tester.pumpAndSettle();

    expect(attemptsUsed, 1);
    expect(find.text('Question 1 of 12'), findsWidgets);
    expect(find.byKey(const ValueKey('question-nav-11')), findsOneWidget);
    expect(find.byIcon(Icons.lock_outline_rounded), findsNWidgets(2));

    await tester.ensureVisible(find.byKey(const ValueKey('question-nav-10')));
    await tester.tap(find.byKey(const ValueKey('question-nav-10')));
    await tester.pumpAndSettle();
    expect(unlockRequests, 1);
    expect(find.text('Question 1 of 12'), findsWidgets);

    await tester.ensureVisible(find.byKey(const ValueKey('question-nav-9')));
    await tester.tap(find.byKey(const ValueKey('question-nav-9')));
    await tester.pumpAndSettle();
    expect(find.text('Question 10 of 12'), findsWidgets);
    expect(
      find.text('Unlock full access to reach 2 more questions.'),
      findsOneWidget,
    );
    await tester.tap(find.text('Unlock to continue'));
    expect(unlockRequests, 2);
    expect(repository.activeSession?.questionIds, hasLength(10));
  });

  testWidgets('expired examination is submitted automatically', (tester) async {
    _configureTestSize(tester);
    final repository = _FakeQuestionRepository()..expiredNextSession = true;
    await tester.pumpWidget(_app(repository));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Take a quiz by year and subject'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Examination'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Start examination'));
    await tester.pump();
    await tester.pumpAndSettle();

    expect(repository.attemptSaved, isTrue);
    expect(find.text('Submit examination?'), findsNothing);
    expect(find.textContaining('correct'), findsWidgets);
  });

  testWidgets('in-progress examination can be resumed with saved answers',
      (tester) async {
    _configureTestSize(tester);
    final repository = _FakeQuestionRepository();
    await tester.pumpWidget(_app(repository));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Take a quiz by year and subject'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Examination'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Start examination'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('answer-option-D')));
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();

    expect(find.textContaining('Resume examination'), findsOneWidget);
    expect(repository.activeSession?.selectedOptions, isNotEmpty);
    await tester.tap(find.textContaining('Resume examination'));
    await tester.pumpAndSettle();
    expect(find.text('150:00'), findsOneWidget);
    expect(find.text('Correct — D'), findsNothing);
  });

  testWidgets('quiz setup explains when only one exam year is available',
      (tester) async {
    _configureTestSize(tester);
    final repository = _FakeQuestionRepository()
      ..categories = const [
        QuizCategory(year: 2016, subject: 'Chemistry', questionCount: 12),
      ];
    await tester.pumpWidget(_app(repository));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Take a quiz by year and subject'));
    await tester.pumpAndSettle();

    expect(
      find.text(
        'Only 2016 questions are currently available on this device. '
        'Sync again after more exam years are added to the question bank.',
      ),
      findsOneWidget,
    );
  });
}

void _configureTestSize(WidgetTester tester) {
  tester.view.physicalSize = const Size(800, 1400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Widget _app(_FakeQuestionRepository repository) =>
    MaterialApp(home: Scaffold(body: PracticeScreen(repository: repository)));

class _FakeQuestionRepository implements QuestionRepository {
  List<QuizCategory> categories = const [
    QuizCategory(year: 2018, subject: 'Chemistry', questionCount: 1),
    QuizCategory(year: 2017, subject: 'Biology', questionCount: 1),
    QuizCategory(year: 2017, subject: 'Physics', questionCount: 12),
  ];
  String? query;
  String? askedQuery;
  String answer = 'Plants use photosynthesis [S1].';
  List<ExamQuestion>? searchItems;
  bool attemptSaved = false;
  bool expiredNextSession = false;
  int cachedCount = 12;
  int _nextSessionId = 0;
  final List<bool> syncForceValues = [];
  QuizSession? activeSession;
  QuizMode? completedMode;
  List<ExamQuestion> _sessionQuestions = const [];

  @override
  Future<int> cachedQuestionCount() async => cachedCount;

  @override
  Future<List<QuizCategory>> availableQuizCategories() async => categories;

  @override
  Future<int> getQuizDurationMinutes({
    required int year,
    required String subject,
  }) async =>
      subject == 'English' || subject == 'Aptitude' ? 120 : 150;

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
  }) async {
    final session = activeSession;
    if (session?.status == 'in_progress' &&
        session?.year == year &&
        session?.subject == subject &&
        session?.mode == mode) {
      return session;
    }
    return null;
  }

  @override
  Future<QuizSession> startQuizSession({
    required int year,
    required String subject,
    required List<ExamQuestion> questions,
    required QuizMode mode,
    required int durationMinutes,
    DateTime? startedAt,
  }) async {
    completedMode = mode;
    _sessionQuestions = questions;
    final sessionStart = expiredNextSession
        ? DateTime.now().subtract(Duration(minutes: durationMinutes + 1))
        : startedAt ?? DateTime.now();
    expiredNextSession = false;
    activeSession = QuizSession(
      id: ++_nextSessionId,
      mode: mode,
      year: year,
      subject: subject,
      questionIds: questions.map((question) => question.id).toList(),
      startedAt: sessionStart,
      duration: mode == QuizMode.examination
          ? Duration(minutes: durationMinutes)
          : null,
      currentIndex: 0,
      selectedOptions: const {},
      status: 'in_progress',
    );
    return activeSession!;
  }

  @override
  Future<QuizSession> getQuizSession(int sessionId) async => activeSession!;

  @override
  Future<List<ExamQuestion>> getSessionQuestions(QuizSession session) async =>
      _sessionQuestions;

  @override
  Future<void> saveQuizProgress({
    required int sessionId,
    required int currentIndex,
    required Map<String, String> selectedOptions,
  }) async {
    final session = activeSession!;
    activeSession = QuizSession(
      id: session.id,
      mode: session.mode,
      year: session.year,
      subject: session.subject,
      questionIds: session.questionIds,
      startedAt: session.startedAt,
      duration: session.duration,
      currentIndex: currentIndex,
      selectedOptions: Map.of(selectedOptions),
      status: session.status,
    );
  }

  @override
  Future<List<ExamQuestion>> getQuizQuestions({
    required int year,
    required String subject,
  }) async =>
      _makeQuizQuestions(year, subject);

  List<ExamQuestion> _makeQuizQuestions(int year, String subject) =>
      List.generate(
        12,
        (index) => ExamQuestion(
          id: 'quiz-question-$index',
          questionText: index == 0
              ? '$subject quiz question'
              : '$subject quiz question $index',
          options: const {
            'A': 'Option A',
            'B': 'Option B',
            'D': 'Option D',
          },
          reviewStatus: 'PUBLISHED',
          sourceYear: year,
          subject: subject,
          sourceFile: '$year/${subject.toLowerCase()}.jsonl',
          answer: 'D',
          explanation: index == 0
              ? 'Lenz law is verified.'
              : 'Lenz law is the explanation.',
          images: index == 0
              ? const [
                  ExamQuestionImage(
                    url:
                        'https://res.cloudinary.com/demo/image/upload/quiz-diagram.png',
                    mimeType: 'image/png',
                    choiceLabel: 'D',
                  ),
                ]
              : const [],
        ),
      );

  @override
  Future<QuestionBankSyncResult> syncQuestionBank({bool force = false}) async {
    syncForceValues.add(force);
    return const QuestionBankSyncResult(
      questionCount: 12,
      usedOfflineCache: false,
    );
  }

  @override
  Future<QuestionSearchResult> searchQuestions({
    required String query,
    String? subject,
    int? year,
  }) async {
    this.query = query;
    return QuestionSearchResult(
      status: 'retrieved',
      answer: 'Found one matching imported question.',
      generatedContent: false,
      items: searchItems ??
          const [
            ExamQuestion(
              id: 'physics-question-8',
              questionText: 'Lenz law question',
              options: {'A': 'Option A', 'D': 'Option D'},
              reviewStatus: 'PUBLISHED',
              sourceYear: 2017,
              subject: 'Physics',
              sourceFile: '2017/2017_physics_questions.jsonl',
              questionNumber: 8,
              page: 2,
              answer: 'D',
              explanation: 'Lenz law is verified.',
              images: [
                ExamQuestionImage(
                  url:
                      'https://res.cloudinary.com/demo/image/upload/diagram.png',
                  mimeType: 'image/png',
                  choiceLabel: 'D',
                ),
              ],
            ),
          ],
    );
  }

  @override
  Future<QuestionAnswerResult> askQuestion({
    required String query,
    String? subject,
    int? year,
    List<Map<String, dynamic>> history = const [],
  }) async {
    askedQuery = query;
    return QuestionAnswerResult(
      status: 'answered',
      answer: answer,
      generatedContent: true,
      citations: [
        QuestionCitation(
          sourceId: 'S1',
          questionId: 'biology-question',
          questionText: 'How do plants make food?',
          year: 2017,
          subject: 'Biology',
          questionNumber: 8,
          page: 2,
        ),
      ],
    );
  }

  @override
  Future<PracticeAttemptResult> submitAttempt({
    required List<ExamQuestion> questions,
    required Map<String, String> selectedOptions,
    required DateTime startedAt,
  }) =>
      throw UnimplementedError();

  @override
  Future<PracticeAttemptResult> completeQuizSession({
    required int sessionId,
    required List<ExamQuestion> questions,
    DateTime? completedAt,
  }) async {
    attemptSaved = true;
    final session = activeSession!;
    final answers = questions.map((question) {
      final selected = session.selectedOptions[question.id];
      final correct = question.answer;
      return ScoredQuestionAnswer(
        question: question,
        selectedOption: selected,
        correctOption: correct,
        isCorrect:
            selected == null || correct == null ? null : selected == correct,
      );
    }).toList();
    activeSession = QuizSession(
      id: session.id,
      mode: session.mode,
      year: session.year,
      subject: session.subject,
      questionIds: session.questionIds,
      startedAt: session.startedAt,
      duration: session.duration,
      currentIndex: session.currentIndex,
      selectedOptions: session.selectedOptions,
      status: 'completed',
      completedAt: completedAt ?? DateTime.now(),
    );
    return PracticeAttemptResult(
      attemptId: sessionId,
      startedAt: session.startedAt,
      completedAt: completedAt ?? DateTime.now(),
      totalQuestions: questions.length,
      correctAnswers:
          answers.where((answer) => answer.isCorrect == true).length,
      answers: answers,
    );
  }
}
