import 'package:flutter/material.dart';

import '../../config/app_theme.dart';
import '../../models/exam_question.dart';
import '../../models/quiz_session.dart';
import '../../services/question_repository.dart';
import 'practice_quiz_screen.dart';

class PracticeQuizSetupScreen extends StatefulWidget {
  const PracticeQuizSetupScreen({
    super.key,
    required this.repository,
    this.initialYear,
    this.initialSubject,
    this.isGuest = false,
    this.isLimitedAccess = false,
    this.guestQuestionLimit = 10,
    this.sampleExercisesPerDay = 1,
    this.onConsumeGuestExercise,
    this.onCreateAccount,
    this.onUnlockAccess,
  });

  final QuestionRepository repository;
  final int? initialYear;
  final String? initialSubject;
  final bool isGuest;
  final bool isLimitedAccess;
  final int guestQuestionLimit;
  final int sampleExercisesPerDay;
  final Future<void> Function()? onConsumeGuestExercise;
  final VoidCallback? onCreateAccount;
  final VoidCallback? onUnlockAccess;

  @override
  State<PracticeQuizSetupScreen> createState() =>
      _PracticeQuizSetupScreenState();
}

class _PracticeQuizSetupScreenState extends State<PracticeQuizSetupScreen> {
  List<QuizCategory> _categories = const [];
  int? _selectedYear;
  String? _selectedSubject;
  QuizMode _mode = QuizMode.practice;
  QuizSession? _activeSession;
  int? _durationMinutes;
  String? _error;
  bool _isLoading = true;
  bool _isCheckingSession = false;
  bool _isStarting = false;

  List<int> get _years =>
      _categories.map((category) => category.year).toSet().toList();

  List<String> get _subjects => _categories
      .where((category) => category.year == _selectedYear)
      .map((category) => category.subject)
      .toList();

  QuizCategory? get _selectedCategory {
    for (final category in _categories) {
      if (category.year == _selectedYear &&
          category.subject.toLowerCase() == _selectedSubject?.toLowerCase()) {
        return category;
      }
    }
    return null;
  }

  @override
  void initState() {
    super.initState();
    _loadCategories();
  }

  Future<void> _loadCategories() async {
    try {
      final categories = await widget.repository.availableQuizCategories();
      if (!mounted) return;
      setState(() {
        _categories = categories;
        if (categories.isNotEmpty) {
          final initial = categories.where((category) {
            return category.year == widget.initialYear &&
                category.subject.toLowerCase() ==
                    widget.initialSubject?.toLowerCase();
          });
          final selected =
              initial.isNotEmpty ? initial.first : categories.first;
          _selectedYear = selected.year;
          _selectedSubject = selected.subject;
        }
        _isLoading = false;
      });
      if (categories.isNotEmpty) await _loadSelection();
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = _errorMessage(error);
        _isLoading = false;
      });
    }
  }

  Future<void> _loadSelection() async {
    final year = _selectedYear;
    final subject = _selectedSubject;
    if (year == null || subject == null) return;
    setState(() {
      _isCheckingSession = true;
      _activeSession = null;
      _durationMinutes = null;
      _error = null;
    });
    try {
      final values = await Future.wait<Object?>([
        widget.repository.getQuizDurationMinutes(year: year, subject: subject),
        if (!widget.isGuest)
          widget.repository.findActiveQuizSession(
            year: year,
            subject: subject,
            mode: _mode,
          ),
      ]);
      if (!mounted) return;
      setState(() {
        _durationMinutes = values[0]! as int;
        _activeSession = widget.isGuest ? null : values[1] as QuizSession?;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() => _error = _errorMessage(error));
    } finally {
      if (mounted) setState(() => _isCheckingSession = false);
    }
  }

  void _selectYear(int year) {
    final subjectsForYear = _categories
        .where((category) => category.year == year)
        .map((category) => category.subject)
        .toList();
    setState(() {
      _selectedYear = year;
      if (!subjectsForYear.contains(_selectedSubject)) {
        _selectedSubject = subjectsForYear.first;
      }
    });
    _loadSelection();
  }

  void _selectSubject(String subject) {
    setState(() => _selectedSubject = subject);
    _loadSelection();
  }

  void _selectMode(QuizMode mode) {
    setState(() => _mode = mode);
    _loadSelection();
  }

  Future<void> _resumeSession() async {
    final session = _activeSession;
    if (session == null) return;
    setState(() {
      _isStarting = true;
      _error = null;
    });
    try {
      final questions = await widget.repository.getSessionQuestions(session);
      await _openQuiz(
        session,
        questions,
        totalQuestionCount:
            _selectedCategory?.questionCount ?? questions.length,
      );
    } catch (error) {
      if (mounted) setState(() => _error = _errorMessage(error));
    } finally {
      if (mounted) setState(() => _isStarting = false);
    }
  }

  Future<void> _startNewSession() async {
    final year = _selectedYear;
    final subject = _selectedSubject;
    final durationMinutes = _durationMinutes;
    final category = _selectedCategory;
    if (year == null || subject == null || category == null) return;
    if (_mode == QuizMode.examination && durationMinutes == null) {
      setState(() => _error = 'Configure an exam duration before starting.');
      return;
    }

    FocusScope.of(context).unfocus();
    setState(() {
      _isStarting = true;
      _error = null;
    });
    try {
      final questions = await widget.repository.getQuizQuestions(
        year: year,
        subject: subject,
      );
      if (questions.isEmpty) {
        throw StateError('No published questions are available for this exam.');
      }
      final exerciseQuestions = (widget.isGuest || widget.isLimitedAccess)
          ? questions.take(widget.guestQuestionLimit).toList()
          : questions;
      if (widget.isGuest || widget.isLimitedAccess) {
        final consume = widget.onConsumeGuestExercise;
        if (consume == null) {
          throw StateError('Sample-exercise access is unavailable.');
        }
        await consume();
      }
      final session = await widget.repository.startQuizSession(
        year: year,
        subject: subject,
        questions: exerciseQuestions,
        mode: _mode,
        durationMinutes: durationMinutes ?? 1,
      );
      await _openQuiz(
        session,
        exerciseQuestions,
        totalQuestionCount: questions.length,
      );
    } catch (error) {
      if (mounted) setState(() => _error = _errorMessage(error));
    } finally {
      if (mounted) setState(() => _isStarting = false);
    }
  }

  Future<void> _openQuiz(QuizSession session, List<ExamQuestion> questions,
      {required int totalQuestionCount}) async {
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => PracticeQuizScreen(
          session: session,
          questions: questions,
          totalQuestionCount: totalQuestionCount,
          requiresUnlock: widget.isGuest || widget.isLimitedAccess,
          onUnlockAccess: widget.onUnlockAccess,
          onCreateAccount: widget.onCreateAccount,
          repository: widget.repository,
        ),
      ),
    );
    if (mounted) _loadSelection();
  }

  String _errorMessage(Object error) =>
      error.toString().replaceFirst(RegExp(r'^Exception: '), '');

  @override
  Widget build(BuildContext context) {
    final category = _selectedCategory;
    final hasCategories = category != null;
    final session = _activeSession;
    final isExam = _mode == QuizMode.examination;
    return Scaffold(
      appBar: AppBar(title: const Text('Build a quiz')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            const Text(
              'Choose your exam',
              style: TextStyle(
                color: AppTheme.ink,
                fontSize: 24,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              widget.isGuest
                  ? 'Try up to ${widget.guestQuestionLimit} questions. Guest activity stays on this phone.'
                  : widget.isLimitedAccess
                      ? 'The full question bank is synced to this phone. Try the first ${widget.guestQuestionLimit} questions in each exam; the rest unlock after payment verification. You can start ${widget.sampleExercisesPerDay} practice attempts each day.'
                      : 'Select a year and subject. Your exam progress is saved on this phone and works offline.',
              style: TextStyle(color: AppTheme.muted, height: 1.5),
            ),
            const SizedBox(height: 20),
            if (_isLoading)
              const Center(child: CircularProgressIndicator())
            else if (!hasCategories)
              const Card(
                child: Padding(
                  padding: EdgeInsets.all(16),
                  child: Text(
                    'No published questions are available on this phone yet. Connect to the internet and sync the question bank from the Practice screen.',
                    style: TextStyle(color: AppTheme.muted, height: 1.5),
                  ),
                ),
              )
            else ...[
              if (_years.length == 1) ...[
                Card(
                  color: AppTheme.green.withValues(alpha: 0.08),
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Icon(
                          Icons.info_outline_rounded,
                          color: AppTheme.deepGreen,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            'Only ${_years.single} questions are currently available on this device. '
                            'Sync again after more exam years are added to the question bank.',
                            style: const TextStyle(
                              color: AppTheme.ink,
                              height: 1.4,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 14),
              ],
              DropdownButtonFormField<int>(
                key: ValueKey('quiz-year-$_selectedYear'),
                initialValue: _selectedYear,
                decoration: const InputDecoration(labelText: 'Exam year'),
                items: _years
                    .map(
                      (year) => DropdownMenuItem(
                        value: year,
                        child: Text(year.toString()),
                      ),
                    )
                    .toList(),
                onChanged: _isStarting
                    ? null
                    : (year) {
                        if (year != null) _selectYear(year);
                      },
              ),
              const SizedBox(height: 14),
              DropdownButtonFormField<String>(
                key: ValueKey('quiz-subject-$_selectedSubject'),
                initialValue: _selectedSubject,
                decoration: const InputDecoration(labelText: 'Subject'),
                items: _subjects
                    .map(
                      (subject) => DropdownMenuItem(
                        value: subject,
                        child: Text(subject),
                      ),
                    )
                    .toList(),
                onChanged: _isStarting
                    ? null
                    : (subject) {
                        if (subject != null) _selectSubject(subject);
                      },
              ),
              const SizedBox(height: 12),
              if (_isCheckingSession)
                const LinearProgressIndicator()
              else
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Text(
                      '${category.questionCount} questions · ${_durationLabel(_durationMinutes)}',
                      style: const TextStyle(
                        color: AppTheme.ink,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              const SizedBox(height: 12),
              SegmentedButton<QuizMode>(
                segments: [
                  ButtonSegment(
                    value: QuizMode.practice,
                    icon: Icon(Icons.school_outlined),
                    label: Text('Practice'),
                  ),
                  if (!widget.isGuest)
                    ButtonSegment(
                      value: QuizMode.examination,
                      icon: const Icon(Icons.timer_outlined),
                      label: const Text('Examination'),
                    ),
                ],
                selected: {_mode},
                onSelectionChanged: _isStarting
                    ? null
                    : (selection) => _selectMode(selection.first),
              ),
              const SizedBox(height: 10),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Text(
                    isExam
                        ? 'Answers and explanations stay hidden until submission. The countdown continues from the saved start time if you leave and return.'
                        : 'See whether each answer is correct and read its explanation immediately.',
                    style: const TextStyle(
                      color: AppTheme.muted,
                      height: 1.45,
                    ),
                  ),
                ),
              ),
            ],
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(_error!, style: const TextStyle(color: Colors.red)),
            ],
            const SizedBox(height: 16),
            if (session != null && !widget.isGuest) ...[
              FilledButton.icon(
                onPressed: _isStarting ? null : _resumeSession,
                icon: const Icon(Icons.restore_rounded),
                label: Text(
                  'Resume ${session.mode == QuizMode.examination ? 'examination' : 'practice'}'
                  ' · ${session.selectedOptions.length}/${session.questionIds.length} answered',
                ),
              ),
              const SizedBox(height: 8),
            ],
            FilledButton.icon(
              onPressed: !hasCategories ||
                      _isLoading ||
                      _isStarting ||
                      _isCheckingSession ||
                      (isExam && _durationMinutes == null)
                  ? null
                  : _startNewSession,
              icon: _isStarting
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.play_arrow_rounded),
              label: Text(
                _isStarting
                    ? 'Preparing...'
                    : widget.isGuest
                        ? 'Start sample exercise'
                        : 'Start ${isExam ? 'examination' : 'practice'}',
              ),
            ),
            if (widget.isGuest) ...[
              const SizedBox(height: 8),
              Center(
                child: TextButton(
                  onPressed: widget.onCreateAccount,
                  child: Text(
                    'Create an account · ${widget.sampleExercisesPerDay} free sample/day',
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  String _durationLabel(int? minutes) {
    if (minutes == null) return 'Duration not configured';
    final hours = minutes ~/ 60;
    final remainingMinutes = minutes % 60;
    if (hours == 0) return '$remainingMinutes minutes';
    if (remainingMinutes == 0) return '$hours ${hours == 1 ? 'hour' : 'hours'}';
    return '$hours hr $remainingMinutes min';
  }
}
