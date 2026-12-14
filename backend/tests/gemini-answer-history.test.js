const test = require('node:test');
const assert = require('node:assert/strict');
const { createGeminiService } = require('../src/services/gemini.service');

test('includes recent conversation to resolve Gemini follow-up references', async () => {
  let requestBody;
  const service = createGeminiService({
    apiKey: 'test-secret',
    fetchImpl: async (_url, options) => {
      requestBody = JSON.parse(options.body);
      return {
        ok: true,
        async json() {
          return {
            candidates: [{ content: { parts: [{ text: 'The answer is A. [S1]' }] } }],
          };
        },
      };
    },
  });

  test('uses general subject knowledge without requiring question-bank sources', async () => {
    let requestBody;
    const service = createGeminiService({
      apiKey: 'test-secret',
      fetchImpl: async (_url, options) => {
        requestBody = JSON.parse(options.body);
        return {
          ok: true,
          async json() {
            return {
              candidates: [{ content: { parts: [{ text: 'Plants use light to make food.' }] } }],
            };
          },
        };
      },
    });

    const answer = await service.generateAnswer({
      question: 'Explain photosynthesis from this textbook passage.',
      context: '',
      answerMode: 'general',
    });
    const instructions = requestBody.systemInstruction.parts[0].text;

    assert.match(instructions, /reliable general subject knowledge/);
    assert.doesNotMatch(instructions, /output exactly NO_RELEVANT_SOURCES/);
    assert.equal(answer, 'Plants use light to make food.');
  });

  const answer = await service.generateAnswer({
    question: 'Explain the answer of the above question.',
    context: '[S1] Chemistry, 2018\nVerified answer key: A',
    history: [
      { role: 'user', content: 'Show me 2018 chemistry questions.' },
      { role: 'assistant', content: 'Here is the question. [S1]' },
    ],
  });

  assert.match(
    requestBody.contents[0].parts[0].text,
    /Student: Show me 2018 chemistry questions\.\nTutor: Here is the question/,
  );
  assert.match(
    requestBody.systemInstruction.parts[0].text,
    /Use recent conversation only to resolve references/,
  );
  assert.match(
    requestBody.systemInstruction.parts[0].text,
    /Do not refuse solely because the official key is missing/,
  );
  assert.equal(answer, 'The answer is A. [S1]');
});
