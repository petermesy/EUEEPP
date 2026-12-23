import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';

import '../../config/app_theme.dart';
import '../../models/exam_question.dart';
import '../../models/practice_attempt.dart';
import '../../models/quiz_session.dart';
import '../../services/question_repository.dart';

class PracticeQuizScreen extends StatefulWidget {
  const PracticeQuizScreen({
    super.key,
    required this.session,
    required this.questions,
    required this.repository,
    this.totalQuestionCount,
    this.requiresUnlock = false,
    this.onUnlockAccess,
    this.onCreateAccount,
  });

  final QuizSession session;
  final List<ExamQuestion> questions;
  final QuestionRepository repository;
  final int? totalQuestionCount;
  final bool requiresUnlock;
  final VoidCallback? onUnlockAccess;
  final VoidCallback? onCreateAccount;

  @override
  State<PracticeQuizScreen> createState() => _PracticeQuizScreenState();
}

class _PracticeQuizScreenState extends State<PracticeQuizScreen>
    with WidgetsBindingObserver {
  late final Map<String, String> _selectedOptions =
      Map<String, String>.of(widget.session.selectedOptions);
  late int _currentIndex =
      widget.session.currentIndex.clamp(0, widget.questions.length - 1);
  late DateTime _now = DateTime.now();
  PracticeAttemptResult? _result;
  Timer? _timer;
  bool _isSubmitting = false;
  bool _isAskingAi = false;
  String? _error;
  QuestionAnswerResult? _aiAnswer;
  int _aiRequestId = 0;

  bool get _isExam => widget.session.mode == QuizMode.examination;
  bool get _isComplete => _result != null;
  ExamQuestion get _currentQuestion => widget.questions[_currentIndex];
  int get _unansweredCount => widget.questions.length - _selectedOptions.length;
  int get _totalQuestionCount {
    final total = widget.totalQuestionCount ?? widget.questions.length;
    return total < widget.questions.length ? widget.questions.length : total;
  }

  bool get _hasLockedQuestions =>
      widget.requiresUnlock && _totalQuestionCount > widget.questions.length;

  ScoredQuestionAnswer? get _currentFeedback {
    final result = _result;
    if (result != null) return result.answers[_currentIndex];
    if (widget.session.mode != QuizMode.practice) return null;
    final question = _currentQuestion;
    final selected = _selectedOptions[question.id];
    if (selected == null) return null;
    final correct = _normalizeOption(question.answer);
    return ScoredQuestionAnswer(
      question: question,
      selectedOption: _normalizeOption(selected),
      correctOption: correct,
      isCorrect: correct == null ? null : _normalizeOption(selected) == correct,
    );
  }

  String? _normalizeOption(String? value) {
    if (value == null) return null;
    final normalized = value.trim().toUpperCase();
    final match = RegExp(r'^([A-Z])(?:[.)\s:]|$)').firstMatch(normalized);
    if (match != null) return match.group(1);
    return RegExp(r'^[A-Z]$').hasMatch(normalized) ? normalized : null;
  }

  String _errorMessage(Object error) =>
      error.toString().replaceFirst(RegExp(r'^Exception: '), '');

  Duration get _remaining {
    final deadline = widget.session.deadline;
    if (deadline == null) return Duration.zero;
    final difference = deadline.difference(_now);
    if (difference.isNegative) return Duration.zero;
    final seconds = (difference.inMilliseconds / 1000).ceil();
    return Duration(seconds: seconds);
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (_isExam && widget.session.status != 'completed') {
      _updateClock();
      _timer =
          Timer.periodic(const Duration(seconds: 1), (_) => _updateClock());
      if (_remaining == Duration.zero) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _complete(expired: true);
        });
      }
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _isExam && !_isComplete) {
      _updateClock();
    }
  }

  void _updateClock() {
    if (!mounted || !_isExam || _isComplete) return;
    setState(() => _now = DateTime.now());
    if (_remaining == Duration.zero) unawaited(_complete(expired: true));
  }

  Future<void> _selectOption(String option) async {
    setState(() {
      _selectedOptions[_currentQuestion.id] = option;
      _error = null;
    });
    try {
      await _saveProgress();
    } catch (error) {
      if (mounted) setState(() => _error = _errorMessage(error));
    }
  }

  Future<void> _askAiTutor() async {
    if (_isAskingAi || _isExam) return;
    final requestId = ++_aiRequestId;
    final question = _currentQuestion;
    final options = question.options.entries
        .where((entry) => entry.value?.trim().isNotEmpty == true)
        .toList()
      ..sort((a, b) => a.key.compareTo(b.key));
    final prompt = [
      'Explain this EUEE practice question step by step using clear reasoning.',
      'Question source: ${question.subject}, ${question.sourceYear}'
          '${question.questionNumber == null ? '' : ', question ${question.questionNumber}'}',
      if (question.instructions?.isNotEmpty == true)
        'Instructions: ${question.instructions}',
      if (question.passage?.isNotEmpty == true) 'Passage: ${question.passage}',
      'Question: ${question.questionText}',
      if (options.isNotEmpty)
        'Options:\n${options.map((option) => '${option.key}. ${option.value}').join('\n')}',
      if (question.hasVisuals)
        'The source question includes a visual that may be needed to answer.',
      if (question.answer != null) 'Verified answer key: ${question.answer}',
      if (question.explanation?.isNotEmpty == true)
        'Verified explanation: ${question.explanation}',
    ].join('\n\n');

    setState(() {
      _isAskingAi = true;
      _error = null;
      _aiAnswer = null;
    });
    try {
      final result = await widget.repository.askQuestion(
        query: prompt,
        subject: question.subject,
        year: question.sourceYear,
      );
      if (mounted && requestId == _aiRequestId) {
        setState(() => _aiAnswer = result);
      }
    } catch (error) {
      if (!mounted || requestId != _aiRequestId) return;
      setState(() {
        _error =
            'AI Tutor needs an internet connection. ${_errorMessage(error)}';
      });
    } finally {
      if (mounted && requestId == _aiRequestId) {
        setState(() => _isAskingAi = false);
      }
    }
  }

  Future<void> _moveTo(int index) async {
    if (index < 0 || index >= widget.questions.length) return;
    if (_isComplete) {
      _aiRequestId += 1;
      setState(() {
        _currentIndex = index;
        _aiAnswer = null;
        _isAskingAi = false;
      });
      return;
    }
    try {
      await _saveProgress(currentIndex: index);
    } catch (error) {
      if (mounted) setState(() => _error = _errorMessage(error));
      return;
    }
    _aiRequestId += 1;
    if (mounted) {
      setState(() {
        _currentIndex = index;
        _aiAnswer = null;
        _isAskingAi = false;
      });
    }
  }

  void _requestUnlock() {
    final callback = widget.onUnlockAccess ?? widget.onCreateAccount;
    if (callback != null) {
      callback();
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          widget.requiresUnlock
              ? 'Create an account or unlock full access to continue.'
              : 'Unlock full access to continue.',
        ),
      ),
    );
  }

  Future<void> _saveProgress({int? currentIndex}) =>
      widget.repository.saveQuizProgress(
        sessionId: widget.session.id,
        currentIndex: currentIndex ?? _currentIndex,
        selectedOptions: _selectedOptions,
      );

  Future<void> _requestSubmit() async {
    if (_isSubmitting || _isComplete) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Submit examination?'),
        content: Text(
          _unansweredCount == 0
              ? 'You have answered all ${widget.questions.length} questions. Submit your examination now?'
              : '$_unansweredCount of ${widget.questions.length} questions are unanswered. Submit your examination anyway?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Continue exam'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Submit'),
          ),
        ],
      ),
    );
    if (confirmed == true) await _complete(expired: false);
  }

  Future<void> _finishPractice() => _complete(expired: false);

  Future<void> _complete({required bool expired}) async {
    if (_isSubmitting || _isComplete) return;
    setState(() {
      _isSubmitting = true;
      _error = null;
    });
    _timer?.cancel();
    try {
      await _saveProgress();
      final result = await widget.repository.completeQuizSession(
        sessionId: widget.session.id,
        questions: widget.questions,
      );
      if (mounted) setState(() => _result = result);
    } catch (error) {
      if (mounted) {
        setState(() {
          _error = error.toString().replaceFirst(RegExp(r'^Exception: '), '');
        });
      }
      if (_isExam && !expired && mounted) {
        _timer = Timer.periodic(
          const Duration(seconds: 1),
          (_) => _updateClock(),
        );
      }
    } finally {
      if (mounted) setState(() => _isSubmitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final question = _currentQuestion;
    final selectedOption = _selectedOptions[question.id];
    final feedback = _currentFeedback;
    final showFeedback = _isComplete ||
        (widget.session.mode == QuizMode.practice && selectedOption != null);
    final progress = (_currentIndex + 1) / _totalQuestionCount;

    return Scaffold(
      appBar: AppBar(
        title: Text(
          '${widget.session.subject} ${widget.session.year} · '
          '${_isComplete ? 'Results' : _isExam ? 'Examination' : 'Practice'}',
        ),
        actions: [
          if (_isExam && !_isComplete)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              child: _TimerBadge(
                remaining: _remaining,
                warning: _remaining <= const Duration(minutes: 5),
              ),
            ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (_result case final result?)
                    _ScoreSummary(result: result)
                  else ...[
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          'Question ${_currentIndex + 1} of $_totalQuestionCount',
                          style: const TextStyle(
                            color: AppTheme.ink,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        Text(
                          '${_selectedOptions.length} answered · $_unansweredCount left',
                          style: const TextStyle(
                            color: AppTheme.muted,
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    LinearProgressIndicator(value: progress),
                  ],
                  const SizedBox(height: 8),
                  _QuestionNavigator(
                    questions: widget.questions,
                    totalQuestionCount: _totalQuestionCount,
                    selectedOptions: _selectedOptions,
                    currentIndex: _currentIndex,
                    onSelect: _moveTo,
                    onLockedTap: _requestUnlock,
                  ),
                ],
              ),
            ),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _QuestionCard(
                      index: _currentIndex,
                      total: _totalQuestionCount,
                      question: question,
                      selectedOption: selectedOption,
                      feedback: feedback,
                      showFeedback: showFeedback,
                      interactive: !_isComplete,
                      onSelected: _isComplete ? null : _selectOption,
                    ),
                    if (!_isExam && !_isComplete) ...[
                      const SizedBox(height: 10),
                      FilledButton.tonalIcon(
                        onPressed: _isAskingAi ? null : _askAiTutor,
                        icon: _isAskingAi
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(Icons.auto_awesome_rounded),
                        label: Text(
                          _isAskingAi
                              ? 'AI Tutor is explaining...'
                              : 'Explain with AI Tutor',
                        ),
                      ),
                    ],
                    if (_aiAnswer case final answer?) ...[
                      const SizedBox(height: 10),
                      Card(
                        color: const Color(0xFFF0F5F0),
                        child: Padding(
                          padding: const EdgeInsets.all(14),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Row(
                                children: [
                                  Icon(
                                    Icons.auto_awesome_rounded,
                                    color: AppTheme.deepGreen,
                                  ),
                                  SizedBox(width: 8),
                                  Text(
                                    'AI Tutor explanation',
                                    style: TextStyle(
                                      color: AppTheme.deepGreen,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 10),
                              MarkdownBody(
                                data: answer.answer,
                                selectable: true,
                                styleSheet: MarkdownStyleSheet.fromTheme(
                                  Theme.of(context),
                                ).copyWith(
                                  p: const TextStyle(
                                    color: AppTheme.ink,
                                    fontSize: 14,
                                    height: 1.48,
                                  ),
                                  h1: const TextStyle(
                                    color: AppTheme.ink,
                                    fontSize: 21,
                                    fontWeight: FontWeight.w800,
                                  ),
                                  h2: const TextStyle(
                                    color: AppTheme.ink,
                                    fontSize: 18,
                                    fontWeight: FontWeight.w800,
                                  ),
                                  h3: const TextStyle(
                                    color: AppTheme.ink,
                                    fontSize: 16,
                                    fontWeight: FontWeight.w700,
                                  ),
                                  listBullet: const TextStyle(
                                    color: AppTheme.green,
                                    fontSize: 14,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Text(_error!, style: const TextStyle(color: Colors.red)),
              ),
            _NavigationBar(
              currentIndex: _currentIndex,
              total: _totalQuestionCount,
              accessibleTotal: widget.questions.length,
              hasLockedQuestions: _hasLockedQuestions,
              isComplete: _isComplete,
              isExam: _isExam,
              isSubmitting: _isSubmitting,
              onPrevious: () => _moveTo(_currentIndex - 1),
              onNext: () => _moveTo(_currentIndex + 1),
              onUnlock: _requestUnlock,
              onSubmit: _isExam ? _requestSubmit : _finishPractice,
            ),
          ],
        ),
      ),
    );
  }
}

class _TimerBadge extends StatelessWidget {
  const _TimerBadge({required this.remaining, required this.warning});

  final Duration remaining;
  final bool warning;

  @override
  Widget build(BuildContext context) {
    final minutes = remaining.inMinutes;
    final seconds = remaining.inSeconds % 60;
    final text =
        '${minutes.toString().padLeft(2, '0')}:${seconds.toString().padLeft(2, '0')}';
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
      decoration: BoxDecoration(
        color: warning ? const Color(0xFFFFE6E3) : const Color(0xFFE8F1EB),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(
        text,
        key: const ValueKey('exam-countdown'),
        style: TextStyle(
          color: warning ? Colors.red.shade800 : AppTheme.deepGreen,
          fontFeatures: const [FontFeature.tabularFigures()],
          fontWeight: FontWeight.w800,
        ),
      ),
    );
  }
}

class _QuestionNavigator extends StatelessWidget {
  const _QuestionNavigator({
    required this.questions,
    required this.totalQuestionCount,
    required this.selectedOptions,
    required this.currentIndex,
    required this.onSelect,
    required this.onLockedTap,
  });

  final List<ExamQuestion> questions;
  final int totalQuestionCount;
  final Map<String, String> selectedOptions;
  final int currentIndex;
  final ValueChanged<int> onSelect;
  final VoidCallback onLockedTap;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 44,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: totalQuestionCount,
        separatorBuilder: (_, __) => const SizedBox(width: 6),
        itemBuilder: (context, index) {
          final locked = index >= questions.length;
          final answered =
              !locked && selectedOptions.containsKey(questions[index].id);
          final current = currentIndex == index;
          final color = current
              ? AppTheme.deepGreen
              : answered
                  ? const Color(0xFFE2F1E3)
                  : locked
                      ? const Color(0xFFE5E7EB)
                      : const Color(0xFFF0F1F2);
          return Tooltip(
            message: locked
                ? 'Question ${index + 1}, locked — unlock full access'
                : 'Question ${index + 1}${answered ? ', answered' : ', unanswered'}',
            child: InkWell(
              key: ValueKey('question-nav-$index'),
              borderRadius: BorderRadius.circular(8),
              onTap: locked ? onLockedTap : () => onSelect(index),
              child: Container(
                width: 40,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: color,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: current ? AppTheme.deepGreen : Colors.transparent,
                    width: 2,
                  ),
                ),
                child: locked
                    ? Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Text(
                            '${index + 1}',
                            style: const TextStyle(
                              color: AppTheme.muted,
                              fontSize: 12,
                              height: 1,
                            ),
                          ),
                          const Icon(
                            Icons.lock_outline_rounded,
                            size: 12,
                            color: AppTheme.muted,
                          ),
                        ],
                      )
                    : Text(
                        '${index + 1}',
                        style: TextStyle(
                          color: current ? Colors.white : AppTheme.ink,
                          fontWeight: answered || current
                              ? FontWeight.w700
                              : FontWeight.normal,
                        ),
                      ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _QuestionCard extends StatelessWidget {
  const _QuestionCard({
    required this.index,
    required this.total,
    required this.question,
    required this.selectedOption,
    required this.feedback,
    required this.showFeedback,
    required this.interactive,
    required this.onSelected,
  });

  final int index;
  final int total;
  final ExamQuestion question;
  final String? selectedOption;
  final ScoredQuestionAnswer? feedback;
  final bool showFeedback;
  final bool interactive;
  final ValueChanged<String>? onSelected;

  @override
  Widget build(BuildContext context) {
    final displayImages = question.displayImages;
    final hasCompleteQuestionImage =
        displayImages.any((image) => image.label == 'complete-question');
    final optionLabels = <String>{
      ...question.options.entries
          .where((entry) =>
              hasCompleteQuestionImage ||
              entry.value?.trim().isNotEmpty == true)
          .map((entry) => entry.key),
      ...displayImages
          .where((image) => image.choiceLabel != null)
          .map((image) => image.choiceLabel!),
    }.toList()
      ..sort();

    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Question ${index + 1} of $total',
              style: const TextStyle(
                color: AppTheme.deepGreen,
                fontSize: 13,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 12),
            Text(
              question.questionText,
              style: const TextStyle(
                color: AppTheme.ink,
                fontSize: 17,
                fontWeight: FontWeight.w600,
                height: 1.45,
              ),
            ),
            if (question.instructions?.isNotEmpty == true) ...[
              const SizedBox(height: 8),
              Text(question.instructions!, style: const TextStyle(height: 1.4)),
            ],
            if (question.passage?.isNotEmpty == true) ...[
              const SizedBox(height: 8),
              Text(question.passage!, style: const TextStyle(height: 1.4)),
            ],
            for (final image in displayImages) _QuizImage(image: image),
            const SizedBox(height: 12),
            RadioGroup<String>(
              groupValue: selectedOption,
              onChanged: (value) {
                if (interactive && value != null) onSelected?.call(value);
              },
              child: Column(
                children: [
                  for (final option in optionLabels)
                    RadioListTile<String>(
                      key: ValueKey('answer-option-$option'),
                      contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                      dense: true,
                      selected: selectedOption == option,
                      tileColor: selectedOption == option
                          ? const Color(0xFFE8F1EB)
                          : null,
                      title: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '$option. ${question.options[option] ?? ''}',
                            style: TextStyle(
                              color: AppTheme.ink,
                              fontWeight: selectedOption == option
                                  ? FontWeight.w700
                                  : FontWeight.normal,
                            ),
                          ),
                        ],
                      ),
                      value: option,
                    ),
                ],
              ),
            ),
            if (showFeedback) ...[
              const Divider(height: 24),
              if (feedback?.correctOption == null)
                const Text(
                  'This question has no verified answer key and is not included in the score.',
                  style: TextStyle(color: AppTheme.muted, height: 1.4),
                )
              else ...[
                Text(
                  feedback!.isCorrect == true
                      ? 'Correct — ${feedback!.correctOption}'
                      : feedback!.selectedOption == null
                          ? 'Unanswered — correct answer: ${feedback!.correctOption}'
                          : 'Incorrect — correct answer: ${feedback!.correctOption}',
                  style: TextStyle(
                    color: feedback!.isCorrect == true
                        ? AppTheme.deepGreen
                        : Colors.red.shade700,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                if (question.explanation?.isNotEmpty == true) ...[
                  const SizedBox(height: 7),
                  Text(
                    question.explanation!,
                    style: const TextStyle(height: 1.45),
                  ),
                ],
              ],
            ],
          ],
        ),
      ),
    );
  }
}

class _ScoreSummary extends StatelessWidget {
  const _ScoreSummary({required this.result});

  final PracticeAttemptResult result;

  @override
  Widget build(BuildContext context) {
    return Card(
      color: const Color(0xFFE2F1E3),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '${result.correctAnswers} / ${result.totalQuestions} correct · '
              '${result.scorePercent.toStringAsFixed(1)}%',
              style: const TextStyle(
                color: AppTheme.ink,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              '${result.incorrectAnswers} incorrect · '
              '${result.unansweredQuestions} unanswered'
              '${result.unscoredQuestions == 0 ? '' : ' · ${result.unscoredQuestions} unscored'}',
              style: const TextStyle(color: AppTheme.muted, fontSize: 12),
            ),
            const Text(
              'Review every question below. Results are saved on this phone.',
              style: TextStyle(color: AppTheme.muted, fontSize: 11),
            ),
          ],
        ),
      ),
    );
  }
}

class _NavigationBar extends StatelessWidget {
  const _NavigationBar({
    required this.currentIndex,
    required this.total,
    required this.accessibleTotal,
    required this.hasLockedQuestions,
    required this.isComplete,
    required this.isExam,
    required this.isSubmitting,
    required this.onPrevious,
    required this.onNext,
    required this.onUnlock,
    required this.onSubmit,
  });

  final int currentIndex;
  final int total;
  final int accessibleTotal;
  final bool hasLockedQuestions;
  final bool isComplete;
  final bool isExam;
  final bool isSubmitting;
  final VoidCallback onPrevious;
  final VoidCallback onNext;
  final VoidCallback onUnlock;
  final VoidCallback onSubmit;

  @override
  Widget build(BuildContext context) {
    final isLast = currentIndex == total - 1;
    final isLastAccessible = currentIndex == accessibleTotal - 1;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (!isComplete && hasLockedQuestions && isLastAccessible) ...[
            Text(
              'Unlock full access to reach ${total - accessibleTotal} more questions.',
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: AppTheme.muted,
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 8),
          ],
          Row(
            children: [
              OutlinedButton.icon(
                onPressed: currentIndex == 0 ? null : onPrevious,
                icon: const Icon(Icons.arrow_back_rounded),
                label: const Text('Previous'),
              ),
              const Spacer(),
              if (!isComplete && hasLockedQuestions && isLastAccessible)
                FilledButton.icon(
                  onPressed: isSubmitting ? null : onUnlock,
                  icon: const Icon(Icons.lock_open_rounded),
                  label: const Text('Unlock to continue'),
                )
              else if (!isComplete)
                FilledButton.icon(
                  onPressed: isSubmitting
                      ? null
                      : isLast
                          ? onSubmit
                          : onNext,
                  icon: isSubmitting
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : Icon(
                          isLast
                              ? Icons.check_rounded
                              : Icons.arrow_forward_rounded,
                        ),
                  label: Text(
                    isSubmitting
                        ? 'Submitting...'
                        : isLast
                            ? isExam
                                ? 'Submit examination'
                                : 'Finish practice'
                            : 'Next',
                  ),
                )
              else if (!isLast)
                FilledButton.icon(
                  onPressed: onNext,
                  icon: const Icon(Icons.arrow_forward_rounded),
                  label: const Text('Next'),
                )
              else
                FilledButton.icon(
                  onPressed: onPrevious,
                  icon: const Icon(Icons.replay_rounded),
                  label: const Text('Review again'),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _QuizImage extends StatelessWidget {
  const _QuizImage({required this.image});

  final ExamQuestionImage image;

  @override
  Widget build(BuildContext context) {
    final imageFile = image.localPath;
    final isCompleteQuestion = image.label == 'complete-question';
    final Widget content = imageFile == null
        ? Image.network(
            image.url,
            height: isCompleteQuestion ? null : 180,
            width: double.infinity,
            fit: BoxFit.contain,
            errorBuilder: (_, __, ___) => _imageError(),
          )
        : Image.file(
            File(imageFile),
            height: isCompleteQuestion ? null : 180,
            width: double.infinity,
            fit: BoxFit.contain,
            errorBuilder: (_, __, ___) => _imageError(),
          );
    return Padding(
      key: ValueKey('quiz-question-image-${image.url}'),
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: content,
    );
  }

  Widget _imageError() => const SizedBox(
        height: 90,
        child: Center(
          child: Text(
            'Question image could not be loaded.',
            style: TextStyle(color: AppTheme.muted, fontSize: 12),
          ),
        ),
      );
}
