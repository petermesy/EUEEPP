import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';

import '../../config/app_theme.dart';
import '../../models/exam_question.dart';
import '../../services/question_repository.dart';
import 'practice_quiz_setup_screen.dart';

class PracticeScreen extends StatefulWidget {
  const PracticeScreen({
    super.key,
    this.repository,
    this.onAskAiTutor,
    this.isGuest = false,
    this.isLimitedAccess = false,
    this.guestQuestionLimit = 10,
    this.sampleExercisesPerDay = 1,
    this.onConsumeGuestExercise,
    this.onCreateAccount,
    this.onUnlockAccess,
  });

  final QuestionRepository? repository;
  final ValueChanged<String>? onAskAiTutor;
  final bool isGuest;
  final bool isLimitedAccess;
  final int guestQuestionLimit;
  final int sampleExercisesPerDay;
  final Future<void> Function()? onConsumeGuestExercise;
  final VoidCallback? onCreateAccount;
  final VoidCallback? onUnlockAccess;

  @override
  State<PracticeScreen> createState() => _PracticeScreenState();
}

class _PracticeScreenState extends State<PracticeScreen> {
  final _queryController = TextEditingController();
  String _subject = 'Any subject';
  String _year = 'Any year';
  QuestionSearchResult? _result;
  String? _error;
  bool _isSearching = false;
  bool _isAsking = false;
  bool _isSyncing = false;
  bool _hasOfflineQuestions = false;
  bool _searchMatchesLockedQuestions = false;
  String? _isAskingQuestionId;
  String _syncStatus = 'Preparing offline question bank...';
  QuestionAnswerResult? _aiAnswer;

  @override
  void initState() {
    super.initState();
    unawaited(_prepareOfflineQuestionBank());
  }

  @override
  void dispose() {
    _queryController.dispose();
    super.dispose();
  }

  Future<void> _syncQuestionBank({bool force = false}) async {
    if (widget.isGuest) {
      if (mounted) {
        setState(() {
          _syncStatus =
              'Create an account or sign in to sync the question bank.';
        });
      }
      return;
    }
    final repository = widget.repository;
    if (repository == null || _isSyncing) return;
    setState(() {
      _isSyncing = true;
      _syncStatus = 'Syncing questions and images for offline use...';
    });
    try {
      final result = await repository.syncQuestionBank(force: force);
      if (!mounted) return;
      setState(() {
        _hasOfflineQuestions = result.questionCount > 0;
        _syncStatus = result.usedOfflineCache
            ? 'Offline mode: ${result.questionCount} questions are saved on this phone.'
            : widget.isLimitedAccess
                ? '${result.questionCount} questions synced. The first ${widget.guestQuestionLimit} questions in each exam are available; unlock full access for the rest.'
                : widget.isGuest
                    ? '${result.questionCount} questions synced. Guest practice stays limited to the free sample.'
                    : '${result.questionCount} questions are ready to use offline.';
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _syncStatus =
            'Could not sync offline questions: ${error.toString().replaceFirst(RegExp(r'^Exception: '), '')}';
      });
    } finally {
      if (mounted) setState(() => _isSyncing = false);
    }
  }

  Future<void> _prepareOfflineQuestionBank() async {
    if (widget.isGuest) {
      setState(() {
        _syncStatus = 'Create an account or sign in to sync the question bank.';
      });
      return;
    }
    final repository = widget.repository;
    if (repository == null) return;
    var shouldForceFullGuestSync = false;
    try {
      final cachedCount = await repository.cachedQuestionCount();
      shouldForceFullGuestSync = widget.isGuest &&
          cachedCount > 0 &&
          cachedCount <= widget.guestQuestionLimit;
      if (mounted) setState(() => _hasOfflineQuestions = cachedCount > 0);
    } catch (error) {
      if (mounted) {
        setState(() {
          _syncStatus =
              'Could not read the offline question bank: ${error.toString().replaceFirst(RegExp(r'^Exception: '), '')}';
        });
      }
    }
    await _syncQuestionBank(force: shouldForceFullGuestSync);
  }

  Future<void> _search() async {
    FocusScope.of(context).unfocus();
    if (_isSyncing && !_hasOfflineQuestions) {
      setState(() =>
          _error = 'Wait for the first question-bank download to finish.');
      return;
    }
    final query = _queryController.text.trim();
    if (query.length < 2) {
      setState(() => _error = 'Enter at least two characters to search.');
      return;
    }
    if (widget.repository == null) {
      setState(
          () => _error = 'Question search is unavailable in this preview.');
      return;
    }
    setState(() {
      _isSearching = true;
      _error = null;
      _aiAnswer = null;
      _searchMatchesLockedQuestions = false;
    });
    try {
      final result = await widget.repository!.searchQuestions(
        query: query,
        subject: _subject == 'Any subject' ? null : _subject,
        year: _year == 'Any year' ? null : int.parse(_year),
      );
      var displayedResult = result;
      var matchesLockedQuestions = false;
      if (widget.isGuest || widget.isLimitedAccess) {
        final accessibleIds = await _previewQuestionIds(
          result.items,
          widget.repository!,
        );
        final accessibleItems = result.items
            .where((question) => accessibleIds.contains(question.id))
            .toList(growable: false);
        matchesLockedQuestions = accessibleItems.length < result.items.length;
        displayedResult = QuestionSearchResult(
          status: accessibleItems.isEmpty ? 'no_results' : result.status,
          answer: accessibleItems.isEmpty && matchesLockedQuestions
              ? 'Matching questions are locked. Unlock full access to practise them.'
              : result.answer,
          generatedContent: result.generatedContent,
          items: accessibleItems,
        );
      }
      if (!mounted) return;
      setState(() {
        _result = displayedResult;
        _searchMatchesLockedQuestions = matchesLockedQuestions;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error.toString().replaceFirst(RegExp(r'^Exception: '), '');
        _aiAnswer = null;
      });
    } finally {
      if (mounted) setState(() => _isSearching = false);
    }
  }

  Future<Set<String>> _previewQuestionIds(
    List<ExamQuestion> searchResults,
    QuestionRepository repository,
  ) async {
    final categories = <String, ExamQuestion>{};
    for (final question in searchResults) {
      final key = '${question.sourceYear}|${question.subject.toLowerCase()}';
      categories.putIfAbsent(key, () => question);
    }

    final accessibleIds = <String>{};
    for (final question in categories.values) {
      final categoryQuestions = await repository.getQuizQuestions(
        year: question.sourceYear,
        subject: question.subject,
      );
      accessibleIds.addAll(
        categoryQuestions
            .take(widget.guestQuestionLimit)
            .map((item) => item.id),
      );
    }
    return accessibleIds;
  }

  Future<void> _askAi() async {
    FocusScope.of(context).unfocus();
    final query = _queryController.text.trim();
    if (query.length < 3) {
      setState(
          () => _error = 'Enter at least three characters for the AI tutor.');
      return;
    }
    final repository = widget.repository;
    if (repository == null) {
      setState(() => _error = 'The AI tutor is unavailable in this preview.');
      return;
    }
    final handoff = widget.onAskAiTutor;
    if (handoff != null) {
      handoff([
        query,
        if (_subject != 'Any subject') 'Subject: $_subject',
        if (_year != 'Any year') 'Exam year: $_year',
      ].join('\n'));
      return;
    }
    setState(() {
      _isAsking = true;
      _error = null;
      _aiAnswer = null;
    });
    try {
      final result = await repository.askQuestion(
        query: query,
        subject: _subject == 'Any subject' ? null : _subject,
        year: _year == 'Any year' ? null : int.parse(_year),
      );
      if (mounted) setState(() => _aiAnswer = result);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error =
            'AI answers require an internet connection. ${error.toString().replaceFirst(RegExp(r'^Exception: '), '')}';
      });
    } finally {
      if (mounted) setState(() => _isAsking = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: const EdgeInsets.fromLTRB(20, 24, 20, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (_result == null) ...[
            const Text(
              'Practice',
              style: TextStyle(
                color: AppTheme.ink,
                fontSize: 27,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 6),
            const Text(
              'Find past exam questions or ask the AI tutor to explain a topic.',
              style:
                  TextStyle(color: AppTheme.muted, fontSize: 14, height: 1.5),
            ),
            if (widget.repository != null) ...[
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  onPressed: _isSyncing && !_hasOfflineQuestions
                      ? null
                      : () => Navigator.of(context).push(
                            MaterialPageRoute<void>(
                              builder: (_) => PracticeQuizSetupScreen(
                                repository: widget.repository!,
                                isGuest: widget.isGuest,
                                isLimitedAccess: widget.isLimitedAccess,
                                guestQuestionLimit: widget.guestQuestionLimit,
                                onConsumeGuestExercise:
                                    widget.onConsumeGuestExercise,
                                onCreateAccount: widget.onCreateAccount,
                                onUnlockAccess: widget.onUnlockAccess,
                                sampleExercisesPerDay:
                                    widget.sampleExercisesPerDay,
                              ),
                            ),
                          ),
                  icon: const Icon(Icons.fact_check_outlined),
                  label: const Text('Take a quiz by year and subject'),
                ),
              ),
            ],
            if (widget.isGuest || widget.isLimitedAccess)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(
                  widget.isGuest
                      ? 'Guest practice includes up to ${widget.guestQuestionLimit} questions per exercise and ${widget.sampleExercisesPerDay} sample exercise(s) each day.'
                      : 'Free practice includes up to ${widget.guestQuestionLimit} questions per exam and ${widget.sampleExercisesPerDay} practice attempts each day.',
                  style: const TextStyle(
                    color: AppTheme.muted,
                    fontSize: 12,
                    height: 1.4,
                  ),
                ),
              ),
          ] else ...[
            _buildResultsHeader(),
            const SizedBox(height: 10),
          ],
          const SizedBox(height: 14),
          _SearchPanel(
            controller: _queryController,
            subject: _subject,
            year: _year,
            isBusy: _isSearching ||
                _isAsking ||
                (_isSyncing && !_hasOfflineQuestions),
            isSearching: _isSearching || (_isSyncing && !_hasOfflineQuestions),
            isAsking: _isAsking,
            onSubjectChanged: (value) => setState(() => _subject = value),
            onYearChanged: (value) => setState(() => _year = value),
            onSearch: _search,
            onAskAi: _askAi,
          ),
          if (_result == null) ...[
            const SizedBox(height: 10),
            _ReviewNotice(
              status: _syncStatus,
              isSyncing: _isSyncing,
              isGuest: widget.isGuest,
              onSync: () => _syncQuestionBank(force: true),
              onCreateAccount: widget.onCreateAccount,
            ),
          ],
          if (_error != null) ...[
            const SizedBox(height: 8),
            Text(
              _error!,
              style: const TextStyle(color: Colors.red, fontSize: 13),
            ),
          ],
          const SizedBox(height: 10),
          if (_isSearching)
            const SizedBox(
              height: 200,
              child: Center(child: CircularProgressIndicator()),
            )
          else
            _buildResults(),
        ],
      ),
    );
  }

  Widget _buildResultsHeader() {
    final result = _result!;
    final count = result.items.length;
    final resultLabel = result.items.isEmpty
        ? 'No matching questions found'
        : '$count question${count == 1 ? '' : 's'} found';
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Search results',
                style: TextStyle(
                  color: AppTheme.ink,
                  fontSize: 24,
                  fontWeight: FontWeight.w800,
                ),
              ),
              Text(
                '$resultLabel · available offline',
                style: const TextStyle(
                  color: AppTheme.muted,
                  fontSize: 12,
                  height: 1.4,
                ),
              ),
            ],
          ),
        ),
        TextButton.icon(
          onPressed: () {
            setState(() {
              _result = null;
              _aiAnswer = null;
              _error = null;
              _searchMatchesLockedQuestions = false;
              _queryController.clear();
            });
          },
          icon: const Icon(Icons.add_rounded),
          label: const Text('New search'),
        ),
      ],
    );
  }

  Widget _buildResults() {
    final result = _result;
    if (result == null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_aiAnswer != null) ...[
            _AiAnswerCard(result: _aiAnswer!),
            const SizedBox(height: 10),
          ],
          const SizedBox(
            height: 200,
            child: Center(child: _PracticeEmptyState()),
          ),
          const SizedBox(height: 16),
        ],
      );
    }
    if (result.items.isEmpty) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_aiAnswer != null) ...[
            _AiAnswerCard(result: _aiAnswer!),
            const SizedBox(height: 10),
          ],
          Padding(
            padding: const EdgeInsets.all(20),
            child: Text(
              result.answer,
              textAlign: TextAlign.center,
              style: const TextStyle(color: AppTheme.muted, height: 1.5),
            ),
          ),
          if (_searchMatchesLockedQuestions &&
              (widget.onUnlockAccess != null || widget.onCreateAccount != null))
            Align(
              child: TextButton.icon(
                onPressed: widget.isGuest
                    ? widget.onCreateAccount
                    : widget.onUnlockAccess,
                icon: const Icon(Icons.lock_open_rounded),
                label: Text(
                  widget.isGuest ? 'Create an account' : 'Unlock full access',
                ),
              ),
            ),
          const SizedBox(height: 16),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_aiAnswer != null) ...[
          _AiAnswerCard(result: _aiAnswer!),
          const SizedBox(height: 10),
        ],
        if (result.items.isNotEmpty && widget.repository != null) ...[
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => PracticeQuizSetupScreen(
                    repository: widget.repository!,
                    isGuest: widget.isGuest,
                    isLimitedAccess: widget.isLimitedAccess,
                    guestQuestionLimit: widget.guestQuestionLimit,
                    onConsumeGuestExercise: widget.onConsumeGuestExercise,
                    onCreateAccount: widget.onCreateAccount,
                    onUnlockAccess: widget.onUnlockAccess,
                    sampleExercisesPerDay: widget.sampleExercisesPerDay,
                    initialYear: result.items.first.sourceYear,
                    initialSubject: result.items.first.subject,
                  ),
                ),
              ),
              icon: const Icon(Icons.quiz_outlined),
              label: Text(
                'Build ${widget.isGuest || widget.isLimitedAccess ? 'sample' : 'full'} ${result.items.first.subject} '
                '${result.items.first.sourceYear} quiz',
              ),
            ),
          ),
          const SizedBox(height: 10),
        ],
        if (_searchMatchesLockedQuestions)
          Align(
            child: TextButton.icon(
              onPressed: widget.isGuest
                  ? widget.onCreateAccount
                  : widget.onUnlockAccess,
              icon: const Icon(Icons.lock_outline_rounded),
              label: Text(
                widget.isGuest
                    ? 'Some matches are locked · Create an account'
                    : 'Some matches are locked · Unlock full access',
              ),
            ),
          ),
        for (final question in result.items) ...[
          _QuestionCard(
            question: question,
            onAskAiTutor: () => _askAiAboutQuestion(question),
            isAsking: _isAskingQuestionId == question.id,
          ),
          const SizedBox(height: 10),
        ],
        const SizedBox(height: 16),
      ],
    );
  }

  Future<void> _askAiAboutQuestion(ExamQuestion question) async {
    FocusScope.of(context).unfocus();
    final options = question.options.entries
        .where((entry) => entry.value != null && entry.value!.trim().isNotEmpty)
        .toList()
      ..sort((a, b) => a.key.compareTo(b.key));
    final prompt = [
      'Please answer this EUEE question and explain the reasoning step by step.',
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
      'If no verified answer key is available, solve it and clearly label the answer as unverified.',
    ].join('\n\n');
    final handoff = widget.onAskAiTutor;
    if (handoff != null) {
      handoff(prompt);
      return;
    }

    final repository = widget.repository;
    if (repository == null) {
      setState(() => _error = 'The AI tutor is unavailable in this preview.');
      return;
    }
    setState(() {
      _isAskingQuestionId = question.id;
      _error = null;
      _aiAnswer = null;
    });
    try {
      final result = await repository.askQuestion(
        query: prompt,
        subject: question.subject,
        year: question.sourceYear,
      );
      if (mounted) setState(() => _aiAnswer = result);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error =
            'AI answers need an internet connection. ${error.toString().replaceFirst(RegExp(r'^Exception: '), '')}';
      });
    } finally {
      if (mounted) setState(() => _isAskingQuestionId = null);
    }
  }
}

class _SearchPanel extends StatelessWidget {
  const _SearchPanel({
    required this.controller,
    required this.subject,
    required this.year,
    required this.isBusy,
    required this.isSearching,
    required this.isAsking,
    required this.onSubjectChanged,
    required this.onYearChanged,
    required this.onSearch,
    required this.onAskAi,
  });

  final TextEditingController controller;
  final String subject;
  final String year;
  final bool isBusy;
  final bool isSearching;
  final bool isAsking;
  final ValueChanged<String> onSubjectChanged;
  final ValueChanged<String> onYearChanged;
  final VoidCallback onSearch;
  final VoidCallback onAskAi;

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          children: [
            TextField(
              controller: controller,
              textInputAction: TextInputAction.search,
              onSubmitted: (_) => onSearch(),
              decoration: InputDecoration(
                hintText: 'Type a topic (e.g. Lenz’s law)',
                prefixIcon: const Icon(Icons.search_rounded),
                suffixIcon: IconButton(
                  tooltip: 'Search questions',
                  onPressed: isBusy ? null : onSearch,
                  icon: const Icon(Icons.arrow_forward_rounded),
                ),
              ),
            ),
            const SizedBox(height: 10),
            LayoutBuilder(
              builder: (context, constraints) {
                final subjectFilter = DropdownButtonFormField<String>(
                  initialValue: subject,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'Subject',
                    contentPadding:
                        EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  ),
                  items: const [
                    'Any subject',
                    'Biology',
                    'Chemistry',
                    'English',
                    'Mathematics',
                    'Physics',
                    'Aptitude',
                  ]
                      .map(
                        (value) => DropdownMenuItem(
                          value: value,
                          child: Text(value, overflow: TextOverflow.ellipsis),
                        ),
                      )
                      .toList(),
                  onChanged: isBusy
                      ? null
                      : (value) {
                          if (value != null) onSubjectChanged(value);
                        },
                );
                final yearFilter = DropdownButtonFormField<String>(
                  initialValue: year,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'Exam year',
                    contentPadding:
                        EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  ),
                  items: const [
                    'Any year',
                    '2016',
                    '2017',
                    '2018',
                  ]
                      .map(
                        (value) => DropdownMenuItem(
                          value: value,
                          child: Text(value),
                        ),
                      )
                      .toList(),
                  onChanged: isBusy
                      ? null
                      : (value) {
                          if (value != null) onYearChanged(value);
                        },
                );
                if (constraints.maxWidth < 380) {
                  return Column(
                    children: [
                      subjectFilter,
                      const SizedBox(height: 8),
                      yearFilter,
                    ],
                  );
                }
                return Row(
                  children: [
                    Expanded(child: subjectFilter),
                    const SizedBox(width: 8),
                    Expanded(child: yearFilter),
                  ],
                );
              },
            ),
            const SizedBox(height: 8),
            LayoutBuilder(
              builder: (context, constraints) {
                final searchButton = FilledButton.icon(
                  onPressed: isBusy ? null : onSearch,
                  icon: const Icon(Icons.search_rounded),
                  label: Text(
                    isSearching ? 'Searching...' : 'Find questions offline',
                  ),
                );
                final aiButton = Tooltip(
                  message:
                      isAsking ? 'Asking AI tutor' : 'Ask AI tutor (online)',
                  child: FilledButton.tonalIcon(
                    onPressed: isBusy ? null : onAskAi,
                    icon: isAsking
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.auto_awesome_rounded),
                    label: Text(isAsking ? 'Asking...' : 'Ask AI tutor'),
                  ),
                );
                if (constraints.maxWidth < 380) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      searchButton,
                      const SizedBox(height: 8),
                      aiButton,
                    ],
                  );
                }
                return Row(
                  children: [
                    Expanded(child: searchButton),
                    const SizedBox(width: 8),
                    Expanded(child: aiButton),
                  ],
                );
              },
            ),
            const SizedBox(height: 6),
            const Align(
              alignment: Alignment.centerLeft,
              child: Text(
                'AI answers need an internet connection.',
                style: TextStyle(color: AppTheme.muted, fontSize: 11),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _AiAnswerCard extends StatelessWidget {
  const _AiAnswerCard({required this.result});

  final QuestionAnswerResult result;

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: EdgeInsets.zero,
      color: const Color(0xFFF0F5F0),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.auto_awesome_rounded,
                    color: AppTheme.deepGreen),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text(
                    'AI tutor · grounded in your question bank',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: AppTheme.deepGreen,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            MarkdownBody(
              data: result.answer,
              selectable: true,
              styleSheet:
                  MarkdownStyleSheet.fromTheme(Theme.of(context)).copyWith(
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
            if (result.citations.isNotEmpty) ...[
              const SizedBox(height: 10),
              const Text(
                'Sources',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
              for (final citation in result.citations)
                Padding(
                  padding: const EdgeInsets.only(top: 5),
                  child: Text(
                    '[${citation.sourceId}] ${citation.subject} ${citation.year}'
                    '${citation.questionNumber == null ? '' : ' · Q${citation.questionNumber}'}'
                    '${citation.page == null ? '' : ' · p. ${citation.page}'}: '
                    '${citation.questionText}',
                    style: const TextStyle(
                      color: AppTheme.muted,
                      fontSize: 12,
                      height: 1.4,
                    ),
                  ),
                ),
            ],
            const SizedBox(height: 8),
            const Text(
              'AI-generated study help; verify against the cited source.',
              style: TextStyle(
                color: AppTheme.muted,
                fontSize: 11,
                fontStyle: FontStyle.italic,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ReviewNotice extends StatelessWidget {
  const _ReviewNotice({
    required this.status,
    required this.isSyncing,
    required this.isGuest,
    required this.onSync,
    required this.onCreateAccount,
  });

  final String status;
  final bool isSyncing;
  final bool isGuest;
  final VoidCallback onSync;
  final VoidCallback? onCreateAccount;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFFFFF5DF),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              '$status Answer questions offline; scores are saved only on this phone.',
              style: const TextStyle(
                color: AppTheme.ink,
                fontSize: 12,
                height: 1.4,
              ),
            ),
          ),
          if (isGuest)
            TextButton(
              onPressed: onCreateAccount,
              child: const Text('Sign up / Log in'),
            )
          else
            IconButton(
              tooltip: 'Sync offline question bank',
              onPressed: isSyncing ? null : onSync,
              icon: isSyncing
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.sync_rounded),
            ),
        ],
      ),
    );
  }
}

class _QuestionCard extends StatelessWidget {
  const _QuestionCard({
    required this.question,
    required this.onAskAiTutor,
    required this.isAsking,
  });

  final ExamQuestion question;
  final VoidCallback onAskAiTutor;
  final bool isAsking;

  @override
  Widget build(BuildContext context) {
    final source = [
      question.subject,
      question.sourceYear.toString(),
      if (question.questionNumber != null) 'Q${question.questionNumber}',
      if (question.page != null) 'p. ${question.page}',
    ].join(' · ');
    final options = question.options.entries
        .where((entry) => entry.value != null && entry.value!.trim().isNotEmpty)
        .toList()
      ..sort((a, b) => a.key.compareTo(b.key));
    final questionImages = question.displayImages;

    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  source,
                  style: const TextStyle(
                    color: AppTheme.deepGreen,
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const _ReviewBadge(),
              ],
            ),
            if (question.instructions != null &&
                question.instructions!.isNotEmpty) ...[
              const SizedBox(height: 10),
              Text(
                question.instructions!,
                style: const TextStyle(
                  color: AppTheme.muted,
                  fontSize: 12,
                  height: 1.4,
                  fontStyle: FontStyle.italic,
                ),
              ),
            ],
            if (question.passage != null && question.passage!.isNotEmpty) ...[
              const SizedBox(height: 10),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: const Color(0xFFF4F6F1),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: SelectableText(
                  question.passage!,
                  style: const TextStyle(
                    color: AppTheme.ink,
                    fontSize: 13,
                    height: 1.5,
                  ),
                ),
              ),
            ],
            const SizedBox(height: 12),
            SelectableText(
              question.questionText,
              style: const TextStyle(
                color: AppTheme.ink,
                fontSize: 15,
                height: 1.5,
                fontWeight: FontWeight.w600,
              ),
            ),
            for (final image in questionImages)
              _QuestionImageView(image: image),
            if (options.isNotEmpty) ...[
              const SizedBox(height: 10),
              for (final option in options) ...[
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Text(
                    '${option.key}. ${option.value}',
                    style: const TextStyle(
                      color: AppTheme.ink,
                      fontSize: 13,
                      height: 1.4,
                    ),
                  ),
                ),
              ],
            ],
            if (question.hasVisuals && question.images.isEmpty) ...[
              const SizedBox(height: 8),
              const Text(
                'This source question includes a visual that is not shown in search results.',
                style: TextStyle(
                  color: AppTheme.muted,
                  fontSize: 12,
                  fontStyle: FontStyle.italic,
                ),
              ),
            ],
            const SizedBox(height: 12),
            Align(
              alignment: Alignment.centerLeft,
              child: FilledButton.tonalIcon(
                onPressed: isAsking ? null : onAskAiTutor,
                icon: isAsking
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.auto_awesome_outlined),
                label: const Text('Ask AI tutor about this question'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _QuestionImageView extends StatelessWidget {
  const _QuestionImageView({required this.image});

  final ExamQuestionImage image;

  @override
  Widget build(BuildContext context) {
    final isCompleteQuestion = image.label == 'complete-question';
    return Padding(
      key: ValueKey('question-image-${image.url}'),
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: image.localPath != null
            ? Image.file(
                File(image.localPath!),
                height: isCompleteQuestion ? null : 240,
                width: double.infinity,
                fit: BoxFit.contain,
                errorBuilder: (_, __, ___) => _imageError(),
              )
            : Image.network(
                image.url,
                height: isCompleteQuestion ? null : 240,
                width: double.infinity,
                fit: BoxFit.contain,
                loadingBuilder: (context, child, progress) {
                  if (progress == null) return child;
                  return const SizedBox(
                    height: 120,
                    child: Center(child: CircularProgressIndicator()),
                  );
                },
                errorBuilder: (context, error, stackTrace) => _imageError(),
              ),
      ),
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

class _ReviewBadge extends StatelessWidget {
  const _ReviewBadge();

  @override
  Widget build(BuildContext context) {
    return const DecoratedBox(
      decoration: BoxDecoration(
        color: Color(0xFFE2F1E3),
        borderRadius: BorderRadius.all(Radius.circular(20)),
      ),
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        child: Text(
          'Reviewed',
          style: TextStyle(
            color: AppTheme.deepGreen,
            fontSize: 10,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    );
  }
}

class _PracticeEmptyState extends StatelessWidget {
  const _PracticeEmptyState();

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 280),
      child: LayoutBuilder(
        builder: (context, constraints) {
          if (constraints.maxHeight < 220) {
            return const Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'Ready when you are',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: AppTheme.ink,
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                SizedBox(height: 5),
                Text(
                  'Search your question collection above.',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: AppTheme.muted,
                    fontSize: 12,
                    height: 1.3,
                  ),
                ),
              ],
            );
          }
          return Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                height: 76,
                width: 76,
                decoration: const BoxDecoration(
                  color: Color(0xFFFFF5DF),
                  shape: BoxShape.circle,
                ),
                child: const Icon(
                  Icons.fact_check_outlined,
                  size: 34,
                  color: AppTheme.deepGreen,
                ),
              ),
              const SizedBox(height: 18),
              const Text(
                'Ready when you are',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: AppTheme.ink,
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 8),
              const Text(
                'Search your entrance-exam question collection above.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: AppTheme.muted,
                  fontSize: 13,
                  height: 1.5,
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}
