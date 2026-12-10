import 'package:flutter_test/flutter_test.dart';

import 'package:campus_eats/models/exam_question.dart';

void main() {
  const legacyImage = ExamQuestionImage(
    url: 'https://example.com/crop.png',
    mimeType: 'image/png',
    label: 'question-stem',
  );
  const completeImage = ExamQuestionImage(
    url: 'https://example.com/complete.png',
    mimeType: 'image/png',
    label: 'complete-question',
  );

  ExamQuestion questionWithImages(List<ExamQuestionImage> images) {
    return ExamQuestion(
      id: 'question-1',
      questionText: 'Question text',
      options: const {},
      reviewStatus: 'PUBLISHED',
      sourceYear: 2017,
      subject: 'Mathematics',
      sourceFile: '2017_mathematics_questions.jsonl',
      images: images,
    );
  }

  test('displays one complete-question image instead of legacy crops', () {
    final question = questionWithImages([
      legacyImage,
      completeImage,
      const ExamQuestionImage(
        url: 'https://example.com/choice.png',
        mimeType: 'image/png',
        label: 'choice',
      ),
    ]);

    expect(question.displayImages, [completeImage]);
  });

  test('keeps all images for legacy questions without a complete image', () {
    final question = questionWithImages([legacyImage]);

    expect(question.displayImages, [legacyImage]);
  });
}
