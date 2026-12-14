import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:pdfrx/pdfrx.dart';

import '../../config/app_theme.dart';
import '../../models/study_material.dart';
import '../../services/study_material_repository.dart';

const _maxSelectedTextLength = 3500;

bool isUsableTextbookSelection(String text) {
  final selection = text.trim();
  if (selection.length < 3) return false;
  return !selection.runes.any((rune) =>
      rune == 0xFFFD ||
      rune == 0x0000 ||
      (rune < 0x20 && rune != 0x09 && rune != 0x0A && rune != 0x0D) ||
      (rune >= 0xE000 && rune <= 0xF8FF) ||
      (rune >= 0xF0000 && rune <= 0xFFFFD) ||
      (rune >= 0x100000 && rune <= 0x10FFFD));
}

String buildTextbookExplanationPrompt({
  required String grade,
  required String selectedText,
}) {
  return 'Explain this passage in simple language for a Grade $grade student, '
      'with a short example if useful:\n\n${selectedText.trim()}';
}

class TextbookReaderScreen extends StatefulWidget {
  const TextbookReaderScreen({
    super.key,
    required this.textbook,
    this.repository,
    this.onAskAiTutor,
    this.isPreview = false,
    this.previewPageLimit,
  });

  final StudyMaterial textbook;
  final StudyMaterialRepository? repository;
  final ValueChanged<String>? onAskAiTutor;
  final bool isPreview;
  final int? previewPageLimit;

  @override
  State<TextbookReaderScreen> createState() => _TextbookReaderScreenState();
}

class _TextbookReaderScreenState extends State<TextbookReaderScreen> {
  late Future<Uint8List> _pdfBytes;
  late Future<bool>? _savedStatus;
  String _selectedText = '';
  String? _selectionIssue;
  bool _downloading = false;
  int _selectionReadId = 0;
  final PdfViewerController _pdfController = PdfViewerController();
  bool _previewLimitShown = false;

  @override
  void initState() {
    super.initState();
    _pdfBytes = _loadPdf();
    _savedStatus = widget.repository?.isTextbookDownloaded(widget.textbook.id);
  }

  Future<Uint8List> _loadPdf() async {
    final savedBytes =
        await widget.repository?.getDownloadedTextbook(widget.textbook.id);
    if (savedBytes != null) {
      _validatePdf(savedBytes);
      return savedBytes;
    }

    final response = await Dio(
      BaseOptions(
        connectTimeout: const Duration(seconds: 20),
        receiveTimeout: const Duration(seconds: 90),
      ),
    ).get<List<int>>(
      widget.textbook.fileUrl,
      options: Options(responseType: ResponseType.bytes),
    );
    final bytes = response.data;
    if (bytes == null) {
      throw const FormatException('The textbook download was empty.');
    }
    final data = Uint8List.fromList(bytes);
    _validatePdf(data);
    return data;
  }

  void _validatePdf(Uint8List bytes) {
    if (bytes.length < 5 ||
        bytes[0] != 0x25 ||
        bytes[1] != 0x50 ||
        bytes[2] != 0x44 ||
        bytes[3] != 0x46 ||
        bytes[4] != 0x2D) {
      throw const FormatException('The downloaded file is not a valid PDF.');
    }
  }

  Future<void> _downloadForOffline() async {
    final repository = widget.repository;
    if (repository == null || _downloading) return;
    setState(() => _downloading = true);
    try {
      await repository.downloadTextbook(widget.textbook);
      if (!mounted) return;
      setState(() => _savedStatus = Future.value(true));
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Textbook saved for offline reading.')),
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

  Future<void> _removeOfflineCopy() async {
    final repository = widget.repository;
    if (repository == null || _downloading) return;
    setState(() => _downloading = true);
    try {
      await repository.removeDownloadedTextbook(widget.textbook.id);
      if (!mounted) return;
      setState(() => _savedStatus = Future.value(false));
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Offline copy removed.')),
      );
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not remove the offline copy.')),
      );
    } finally {
      if (mounted) setState(() => _downloading = false);
    }
  }

  void _onTextSelectionChanged(PdfTextSelection selection) {
    final requestId = ++_selectionReadId;
    if (!selection.hasSelectedText) {
      if (_selectedText.isNotEmpty || _selectionIssue != null) {
        setState(() {
          _selectedText = '';
          _selectionIssue = null;
        });
      }
      return;
    }
    if (_selectedText.isNotEmpty || _selectionIssue != null) {
      setState(() {
        _selectedText = '';
        _selectionIssue = null;
      });
    }
    unawaited(_readSelectedText(selection, requestId));
  }

  Future<void> _readSelectedText(
    PdfTextSelection selection,
    int requestId,
  ) async {
    try {
      final text = await selection.getSelectedText();
      if (mounted && requestId == _selectionReadId) {
        final selectedText = text.trim();
        if (!isUsableTextbookSelection(selectedText)) {
          setState(() {
            _selectedText = '';
            _selectionIssue =
                'This PDF selection contains unreadable characters. Try another passage; this file may need OCR.';
          });
          return;
        }
        setState(() {
          _selectedText = selectedText;
          _selectionIssue = null;
        });
      }
    } catch (_) {
      if (mounted && requestId == _selectionReadId) {
        setState(() {
          _selectedText = '';
          _selectionIssue =
              'Could not extract text from this PDF selection. Try another passage; this file may need OCR.';
        });
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not read that text selection.')),
        );
      }
    }
  }

  void _askAiAboutSelection() {
    final selectedText = _selectedText.trim();
    if (selectedText.isEmpty) return;
    final prompt = buildTextbookExplanationPrompt(
      grade: widget.textbook.grade,
      selectedText: selectedText,
    );
    if (selectedText.length > _maxSelectedTextLength || prompt.length > 4000) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Select a shorter passage to fit the AI request.'),
        ),
      );
      return;
    }
    final onAskAiTutor = widget.onAskAiTutor;
    if (onAskAiTutor == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('The AI Tutor is unavailable right now.')),
      );
      return;
    }
    onAskAiTutor(prompt);
    Navigator.of(context).pop();
  }

  Future<void> _copySelection() async {
    if (_selectedText.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: _selectedText));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Selected textbook text copied.')),
    );
  }

  Widget? _offlineAction() {
    if (widget.repository == null || widget.isPreview) return null;
    return FutureBuilder<bool>(
      future: _savedStatus,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return IconButton(
            tooltip: 'Retry offline status',
            onPressed: () => setState(
              () => _savedStatus =
                  widget.repository!.isTextbookDownloaded(widget.textbook.id),
            ),
            icon: const Icon(Icons.error_outline_rounded),
          );
        }
        if (_downloading || !snapshot.hasData) {
          return const Padding(
            padding: EdgeInsets.all(12),
            child: SizedBox.square(
              dimension: 20,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
          );
        }
        return IconButton(
          tooltip:
              snapshot.data! ? 'Remove offline copy' : 'Download for offline',
          onPressed: snapshot.data! ? _removeOfflineCopy : _downloadForOffline,
          icon: Icon(
            snapshot.data!
                ? Icons.download_done_rounded
                : Icons.download_for_offline_outlined,
            color: snapshot.data! ? AppTheme.green : null,
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final offlineAction = _offlineAction();
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.textbook.title),
        actions: [if (offlineAction != null) offlineAction],
      ),
      body: FutureBuilder<Uint8List>(
        future: _pdfBytes,
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return _ReaderError(
              message: _readerErrorMessage(snapshot.error!),
              onRetry: () => setState(() => _pdfBytes = _loadPdf()),
            );
          }
          if (!snapshot.hasData) {
            return const Center(child: CircularProgressIndicator());
          }
          return Column(
            children: [
              if (widget.isPreview && widget.previewPageLimit != null)
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 8,
                  ),
                  color: const Color(0xFFEAF4EF),
                  child: Text(
                    'Preview: first ${widget.previewPageLimit} pages. Unlock full access to read the complete textbook.',
                    style: const TextStyle(fontSize: 12),
                  ),
                ),
              Expanded(
                child: PdfViewer.data(
                  snapshot.data!,
                  sourceName: widget.textbook.title,
                  controller: _pdfController,
                  params: PdfViewerParams(
                    onPageChanged: (pageNumber) {
                      final pageLimit = widget.previewPageLimit;
                      if (!widget.isPreview ||
                          pageLimit == null ||
                          pageNumber == null ||
                          pageNumber <= pageLimit) {
                        return;
                      }
                      unawaited(_pdfController.goToPage(pageNumber: pageLimit));
                      if (!_previewLimitShown && mounted) {
                        _previewLimitShown = true;
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text(
                              'That is the end of the guest preview. Create an account for full access.',
                            ),
                          ),
                        );
                      }
                    },
                    textSelectionParams: PdfTextSelectionParams(
                      onTextSelectionChange: _onTextSelectionChanged,
                    ),
                  ),
                ),
              ),
              _TextSelectionActions(
                selectedText: _selectedText,
                selectionIssue: _selectionIssue,
                onCopy: _copySelection,
                onAskAi: _askAiAboutSelection,
              ),
            ],
          );
        },
      ),
    );
  }
}

class _TextSelectionActions extends StatelessWidget {
  const _TextSelectionActions({
    required this.selectedText,
    required this.selectionIssue,
    required this.onCopy,
    required this.onAskAi,
  });

  final String selectedText;
  final String? selectionIssue;
  final VoidCallback onCopy;
  final VoidCallback onAskAi;

  @override
  Widget build(BuildContext context) {
    final hasSelection = selectedText.isNotEmpty;
    return SafeArea(
      top: false,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
        decoration: const BoxDecoration(
          color: Colors.white,
          border: Border(top: BorderSide(color: Color(0xFFE9EDE9))),
        ),
        child: hasSelection
            ? Row(
                children: [
                  Expanded(
                    child: Text(
                      selectedText,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: AppTheme.muted,
                        fontSize: 12,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Copy selected text',
                    onPressed: onCopy,
                    icon: const Icon(Icons.copy_rounded),
                  ),
                  const SizedBox(width: 8),
                  FilledButton.icon(
                    onPressed: onAskAi,
                    icon: const Icon(Icons.auto_awesome_rounded, size: 18),
                    label: const Text('Explain'),
                  ),
                ],
              )
            : Text(
                selectionIssue ??
                    'Long-press text to select it, then ask the AI Tutor to explain. AI needs internet.',
                textAlign: TextAlign.center,
                style: const TextStyle(color: AppTheme.muted, fontSize: 12),
              ),
      ),
    );
  }
}

class _ReaderError extends StatelessWidget {
  const _ReaderError({
    required this.message,
    required this.onRetry,
  });

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.picture_as_pdf_outlined, size: 42),
            const SizedBox(height: 12),
            Text(message, textAlign: TextAlign.center),
            const SizedBox(height: 12),
            FilledButton(onPressed: onRetry, child: const Text('Retry')),
          ],
        ),
      ),
    );
  }
}

String _readerErrorMessage(Object error) {
  if (error is DioException) {
    final statusCode = error.response?.statusCode;
    if (statusCode != null) {
      return 'The textbook file host returned HTTP $statusCode.';
    }
    if (error.type == DioExceptionType.connectionTimeout ||
        error.type == DioExceptionType.receiveTimeout ||
        error.type == DioExceptionType.connectionError) {
      return 'This book is not saved offline and the file host is unreachable. Connect to the internet or download the book first.';
    }
  }
  if (error is FormatException) {
    return 'The uploaded file does not appear to be a valid PDF.';
  }
  return 'The PDF viewer could not open this textbook. Try again or contact the administrator.';
}
