import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as path;

import '../models/study_material.dart';

class OfflineTextbookStore {
  OfflineTextbookStore({required Directory directory}) : _directory = directory;

  final Directory _directory;

  Future<List<StudyMaterial>> getDownloadedTextbooks() async {
    if (!await _directory.exists()) return const [];

    final books = <StudyMaterial>[];
    await for (final entity in _directory.list(followLinks: false)) {
      if (entity is! File || path.extension(entity.path) != '.json') continue;
      final decoded = jsonDecode(await entity.readAsString());
      if (decoded is! Map) {
        throw const FormatException('Saved textbook metadata is invalid.');
      }
      final textbook = StudyMaterial.fromJson(
        Map<String, dynamic>.from(decoded),
      );
      final pdf = _pdfFile(textbook.id);
      if (await pdf.exists() && await pdf.length() > 0) {
        books.add(textbook);
      }
    }
    books.sort((a, b) {
      final gradeComparison =
          _gradeNumber(a.grade).compareTo(_gradeNumber(b.grade));
      if (gradeComparison != 0) return gradeComparison;
      final subjectComparison = a.subject.compareTo(b.subject);
      return subjectComparison != 0
          ? subjectComparison
          : a.title.compareTo(b.title);
    });
    return books;
  }

  Future<bool> contains(String textbookId) async {
    final metadata = _metadataFile(textbookId);
    final pdf = _pdfFile(textbookId);
    return await metadata.exists() &&
        await pdf.exists() &&
        await pdf.length() > 0;
  }

  Future<Uint8List?> read(String textbookId) async {
    if (!await contains(textbookId)) return null;
    return _pdfFile(textbookId).readAsBytes();
  }

  Future<void> save(StudyMaterial textbook, Uint8List bytes) async {
    if (!_isPdf(bytes)) {
      throw const FormatException('The downloaded file is not a valid PDF.');
    }

    await _directory.create(recursive: true);
    final pdf = _pdfFile(textbook.id);
    final metadata = _metadataFile(textbook.id);
    final pendingPdf = File('${pdf.path}.partial');
    final pendingMetadata = File('${metadata.path}.partial');
    try {
      await pendingPdf.writeAsBytes(bytes, flush: true);
      await pendingMetadata.writeAsString(
        jsonEncode(textbook.toJson()),
        flush: true,
      );
      if (await pdf.exists()) await pdf.delete();
      await pendingPdf.rename(pdf.path);
      if (await metadata.exists()) await metadata.delete();
      await pendingMetadata.rename(metadata.path);
    } catch (_) {
      if (await pendingPdf.exists()) await pendingPdf.delete();
      if (await pendingMetadata.exists()) await pendingMetadata.delete();
      if (!await metadata.exists() && await pdf.exists()) await pdf.delete();
      rethrow;
    }
  }

  Future<void> remove(String textbookId) async {
    final pdf = _pdfFile(textbookId);
    final metadata = _metadataFile(textbookId);
    if (await pdf.exists()) await pdf.delete();
    if (await metadata.exists()) await metadata.delete();
  }

  File _pdfFile(String id) =>
      File(path.join(_directory.path, '${_safeId(id)}.pdf'));

  File _metadataFile(String id) =>
      File(path.join(_directory.path, '${_safeId(id)}.json'));

  String _safeId(String id) {
    if (!RegExp(r'^[\w-]{1,128}$').hasMatch(id)) {
      throw ArgumentError.value(id, 'textbookId', 'Invalid textbook ID.');
    }
    return id;
  }

  bool _isPdf(Uint8List bytes) =>
      bytes.length >= 5 &&
      bytes[0] == 0x25 &&
      bytes[1] == 0x50 &&
      bytes[2] == 0x44 &&
      bytes[3] == 0x46 &&
      bytes[4] == 0x2D;

  int _gradeNumber(String grade) =>
      int.tryParse(RegExp(r'\d+').firstMatch(grade)?.group(0) ?? '') ?? 0;
}
