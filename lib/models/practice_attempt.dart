import 'exam_question.dart';

class ScoredQuestionAnswer {
  const ScoredQuestionAnswer({
    required this.question,
    required this.selectedOption,
    required this.correctOption,
    required this.isCorrect,
  });

  final ExamQuestion question;
  final String? selectedOption;
  final String? correctOption;
  final bool? isCorrect;
}

class PracticeAttemptResult {
  const PracticeAttemptResult({
    required this.attemptId,
    required this.startedAt,
    required this.completedAt,
    required this.totalQuestions,
    required this.correctAnswers,
    required this.answers,
  });

  final int attemptId;
  final DateTime startedAt;
  final DateTime completedAt;
  final int totalQuestions;
  final int correctAnswers;
  final List<ScoredQuestionAnswer> answers;

  int get incorrectAnswers =>
      answers.where((answer) => answer.isCorrect == false).length;

  int get unansweredQuestions =>
      answers.where((answer) => answer.selectedOption == null).length;

  int get unscoredQuestions =>
      answers.where((answer) => answer.correctOption == null).length;

  int get scorableQuestions => totalQuestions - unscoredQuestions;

  double get scorePercent =>
      scorableQuestions == 0 ? 0 : correctAnswers * 100 / scorableQuestions;
}
