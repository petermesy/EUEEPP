import 'package:campus_eats/models/exam_question.dart';
import 'package:campus_eats/models/ai_chat.dart';
import 'package:campus_eats/models/quiz_session.dart';
import 'package:campus_eats/services/question_database.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  late QuestionDatabase questionDatabase;
  late Database database;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    database = await openDatabase(
      inMemoryDatabasePath,
      version: 2,
      onCreate: QuestionDatabase.createSchema,
    );
    questionDatabase = QuestionDatabase(database);
  });

  tearDown(() => questionDatabase.close());

  test(
      'stores the full bank and searches locally with subject and year filters',
      () async {
    final syncedAt = DateTime.utc(2026, 12, 4);
    await questionDatabase.replaceQuestionBank(
      [
        _question(
          id: 'biology-2017',
          text: 'What process creates food in plants?',
          subject: 'Biology',
          year: 2017,
          answer: 'B',
          images: const [
            ExamQuestionImage(
              url: 'https://res.cloudinary.com/demo/image/upload/diagram.png',
              mimeType: 'image/png',
              localPath: '/app/question_images/diagram.png',
            ),
          ],
        ),
        _question(
          id: 'physics-2018',
          text: 'What is a vector?',
          subject: 'Physics',
          year: 2018,
          answer: 'A',
        ),
      ],
      syncedAt: syncedAt,
      syncPolicyVersion: 'full-bank-v1',
    );

    final found = await questionDatabase.searchQuestions(
      query: 'food plants',
      subject: 'Biology',
      year: 2017,
    );

    expect(await questionDatabase.questionCount(), 2);
    expect(await questionDatabase.lastSyncedAt(), syncedAt);
    expect(
        await questionDatabase.questionBankSyncPolicyVersion(), 'full-bank-v1');
    expect(found.map((question) => question.id), ['biology-2017']);
    expect(found.single.images.single.localPath,
        '/app/question_images/diagram.png');
  });

  test('keeps chat history isolated per user and preserves message order',
      () async {
    final firstUserChat = await questionDatabase.createAiChatConversation(
      userId: 'student-one',
      title: 'New chat',
      createdAt: DateTime.utc(2026, 12, 9, 8),
    );
    await questionDatabase.addAiChatMessage(
      userId: 'student-one',
      conversationId: firstUserChat.id,
      role: AiChatRole.user,
      content: 'Explain vectors',
      createdAt: DateTime.utc(2026, 12, 9, 8, 1),
    );
    await questionDatabase.addAiChatMessage(
      userId: 'student-one',
      conversationId: firstUserChat.id,
      role: AiChatRole.assistant,
      content: 'A vector has magnitude and direction.',
      citations: const [
        {
          'sourceId': 'S1',
          'source': {'subject': 'Physics', 'year': 2018}
        },
      ],
      createdAt: DateTime.utc(2026, 12, 9, 8, 2),
    );
    await questionDatabase.createAiChatConversation(
      userId: 'student-two',
      title: 'Other student chat',
    );

    final firstUserChats =
        await questionDatabase.getAiChatConversations('student-one');
    final otherUserChats =
        await questionDatabase.getAiChatConversations('student-two');
    final messages = await questionDatabase.getAiChatMessages(
      userId: 'student-one',
      conversationId: firstUserChat.id,
    );

    expect(firstUserChats, hasLength(1));
    expect(firstUserChats.single.title, 'Explain vectors');
    expect(otherUserChats, hasLength(1));
    expect(otherUserChats.single.id, isNot(firstUserChat.id));
    expect(messages.map((message) => message.role),
        [AiChatRole.user, AiChatRole.assistant]);
    expect(messages.last.citations.single['sourceId'], 'S1');
    expect(await questionDatabase.pendingAiChats('student-one'), hasLength(1));
    await expectLater(
      questionDatabase.addAiChatMessage(
        userId: 'student-two',
        conversationId: firstUserChat.id,
        role: AiChatRole.user,
        content: 'Should not be stored',
      ),
      throwsStateError,
    );
  });

  test('deletes only the selected chat and queues its remote deletion',
      () async {
    final firstUserChat = await questionDatabase.createAiChatConversation(
      userId: 'student-one',
      title: 'Old physics chat',
    );
    await questionDatabase.addAiChatMessage(
      userId: 'student-one',
      conversationId: firstUserChat.id,
      role: AiChatRole.user,
      content: 'Explain vectors',
    );
    final otherUserChat = await questionDatabase.createAiChatConversation(
      userId: 'student-two',
      title: 'Keep this chat',
    );

    await questionDatabase.deleteAiChatConversation(
      userId: 'student-one',
      conversationId: firstUserChat.id,
    );

    expect(
        await questionDatabase.getAiChatConversations('student-one'), isEmpty);
    expect(
        await questionDatabase.getAiChatMessages(
          userId: 'student-one',
          conversationId: firstUserChat.id,
        ),
        isEmpty);
    expect(await questionDatabase.getAiChatConversations('student-two'),
        hasLength(1));
    expect(
        (await questionDatabase.getAiChatConversations('student-two'))
            .single
            .id,
        otherUserChat.id);
    expect(
      await questionDatabase.pendingAiChatDeletions('student-one'),
      [firstUserChat.id],
    );

    await questionDatabase.markAiChatDeletionsSynced(
      userId: 'student-one',
      conversationIds: [firstUserChat.id],
    );
    expect(
        await questionDatabase.pendingAiChatDeletions('student-one'), isEmpty);
  });

  test('lists all quiz questions and returns the complete exam without a cap',
      () async {
    final paper = List.generate(
      25,
      (index) => _question(
        id: 'biology-2017-$index',
        text: 'Biology question $index',
        subject: 'Biology',
        year: 2017,
        answer: index.isEven ? 'A' : null,
      ),
    );
    await questionDatabase.replaceQuestionBank(
      [
        ...paper,
        _question(
          id: 'physics-2017',
          text: 'Physics question',
          subject: 'Physics',
          year: 2017,
          answer: 'A',
        ),
        _question(
          id: 'chemistry-2018',
          text: 'Chemistry question',
          subject: 'Chemistry',
          year: 2018,
          answer: 'C',
        ),
        _question(
          id: 'biology-2018-unanswered',
          text: 'Unanswered Biology question',
          subject: 'Biology',
          year: 2018,
        ),
      ],
      syncedAt: DateTime.now(),
    );

    final categories = await questionDatabase.availableQuizCategories();
    final questions = await questionDatabase.getQuizQuestions(
      year: 2017,
      subject: 'Biology',
    );

    expect(
      categories.firstWhere((category) => category.year == 2018).questionCount,
      1,
    );
    final biology = categories.firstWhere(
        (category) => category.year == 2017 && category.subject == 'Biology');
    expect(biology.questionCount, 25);
    expect(questions, hasLength(25));
    expect(questions.map((question) => question.id).toSet(),
        paper.map((question) => question.id).toSet());
    expect(questions.any((question) => question.answer == null), isTrue);
  });

  test('uses official subject durations and permits exam-specific overrides',
      () async {
    expect(
      await questionDatabase.getQuizDurationMinutes(
        year: 2017,
        subject: 'English',
      ),
      120,
    );
    expect(
      await questionDatabase.getQuizDurationMinutes(
        year: 2017,
        subject: 'Mathimathics',
      ),
      180,
    );
    expect(
      await questionDatabase.getQuizDurationMinutes(
        year: 2017,
        subject: 'Physics',
      ),
      150,
    );

    await questionDatabase.configureQuizDuration(
      year: 2017,
      subject: 'Physics',
      durationMinutes: 135,
    );
    expect(
      await questionDatabase.getQuizDurationMinutes(
        year: 2017,
        subject: 'Physics',
      ),
      135,
    );
    expect(
      await questionDatabase.getQuizDurationMinutes(
        year: 2018,
        subject: 'Physics',
      ),
      150,
    );
  });

  test('persists and resumes exam progress with its original deadline',
      () async {
    final questions = List.generate(
      12,
      (index) => _question(id: 'q$index', text: 'Question $index', answer: 'A'),
    );
    await questionDatabase.replaceQuestionBank(
      questions,
      syncedAt: DateTime.now(),
    );
    final startedAt = DateTime.utc(2026, 12, 4, 10);
    final started = await questionDatabase.startQuizSession(
      year: 2017,
      subject: 'Biology',
      questions: questions,
      mode: QuizMode.examination,
      durationMinutes: 150,
      startedAt: startedAt,
    );
    await questionDatabase.saveQuizProgress(
      sessionId: started.id,
      currentIndex: 7,
      selectedOptions: {'q0': 'A', 'q7': 'B'},
    );

    final resumed = await questionDatabase.findActiveQuizSession(
      year: 2017,
      subject: 'Biology',
      mode: QuizMode.examination,
    );
    final resumedQuestions =
        await questionDatabase.getSessionQuestions(resumed!);

    expect(resumed.startedAt, startedAt);
    expect(resumed.deadline, startedAt.add(const Duration(minutes: 150)));
    expect(resumed.currentIndex, 7);
    expect(resumed.selectedOptions, {'q0': 'A', 'q7': 'B'});
    expect(resumedQuestions, hasLength(12));

    await questionDatabase.replaceQuestionBank(
      const [],
      syncedAt: DateTime.now(),
    );
    expect(await questionDatabase.getSessionQuestions(resumed), hasLength(12));
  });

  test(
      'completes an exam with correct, incorrect, unanswered and unscored counts',
      () async {
    final questions = [
      _question(id: 'correct', text: 'Correct', answer: 'A'),
      _question(id: 'wrong', text: 'Wrong', answer: 'B'),
      _question(id: 'unanswered', text: 'Unanswered', answer: 'C'),
      _question(id: 'unscored', text: 'Unscored'),
    ];
    final session = await questionDatabase.startQuizSession(
      year: 2017,
      subject: 'Biology',
      questions: questions,
      mode: QuizMode.examination,
      durationMinutes: 150,
    );
    await questionDatabase.saveQuizProgress(
      sessionId: session.id,
      currentIndex: 3,
      selectedOptions: {'correct': 'A', 'wrong': 'A'},
    );

    final result = await questionDatabase.completeQuizSession(
      sessionId: session.id,
      questions: questions,
    );
    final persistedSession = await questionDatabase.getQuizSession(session.id);

    expect(result.correctAnswers, 1);
    expect(result.incorrectAnswers, 1);
    expect(result.unansweredQuestions, 2);
    expect(result.unscoredQuestions, 1);
    expect(result.scorePercent, 100 / 3);
    expect(persistedSession.status, 'completed');
    expect(persistedSession.completedAt, isNotNull);
  });

  test('calculates and persists a no-penalty score on the device', () async {
    final questions = [
      _question(id: 'q1', text: 'First question', answer: 'A'),
      _question(id: 'q2', text: 'Second question', answer: 'B'),
    ];
    await questionDatabase.replaceQuestionBank(
      questions,
      syncedAt: DateTime.now(),
    );

    final result = await questionDatabase.recordAttempt(
      questions: questions,
      selectedOptions: {'q1': 'A', 'q2': 'C'},
      startedAt: DateTime.now().subtract(const Duration(minutes: 2)),
    );
    final storedAttempts = await database.query('practice_attempts');
    final storedAnswers = await database.query('practice_attempt_answers');

    expect(result.correctAnswers, 1);
    expect(result.totalQuestions, 2);
    expect(result.scorePercent, 50);
    expect(result.answers.map((answer) => answer.isCorrect), [true, false]);
    expect(storedAttempts.single['correct_answers'], 1);
    expect(storedAnswers, hasLength(2));
    expect(storedAnswers.map((answer) => answer['is_correct']), [1, 0]);
  });

  test('does not score questions without a verified answer key', () async {
    final question = _question(id: 'no-key', text: 'No key', answer: null);
    await questionDatabase.replaceQuestionBank(
      [question],
      syncedAt: DateTime.now(),
    );

    await expectLater(
      questionDatabase.recordAttempt(
        questions: [question],
        selectedOptions: {'no-key': 'A'},
        startedAt: DateTime.now(),
      ),
      throwsA(isA<StateError>()),
    );
    expect(await database.query('practice_attempts'), isEmpty);
  });
}

ExamQuestion _question({
  required String id,
  required String text,
  String subject = 'Biology',
  int year = 2017,
  String? answer,
  List<ExamQuestionImage> images = const [],
}) {
  return ExamQuestion(
    id: id,
    questionText: text,
    options: const {'A': 'Option A', 'B': 'Option B', 'C': 'Option C'},
    reviewStatus: 'PUBLISHED',
    sourceYear: year,
    subject: subject,
    sourceFile: '$year/${year}_${subject.toLowerCase()}_questions.jsonl',
    answer: answer,
    explanation: answer == null ? null : 'Verified explanation.',
    images: images,
  );
}
