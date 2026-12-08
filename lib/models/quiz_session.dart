enum QuizMode { practice, examination }

class QuizSession {
  const QuizSession({
    required this.id,
    required this.mode,
    required this.year,
    required this.subject,
    required this.questionIds,
    required this.startedAt,
    required this.currentIndex,
    required this.selectedOptions,
    required this.status,
    this.duration,
    this.completedAt,
  });

  final int id;
  final QuizMode mode;
  final int year;
  final String subject;
  final List<String> questionIds;
  final DateTime startedAt;
  final Duration? duration;
  final int currentIndex;
  final Map<String, String> selectedOptions;
  final String status;
  final DateTime? completedAt;

  DateTime? get deadline => duration == null ? null : startedAt.add(duration!);
}
