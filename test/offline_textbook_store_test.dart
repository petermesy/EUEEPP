import 'dart:io';
import 'dart:typed_data';

import 'package:campus_eats/models/study_material.dart';
import 'package:campus_eats/services/offline_textbook_store.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory directory;
  late OfflineTextbookStore store;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('offline-textbooks-');
    store = OfflineTextbookStore(directory: directory);
  });

  tearDown(() async {
    if (await directory.exists()) await directory.delete(recursive: true);
  });

  test('saved books and PDF bytes remain available from a new store instance',
      () async {
    final textbook = _textbook();
    final pdf = Uint8List.fromList('%PDF-1.7\nbook'.codeUnits);
    await store.save(textbook, pdf);

    final reopenedStore = OfflineTextbookStore(directory: directory);
    final downloaded = await reopenedStore.getDownloadedTextbooks();
    expect(downloaded, hasLength(1));
    expect(downloaded.single.toJson(), textbook.toJson());
    expect(await reopenedStore.contains(textbook.id), isTrue);
    expect(await reopenedStore.read(textbook.id), pdf);
  });

  test('rejects invalid PDFs and removes saved files', () async {
    final textbook = _textbook();
    await expectLater(
      store.save(textbook, Uint8List.fromList('not a PDF'.codeUnits)),
      throwsFormatException,
    );
    expect(await store.contains(textbook.id), isFalse);

    await store.save(
      textbook,
      Uint8List.fromList('%PDF-1.7\nbook'.codeUnits),
    );
    await store.remove(textbook.id);
    expect(await store.contains(textbook.id), isFalse);
    expect(await store.getDownloadedTextbooks(), isEmpty);
  });
}

StudyMaterial _textbook() => const StudyMaterial(
      id: 'physics-9',
      title: 'Physics for Grade 9',
      subject: 'Physics',
      grade: '9',
      fileUrl: 'https://example.test/physics.pdf',
    );
