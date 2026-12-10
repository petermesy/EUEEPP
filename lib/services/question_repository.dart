import '../models/exam_question.dart';
import '../models/practice_attempt.dart';
import '../models/quiz_session.dart';

abstract interface class QuestionRepository {
  Future<int> cachedQuestionCount();

  Future<QuestionBankSyncResult> syncQuestionBank({bool force = false});

  Future<List<QuizCategory>> availableQuizCategories();

  Future<int> getQuizDurationMinutes({
    required int year,
    required String subject,
  });

  Future<void> configureQuizDuration({
    required int year,
    required String subject,
    required int durationMinutes,
  });

  Future<QuizSession?> findActiveQuizSession({
    required int year,
    required String subject,
    required QuizMode mode,
  });

  Future<QuizSession> startQuizSession({
    required int year,
    required String subject,
    required List<ExamQuestion> questions,
    required QuizMode mode,
    required int durationMinutes,
    DateTime? startedAt,
  });

  Future<QuizSession> getQuizSession(int sessionId);

  Future<List<ExamQuestion>> getSessionQuestions(QuizSession session);

  Future<void> saveQuizProgress({
    required int sessionId,
    required int currentIndex,
    required Map<String, String> selectedOptions,
  });

  Future<PracticeAttemptResult> completeQuizSession({
    required int sessionId,
    required List<ExamQuestion> questions,
    DateTime? completedAt,
  });

  Future<List<ExamQuestion>> getQuizQuestions({
    required int year,
    required String subject,
  });

  Future<QuestionSearchResult> searchQuestions({
    required String query,
    String? subject,
    int? year,
  });

  Future<QuestionAnswerResult> askQuestion({
    required String query,
    String? subject,
    int? year,
    List<Map<String, dynamic>> history = const [],
  });

  Future<PracticeAttemptResult> submitAttempt({
    required List<ExamQuestion> questions,
    required Map<String, String> selectedOptions,
    required DateTime startedAt,
  });
}

class QuizCategory {
  const QuizCategory({
    required this.year,
    required this.subject,
    required this.questionCount,
  });

  final int year;
  final String subject;
  final int questionCount;
}

class QuestionBankSyncResult {
  const QuestionBankSyncResult({
    required this.questionCount,
    required this.usedOfflineCache,
  });

  final int questionCount;
  final bool usedOfflineCache;
}
