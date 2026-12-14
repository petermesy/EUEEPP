import 'package:flutter/material.dart';

import '../../config/app_theme.dart';
import '../../models/study_material.dart';
import '../../services/study_material_repository.dart';
import 'textbook_reader_screen.dart';

class LibraryScreen extends StatefulWidget {
  const LibraryScreen({
    super.key,
    this.repository,
    this.onAskAiTutor,
    this.isActive = true,
    this.isGuest = false,
    this.isLimitedAccess = false,
    this.previewPages = 5,
    this.onCreateAccount,
    this.onUnlockAccess,
  });

  final StudyMaterialRepository? repository;
  final ValueChanged<String>? onAskAiTutor;
  final bool isActive;
  final bool isGuest;
  final bool isLimitedAccess;
  final int previewPages;
  final VoidCallback? onCreateAccount;
  final VoidCallback? onUnlockAccess;

  @override
  State<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends State<LibraryScreen> {
  static const _grades = ['All grades', '9', '10', '11', '12'];
  static const _subjects = [
    'All subjects',
    'Biology',
    'Chemistry',
    'English',
    'Mathematics',
    'Physics',
  ];

  late Future<List<StudyMaterial>>? _catalogFuture;
  String _selectedGrade = _grades.first;
  String _selectedSubject = _subjects.first;
  String _searchQuery = '';

  @override
  void initState() {
    super.initState();
    _catalogFuture = widget.repository?.getTextbooks();
  }

  @override
  void didUpdateWidget(covariant LibraryScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!oldWidget.isActive && widget.isActive) {
      _reload();
    }
  }

  void _reload() {
    setState(() {
      _catalogFuture = widget.repository?.getTextbooks();
    });
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 24, 20, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Expanded(
                child: Text(
                  'Learning library',
                  style: TextStyle(
                    color: AppTheme.ink,
                    fontSize: 27,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              IconButton(
                tooltip: 'Refresh textbooks',
                onPressed: _reload,
                icon: const Icon(Icons.refresh_rounded),
                color: AppTheme.green,
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            widget.isGuest
                ? 'Guest preview · the first ${widget.previewPages} pages of selected textbooks.'
                : widget.isLimitedAccess
                    ? 'Free preview · selected textbooks are available for the first ${widget.previewPages} pages.'
                    : 'Browse Grade 9–12 textbooks by grade and subject.',
            style: TextStyle(color: AppTheme.muted, fontSize: 14, height: 1.5),
          ),
          if (widget.isGuest || widget.isLimitedAccess) ...[
            const SizedBox(height: 6),
            TextButton(
              onPressed: widget.isGuest
                  ? widget.onCreateAccount
                  : widget.onUnlockAccess,
              child: Text(
                widget.isGuest
                    ? 'Create an account for the full library'
                    : 'Unlock the full library',
              ),
            ),
          ],
          const SizedBox(height: 18),
          TextField(
            onChanged: (value) => setState(() => _searchQuery = value.trim()),
            decoration: InputDecoration(
              hintText: 'Search books or subjects',
              prefixIcon: const Icon(Icons.search_rounded),
              filled: true,
              fillColor: Colors.white,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(16),
                borderSide: const BorderSide(color: Color(0xFFE9EDE9)),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(16),
                borderSide: const BorderSide(color: Color(0xFFE9EDE9)),
              ),
            ),
          ),
          const SizedBox(height: 14),
          _FilterRow<String>(
            label: 'Grade',
            values: _grades,
            selectedValue: _selectedGrade,
            displayValue: (value) =>
                value == 'All grades' ? value : 'Grade $value',
            onSelected: (value) => setState(() => _selectedGrade = value),
          ),
          const SizedBox(height: 6),
          _FilterRow<String>(
            label: 'Subject',
            values: _subjects,
            selectedValue: _selectedSubject,
            displayValue: (value) => value,
            onSelected: (value) => setState(() => _selectedSubject = value),
          ),
          const SizedBox(height: 8),
          Expanded(
            child: _catalogFuture == null
                ? const _CatalogMessage(
                    icon: Icons.cloud_off_outlined,
                    title: 'Textbooks unavailable',
                    message: 'Sign in again or check the app connection.',
                  )
                : FutureBuilder<List<StudyMaterial>>(
                    future: _catalogFuture,
                    builder: (context, snapshot) {
                      if (snapshot.connectionState != ConnectionState.done) {
                        return const Center(
                          child: CircularProgressIndicator(),
                        );
                      }
                      if (snapshot.hasError) {
                        return _CatalogMessage(
                          icon: Icons.cloud_off_outlined,
                          title: 'Could not load textbooks',
                          message: 'Check your connection and try again.',
                          action: FilledButton(
                            onPressed: _reload,
                            child: const Text('Retry'),
                          ),
                        );
                      }
                      final books = _filteredBooks(snapshot.data ?? const []);
                      if (books.isEmpty) {
                        return _CatalogMessage(
                          icon: Icons.menu_book_rounded,
                          title: snapshot.data?.isEmpty ?? true
                              ? 'No textbooks yet'
                              : 'No matching textbooks',
                          message: snapshot.data?.isEmpty ?? true
                              ? 'Admin-uploaded textbooks will appear here.'
                              : 'Try changing your search or filters.',
                        );
                      }
                      return _TextbookList(
                        books: books,
                        repository: widget.repository,
                        onAskAiTutor: widget.onAskAiTutor,
                        isGuest: widget.isGuest,
                        isLimitedAccess: widget.isLimitedAccess,
                        previewPages: widget.previewPages,
                        onUnlockAccess: widget.onUnlockAccess,
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }

  List<StudyMaterial> _filteredBooks(List<StudyMaterial> books) {
    final query = _searchQuery.toLowerCase();
    final filtered = books.where((book) {
      final matchesGrade = _selectedGrade == 'All grades' ||
          _gradeNumber(book.grade) == _selectedGrade;
      final matchesSubject = _selectedSubject == 'All subjects' ||
          book.subject.toLowerCase() == _selectedSubject.toLowerCase();
      final matchesQuery = query.isEmpty ||
          book.title.toLowerCase().contains(query) ||
          book.subject.toLowerCase().contains(query) ||
          'grade ${_gradeNumber(book.grade)}'.toLowerCase().contains(query);
      return matchesGrade && matchesSubject && matchesQuery;
    }).toList()
      ..sort((a, b) {
        final gradeComparison = (int.tryParse(_gradeNumber(a.grade)) ?? 0)
            .compareTo(int.tryParse(_gradeNumber(b.grade)) ?? 0);
        if (gradeComparison != 0) return gradeComparison;
        final subjectComparison = a.subject.compareTo(b.subject);
        return subjectComparison != 0
            ? subjectComparison
            : a.title.compareTo(b.title);
      });
    return filtered;
  }
}

class _FilterRow<T> extends StatelessWidget {
  const _FilterRow({
    required this.label,
    required this.values,
    required this.selectedValue,
    required this.displayValue,
    required this.onSelected,
  });

  final String label;
  final List<T> values;
  final T selectedValue;
  final String Function(T) displayValue;
  final ValueChanged<T> onSelected;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 40,
      child: Row(
        children: [
          SizedBox(
            width: 58,
            child: Text(
              label,
              style: const TextStyle(
                color: AppTheme.muted,
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          Expanded(
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: values.length,
              separatorBuilder: (_, __) => const SizedBox(width: 6),
              itemBuilder: (context, index) {
                final value = values[index];
                final selected = value == selectedValue;
                return ChoiceChip(
                  label: Text(displayValue(value)),
                  selected: selected,
                  onSelected: (_) => onSelected(value),
                  labelStyle: TextStyle(
                    color: selected ? Colors.white : AppTheme.ink,
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                  ),
                  selectedColor: AppTheme.green,
                  backgroundColor: Colors.white,
                  side: BorderSide(
                    color: selected ? AppTheme.green : const Color(0xFFE9EDE9),
                  ),
                  showCheckmark: false,
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _TextbookList extends StatelessWidget {
  const _TextbookList({
    required this.books,
    required this.repository,
    required this.onAskAiTutor,
    required this.isGuest,
    required this.isLimitedAccess,
    required this.previewPages,
    required this.onUnlockAccess,
  });

  final List<StudyMaterial> books;
  final StudyMaterialRepository? repository;
  final ValueChanged<String>? onAskAiTutor;
  final bool isGuest;
  final bool isLimitedAccess;
  final int previewPages;
  final VoidCallback? onUnlockAccess;

  @override
  Widget build(BuildContext context) {
    final groups = <String, List<StudyMaterial>>{};
    for (final book in books) {
      final groupName = 'Grade ${_gradeNumber(book.grade)} · ${book.subject}';
      groups.putIfAbsent(groupName, () => []).add(book);
    }

    return ListView(
      padding: const EdgeInsets.only(top: 6, bottom: 12),
      children: [
        for (final entry in groups.entries) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(2, 14, 2, 7),
            child: Text(
              entry.key,
              style: const TextStyle(
                color: AppTheme.ink,
                fontSize: 15,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          for (final book in entry.value)
            _TextbookTile(
              key: ValueKey(book.id),
              textbook: book,
              repository: repository,
              onAskAiTutor: onAskAiTutor,
              isGuest: isGuest,
              isLimitedAccess: isLimitedAccess,
              previewPages: previewPages,
              onUnlockAccess: onUnlockAccess,
            ),
        ],
      ],
    );
  }
}

class _TextbookTile extends StatefulWidget {
  const _TextbookTile({
    super.key,
    required this.textbook,
    required this.repository,
    required this.onAskAiTutor,
    required this.isGuest,
    required this.isLimitedAccess,
    required this.previewPages,
    required this.onUnlockAccess,
  });

  final StudyMaterial textbook;
  final StudyMaterialRepository? repository;
  final ValueChanged<String>? onAskAiTutor;
  final bool isGuest;
  final bool isLimitedAccess;
  final int previewPages;
  final VoidCallback? onUnlockAccess;

  @override
  State<_TextbookTile> createState() => _TextbookTileState();
}

class _TextbookTileState extends State<_TextbookTile> {
  late Future<bool>? _downloadStatus;
  bool _downloading = false;

  @override
  void initState() {
    super.initState();
    _downloadStatus =
        widget.repository?.isTextbookDownloaded(widget.textbook.id);
  }

  Future<void> _download() async {
    final repository = widget.repository;
    if (repository == null || _downloading) return;
    setState(() => _downloading = true);
    try {
      await repository.downloadTextbook(widget.textbook);
      if (!mounted) return;
      setState(() => _downloadStatus = Future.value(true));
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
            content:
                Text('"${widget.textbook.title}" saved for offline reading.')),
      );
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Could not download textbook. Check your connection and try again.',
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _downloading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: ListTile(
        leading: const CircleAvatar(
          backgroundColor: Color(0xFFEAF4EF),
          child: Icon(Icons.menu_book_rounded, color: AppTheme.green),
        ),
        title: Text(
          widget.textbook.title,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontWeight: FontWeight.w600),
        ),
        subtitle: FutureBuilder<bool>(
          future: _downloadStatus,
          builder: (context, snapshot) => Text(
            snapshot.data == true
                ? 'PDF textbook · Available offline'
                : 'PDF textbook',
          ),
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (widget.repository != null &&
                !widget.isGuest &&
                !widget.isLimitedAccess &&
                !widget.textbook.previewOnly)
              FutureBuilder<bool>(
                future: _downloadStatus,
                builder: (context, snapshot) {
                  if (snapshot.hasError) {
                    return IconButton(
                      tooltip: 'Retry offline status',
                      onPressed: () => setState(
                        () => _downloadStatus = widget.repository!
                            .isTextbookDownloaded(widget.textbook.id),
                      ),
                      icon: const Icon(Icons.error_outline_rounded),
                    );
                  }
                  if (_downloading) {
                    return const Padding(
                      padding: EdgeInsets.all(12),
                      child: SizedBox.square(
                        dimension: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    );
                  }
                  if (snapshot.data == true) {
                    return const Tooltip(
                      message: 'Available offline',
                      child: Padding(
                        padding: EdgeInsets.all(12),
                        child: Icon(
                          Icons.download_done_rounded,
                          color: AppTheme.green,
                        ),
                      ),
                    );
                  }
                  return IconButton(
                    tooltip: 'Download for offline reading',
                    onPressed: snapshot.hasError ? null : _download,
                    icon: const Icon(Icons.download_for_offline_outlined),
                  );
                },
              ),
            const Icon(Icons.chevron_right_rounded),
          ],
        ),
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => TextbookReaderScreen(
              textbook: widget.textbook,
              repository: widget.repository,
              onAskAiTutor: widget.onAskAiTutor,
              isPreview: widget.isGuest ||
                  widget.isLimitedAccess ||
                  widget.textbook.previewOnly,
              previewPageLimit: widget.textbook.previewPageLimit ??
                  (widget.isGuest || widget.isLimitedAccess
                      ? widget.previewPages
                      : null),
            ),
          ),
        ),
      ),
    );
  }
}

String _gradeNumber(String grade) =>
    RegExp(r'\d+').firstMatch(grade)?.group(0) ?? grade;

class _CatalogMessage extends StatelessWidget {
  const _CatalogMessage({
    required this.icon,
    required this.title,
    required this.message,
    this.action,
  });

  final IconData icon;
  final String title;
  final String message;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 300),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 42, color: AppTheme.green),
            const SizedBox(height: 12),
            Text(
              title,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: AppTheme.ink,
                fontSize: 17,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              message,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: AppTheme.muted,
                fontSize: 12,
                height: 1.4,
              ),
            ),
            if (action != null) ...[
              const SizedBox(height: 12),
              action!,
            ],
          ],
        ),
      ),
    );
  }
}
