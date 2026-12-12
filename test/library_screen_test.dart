import 'package:campus_eats/models/study_material.dart';
import 'package:campus_eats/screens/library/library_screen.dart';
import 'package:campus_eats/services/study_material_repository.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'dart:typed_data';

void main() {
  testWidgets('filters textbooks by grade and subject', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LibraryScreen(repository: _FakeStudyMaterialRepository()),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Grade 9 · Physics'), findsOneWidget);
    expect(find.text('Grade 10 · Mathematics'), findsOneWidget);

    await tester.tap(find.text('Grade 10'));
    await tester.pumpAndSettle();
    expect(find.text('Grade 9 · Physics'), findsNothing);
    expect(find.text('Grade 10 · Mathematics'), findsOneWidget);

    await tester.tap(find.text('Biology'));
    await tester.pumpAndSettle();
    expect(find.text('No matching textbooks'), findsOneWidget);
  });

  testWidgets('refreshes the catalog when the library tab is opened',
      (tester) async {
    final repository = _FakeStudyMaterialRepository();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LibraryScreen(repository: repository, isActive: false),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(repository.callCount, 1);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LibraryScreen(repository: repository, isActive: true),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(repository.callCount, 2);

    await tester.tap(find.byTooltip('Refresh textbooks'));
    await tester.pumpAndSettle();
    expect(repository.callCount, 3);
  });

  testWidgets('downloads a textbook and marks it as available offline',
      (tester) async {
    final repository = _FakeStudyMaterialRepository();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LibraryScreen(repository: repository),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Download for offline reading').first);
    await tester.pumpAndSettle();

    expect(repository.downloadedIds, contains('physics-9'));
    expect(find.text('PDF textbook · Available offline'), findsOneWidget);
  });
}

class _FakeStudyMaterialRepository implements StudyMaterialRepository {
  int callCount = 0;
  final downloadedIds = <String>{};

  @override
  Future<List<StudyMaterial>> getTextbooks() async {
    callCount++;
    return const [
      StudyMaterial(
        id: 'physics-9',
        title: 'Physics for Grade 9',
        subject: 'Physics',
        grade: '9',
        fileUrl: 'https://example.test/physics.pdf',
      ),
      StudyMaterial(
        id: 'math-10',
        title: 'Mathematics for Grade 10',
        subject: 'Mathematics',
        grade: '10',
        fileUrl: 'https://example.test/mathematics.pdf',
      ),
    ];
  }

  @override
  Future<bool> isTextbookDownloaded(String textbookId) async =>
      downloadedIds.contains(textbookId);

  @override
  Future<void> downloadTextbook(
    StudyMaterial textbook, {
    void Function(int received, int? total)? onProgress,
  }) async {
    downloadedIds.add(textbook.id);
  }

  @override
  Future<Uint8List?> getDownloadedTextbook(String textbookId) async => null;

  @override
  Future<void> removeDownloadedTextbook(String textbookId) async {
    downloadedIds.remove(textbookId);
  }
}
