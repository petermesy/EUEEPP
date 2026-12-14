const test = require('node:test');
const assert = require('node:assert/strict');
const { createOpenAiCompatibleLlmService } = require('../src/services/openai-compatible-llm.service');

test('uses the configured compatible chat endpoint and returns its answer', async () => {
  let requestUrl;
  let requestOptions;
  const service = createOpenAiCompatibleLlmService({
    apiKey: 'test-secret',
    baseUrl: 'https://api.groq.com/openai/v1/',
    model: 'openai/gpt-oss-120b',
    fetchImpl: async (url, options) => {
      requestUrl = url;
      requestOptions = options;
      return {
        ok: true,
        async json() {
          return {
            choices: [{ message: { content: 'A grounded answer. [S1]' } }],
          };
        },
      };
    },
  });

  const answer = await service.generateAnswer({
    question: 'Explain vectors',
    context: '[S1] Physics, 2018\nQuestion: What is a vector?',
    history: [
      { role: 'user', content: 'What is a vector?' },
      { role: 'assistant', content: 'It has magnitude and direction. [S1]' },
    ],
  });

  assert.equal(requestUrl, 'https://api.groq.com/openai/v1/chat/completions');
  assert.equal(requestOptions.headers.Authorization, 'Bearer test-secret');
  assert.equal(JSON.parse(requestOptions.body).model, 'openai/gpt-oss-120b');
  assert.match(
    JSON.parse(requestOptions.body).messages[1].content,
    /Student: What is a vector\?\nTutor: It has magnitude and direction/,
  );
  assert.match(
    JSON.parse(requestOptions.body).messages[0].content,
    /Do not refuse solely because the official key is missing/,
  );
  assert.equal(answer, 'A grounded answer. [S1]');
});

test('surfaces provider rate limits as a retryable service error', async () => {
  const service = createOpenAiCompatibleLlmService({
    apiKey: 'test-secret',
    baseUrl: 'https://api.groq.com/openai/v1',
    model: 'openai/gpt-oss-120b',
    fetchImpl: async () => ({ ok: false, status: 429 }),
  });

  test('uses general subject knowledge without requiring question-bank sources', async () => {
    let requestBody;
    const service = createOpenAiCompatibleLlmService({
      apiKey: 'test-secret',
      baseUrl: 'https://api.groq.com/openai/v1',
      model: 'openai/gpt-oss-120b',
      fetchImpl: async (_url, options) => {
        requestBody = JSON.parse(options.body);
        return {
          ok: true,
          async json() {
            return {
              choices: [{ message: { content: 'Plants use light to make food.' } }],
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
    const instructions = requestBody.messages[0].content;

    assert.match(instructions, /reliable general subject knowledge/);
    assert.doesNotMatch(instructions, /output exactly NO_RELEVANT_SOURCES/);
    assert.equal(answer, 'Plants use light to make food.');
  });

  await assert.rejects(
    service.generateAnswer({ question: 'Explain vectors', context: '[S1] source' }),
    { status: 503 },
  );
});
