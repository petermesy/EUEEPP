import 'package:campus_eats/screens/library/textbook_reader_screen.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('builds a concise AI explanation prompt from the selected passage', () {
    final prompt = buildTextbookExplanationPrompt(
      grade: '10',
      selectedText:
          'Photosynthesis converts light energy into chemical energy.',
    );

    expect(prompt, contains('Grade 10 student'));
    expect(
      prompt,
      contains('Photosynthesis converts light energy into chemical energy.'),
    );
    expect(prompt.length, lessThanOrEqualTo(1000));
  });

  test('supports longer selected passages within the API request limit', () {
    final prompt = buildTextbookExplanationPrompt(
      grade: '10',
      selectedText: List.filled(3000, 'x').join(),
    );

    expect(prompt.length, greaterThan(1000));
    expect(prompt.length, lessThanOrEqualTo(4000));
  });

  test('accepts readable extracted text including Ethiopic characters', () {
    expect(
      isUsableTextbookSelection('Photosynthesis converts light into energy.'),
      isTrue,
    );
    expect(isUsableTextbookSelection('ሕዋስ ሕይወት አለው'), isTrue);
  });

  test('rejects empty or corrupted PDF extraction text', () {
    expect(isUsableTextbookSelection('  '), isFalse);
    expect(isUsableTextbookSelection('� broken text'), isFalse);
    expect(isUsableTextbookSelection('broken \uE001 text'), isFalse);
  });
}
