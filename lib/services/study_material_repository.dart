import 'dart:typed_data';

import '../models/study_material.dart';

abstract interface class StudyMaterialRepository {
  Future<List<StudyMaterial>> getTextbooks();

  Future<bool> isTextbookDownloaded(String textbookId);

  Future<void> downloadTextbook(
    StudyMaterial textbook, {
    void Function(int received, int? total)? onProgress,
  });

  Future<Uint8List?> getDownloadedTextbook(String textbookId);

  Future<void> removeDownloadedTextbook(String textbookId);
}
