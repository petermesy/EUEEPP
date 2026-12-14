const { HttpError } = require('../errors/http-error');

const SEMANTIC_CACHE_TTL_MS = 5 * 60 * 1000;
const RETRIEVAL_LIMIT = 6;
const HISTORY_LIMIT = 12;
const HISTORY_MESSAGE_MAX_LENGTH = 4000;
const MAX_QUESTION_LENGTH = 4000;
const MINIMUM_SIMILARITY = 0.25;
const GREETING_PATTERN =
  /^(?:hi|hello|hey|hiya|greetings|good morning|good afternoon|good evening)(?:\s+(?:there|tutor|assistant))?[.!?,\s]*$/i;
const MORE_QUESTIONS_PATTERN =
  /\b(?:more|other|another|additional)\s+questions?\b/i;
const QUESTION_LIST_REQUEST_PATTERN =
  /\b(?:bring|show|find|list|give|get|provide)\b.{0,80}\b(?:questions?|papers?)\b/i;
const CONTINUATION_STOP_WORDS = new Set([
  'about', 'after', 'again', 'among', 'and', 'apply', 'are', 'because', 'before',
  'being', 'between', 'both', 'could', 'does', 'during', 'each', 'from',
  'have', 'having', 'into', 'most', 'other', 'over', 'same', 'should',
  'some', 'such', 'than', 'that', 'them', 'then', 'there', 'these', 'they',
  'this', 'those', 'through', 'under', 'very', 'were', 'what', 'when', 'how',
  'where', 'which', 'while', 'with', 'would', 'your',
  'to',
]);
const FOLLOW_UP_REFERENCE_PATTERN =
  /\b(?:above|previous|earlier|last|first|second|third|fourth|fifth|\d+(?:st|nd|rd|th)?)\s+(?:question|questions|answer|answers|response|responses|chat|message|one)\b|\b(?:this|that|these|those|it|them|same)\b|\b(?:what(?:'s| is)\s+(?:the\s+)?(?:correct\s+)?answer|(?:give|tell|show)\s+(?:me\s+)?(?:the\s+)?answer|answer\s+(?:this|that|it))\b|\b(?:what|how)\s+about\s+(?:the\s+)?[a-d]\b|\bwhat\s+choice\s+[a-d]\b|\b(?:choice|option)\s+[a-d]\b|\bwhy\s+not\s+(?:the\s+)?[a-d]\b/i;
const UUID_PATTERN =
  /^[\da-f]{8}-[\da-f]{4}-[1-8][\da-f]{3}-[89ab][\da-f]{3}-[\da-f]{12}$/i;
const SUBJECT_ALIASES = [
  { pattern: /\b(?:scholastic\s+aptitude|aptitude|attitude)\b/i, value: 'Aptitude' },
  { pattern: /\b(?:mathematics|maths|math)\b/i, value: 'Mathematics' },
  { pattern: /\bchemistry\b/i, value: 'Chemistry' },
  { pattern: /\bphysics\b/i, value: 'Physics' },
  { pattern: /\benglish\b/i, value: 'English' },
  { pattern: /\bbiology\b/i, value: 'Biology' },
];
const REQUEST_WORDS =
  /\b(?:bring|show|find|give|list|provide|get|tell|me|some|all|the|questions?|papers?|exam|related|to|about|on|from|in|for|year|subject|what|are|is|can|you)\b/gi;

function createQuestionAnswerService({
  prisma,
  geminiService,
  llmService = geminiService,
  questionSearchService,
  now = () => Date.now(),
}) {
  let embeddingCache = null;
  let cacheExpiresAt = 0;

  async function loadEmbeddings() {
    if (embeddingCache && cacheExpiresAt > now()) return embeddingCache;
    const records = await prisma.examQuestion.findMany({
      where: { reviewStatus: 'PUBLISHED' },
      select: {
        id: true,
        year: true,
        subject: true,
        embedding: true,
      },
    });
    embeddingCache = records.filter((record) =>
      isEmbedding(record.embedding),
    );
    cacheExpiresAt = embeddingCache.length
      ? now() + SEMANTIC_CACHE_TTL_MS
      : now();
    return embeddingCache;
  }

  async function answer({
    query,
    subject = null,
    year = null,
    history = [],
  }) {
    const normalizedQuery = String(query || '').trim();
    if (GREETING_PATTERN.test(normalizedQuery)) {
      return {
        status: 'answered',
        answer: 'Hello! I’m your AI study assistant for EUEE. Ask me about a topic, and I can find related entrance-exam questions and explain the answers. What would you like to study?',
        generatedContent: false,
        citations: [],
      };
    }
    if (normalizedQuery.length < 3 || normalizedQuery.length > MAX_QUESTION_LENGTH) {
      throw new HttpError(
        400,
        `Ask a question between 3 and ${MAX_QUESTION_LENGTH} characters long.`,
      );
    }

    const inferred = inferExamFilters(normalizedQuery);
    const conversationHistory = normalizeHistory(history);
    const moreQuestionsRequest = MORE_QUESTIONS_PATTERN.test(normalizedQuery);
    const questionListRequest =
      QUESTION_LIST_REQUEST_PATTERN.test(normalizedQuery);
    const continuation = moreQuestionsRequest
      ? getQuestionContinuation(conversationHistory)
      : null;
    const selectedSubject =
      subject || inferred.subject || continuation?.subject || null;
    const selectedYear = year || inferred.year ||
      (moreQuestionsRequest ? null : continuation?.year || null);
    const searchQuery = moreQuestionsRequest
      ? continuation?.searchQuery || normalizedQuery
      : inferred.searchQuery || normalizedQuery;
    const followUpQuestionIds = getFollowUpQuestionIds(
      normalizedQuery,
      conversationHistory,
    );
    const sourceQuestionReference = extractSourceQuestionReference(normalizedQuery);
    const browseRequest =
      /\b(?:question|questions|paper|papers)\b/i.test(normalizedQuery) &&
      inferred.searchQuery.length < 2;

    let selected = [];
    let semanticResults = [];
    let usedConversationContext = false;
    if (sourceQuestionReference) {
      const sourceQuestions = await prisma.examQuestion.findMany({
        where: {
          subject: {
            equals: sourceQuestionReference.subject,
            mode: 'insensitive',
          },
          year: sourceQuestionReference.year,
          questionNumber: sourceQuestionReference.questionNumber,
          reviewStatus: 'PUBLISHED',
        },
        select: { id: true },
      });
      selected = sourceQuestions.map((record) => ({ id: record.id }));
      usedConversationContext = selected.length > 0;
    }

    if (selected.length === 0 && followUpQuestionIds.length > 0) {
      const citedQuestions = await prisma.examQuestion.findMany({
        where: {
          id: { in: followUpQuestionIds },
          reviewStatus: 'PUBLISHED',
        },
        select: { id: true },
      });
      const availableIds = new Set(citedQuestions.map((record) => record.id));
      selected = followUpQuestionIds
        .filter((id) => availableIds.has(id))
        .map((id) => ({ id }));
      usedConversationContext = selected.length > 0;
    }

    if (selected.length === 0) {
      let queryEmbedding = null;
      if (!browseRequest) {
        try {
          queryEmbedding = await geminiService.embedQuery(searchQuery);
        } catch (error) {
          if (![502, 503].includes(error.status)) throw error;
        }
      }
      const embeddings = await loadEmbeddings();
      semanticResults = queryEmbedding
        ? embeddings
          .filter((record) =>
            !continuation?.excludedIds.includes(record.id) &&
            (!selectedSubject || record.subject.toLowerCase() === selectedSubject.toLowerCase()) &&
            (!selectedYear || record.year === selectedYear))
          .map((record) => ({
            id: record.id,
            similarity: cosineSimilarity(queryEmbedding, record.embedding),
          }))
          .filter((result) => result.similarity >= MINIMUM_SIMILARITY)
          .sort((left, right) => right.similarity - left.similarity)
          .slice(0, 20)
        : [];
      const lexicalResult = browseRequest
        ? await questionSearchService.listPublished({
          subject: selectedSubject,
          year: selectedYear,
          limit: 10,
        })
        : await questionSearchService.search({
          query: (continuation?.keywordQuery || searchQuery).slice(0, 300),
          subject: selectedSubject,
          year: selectedYear,
          limit: 10,
          ...(continuation
            ? { excludeQuestionIds: continuation.excludedIds }
            : {}),
        });
      const fused = new Map();
      semanticResults.forEach((result, index) => {
        fused.set(result.id, {
          id: result.id,
          semanticSimilarity: result.similarity,
          score: 1 / (60 + index + 1),
        });
      });
      lexicalResult.items.forEach((item, index) => {
        if (continuation?.excludedIds.includes(item.id)) return;
        const current = fused.get(item.id) || {
          id: item.id,
          semanticSimilarity: 0,
          score: 0,
        };
        current.score += 1 / (60 + index + 1);
        fused.set(item.id, current);
      });
      selected = [...fused.values()]
        .sort((left, right) => right.score - left.score)
        .slice(0, RETRIEVAL_LIMIT);
    }
    if (selected.length === 0) {
      if (!browseRequest && !questionListRequest && !moreQuestionsRequest) {
        return generateGeneralAnswer(normalizedQuery, conversationHistory);
      }
      return {
        status: 'no_results',
        answer: 'I could not find a matching reviewed question in the question bank.',
        generatedContent: false,
        citations: [],
      };
    }

    const records = await prisma.examQuestion.findMany({
      where: {
        id: { in: selected.map((item) => item.id) },
        reviewStatus: 'PUBLISHED',
      },
      select: {
        id: true,
        sourceFile: true,
        questionNumber: true,
        year: true,
        subject: true,
        questionText: true,
        choices: true,
        passage: true,
        instructions: true,
        answerKey: true,
        answerKeyVerified: true,
        explanation: true,
        explanationVerified: true,
        sourcePage: true,
      },
    });
    const recordsById = new Map(records.map((record) => [record.id, record]));
    const orderedRecords = selected
      .map((item) => recordsById.get(item.id))
      .filter(Boolean);
    const citations = orderedRecords.map((record, index) => ({
      sourceId: `S${index + 1}`,
      questionId: record.id,
      questionText: record.questionText,
      source: {
        year: record.year,
        subject: record.subject,
        file: record.sourceFile,
        questionNumber: record.questionNumber,
        page: record.sourcePage,
      },
    }));
    const context = orderedRecords.map((record, index) => [
      `[S${index + 1}] ${record.subject}, ${record.year}` +
        (record.questionNumber ? `, question ${record.questionNumber}` : '') +
        (record.sourcePage ? `, page ${record.sourcePage}` : ''),
      record.instructions && `Instructions: ${record.instructions}`,
      record.passage && `Passage: ${record.passage}`,
      `Question: ${record.questionText}`,
      `Choices: ${formatChoices(record.choices)}`,
      record.answerKeyVerified && record.answerKey
        ? `Verified answer key: ${record.answerKey}`
        : null,
      record.explanationVerified && record.explanation
        ? `Verified explanation: ${record.explanation}`
        : null,
    ].filter(Boolean).join('\n')).join('\n\n');
    const generatedAnswer = await llmService.generateAnswer({
      question: moreQuestionsRequest
        ? `Show other reviewed exam questions related to this previously discussed question: ${searchQuery}`
        : normalizedQuery,
      context,
      history: conversationHistory,
    });
    const retrievalMode = usedConversationContext
      ? 'conversation'
      : semanticResults.length > 0
        ? 'hybrid'
        : 'keyword';
    if (generatedAnswer.trim() === 'NO_RELEVANT_SOURCES') {
      if (!browseRequest && !questionListRequest && !moreQuestionsRequest) {
        return generateGeneralAnswer(normalizedQuery, conversationHistory);
      }
      return {
        status: 'no_results',
        answer: 'I could not find a reviewed question relevant to that topic in the question bank.',
        generatedContent: false,
        citations: [],
        retrievalMode,
      };
    }
    return {
      status: 'answered',
      answer: generatedAnswer,
      generatedContent: true,
      citations,
      retrievalMode,
    };
  }

  async function generateGeneralAnswer(question, history) {
    const answer = await llmService.generateAnswer({
      question,
      context: '',
      history,
      answerMode: 'general',
    });
    if (answer.trim() === 'NO_RELEVANT_SOURCES') {
      throw new HttpError(
        502,
        'The AI tutor could not explain this topic. Please try asking in a different way.',
      );
    }
    return {
      status: 'answered',
      answer,
      generatedContent: true,
      citations: [],
      retrievalMode: 'general',
    };
  }

  function normalizeHistory(history) {
    if (!Array.isArray(history)) return [];
    return history
      .slice(-HISTORY_LIMIT)
      .filter((message) =>
        message &&
        ['user', 'assistant'].includes(message.role) &&
        typeof message.content === 'string',
      )
      .map((message) => ({
        role: message.role,
        content: message.content.slice(0, HISTORY_MESSAGE_MAX_LENGTH),
        citations: Array.isArray(message.citations)
          ? message.citations.slice(0, RETRIEVAL_LIMIT)
          : [],
      }));
  }

  function getFollowUpQuestionIds(query, history) {
    if (!FOLLOW_UP_REFERENCE_PATTERN.test(query)) return [];
    const citedAssistants = [...history]
      .reverse()
      .filter((message) =>
        message.role === 'assistant' &&
        Array.isArray(message.citations) &&
        message.citations.some((citation) =>
          typeof citation?.questionId === 'string' &&
          UUID_PATTERN.test(citation.questionId),
        ),
      );
    if (citedAssistants.length === 0) return [];

    const normalizedQuery = normalizeReferenceText(query);
    const matchingHistoricalCitation = citedAssistants
      .flatMap((message) => message.citations)
      .find((citation) => {
        if (
          typeof citation?.questionId !== 'string' ||
          !UUID_PATTERN.test(citation.questionId) ||
          typeof citation.questionText !== 'string'
        ) {
          return false;
        }
        const normalizedQuestion = normalizeReferenceText(citation.questionText);
        return normalizedQuestion.length >= 30 &&
          normalizedQuery.includes(normalizedQuestion);
      });
    if (matchingHistoricalCitation) {
      return [matchingHistoricalCitation.questionId];
    }
    const citedAssistant = citedAssistants[0];

    const citedIds = [...new Set(citedAssistant.citations
      .map((citation) => citation?.questionId)
      .filter((id) => typeof id === 'string' && UUID_PATTERN.test(id)))]
      .slice(0, RETRIEVAL_LIMIT);
    const ordinalMatch = query.match(
      /\b(first|1st|second|2nd|third|3rd|fourth|4th|fifth|5th)\s+(?:question|one)\b/i,
    );
    if (!ordinalMatch) return citedIds;

    const ordinalIndex = {
      first: 0,
      '1st': 0,
      second: 1,
      '2nd': 1,
      third: 2,
      '3rd': 2,
      fourth: 3,
      '4th': 3,
      fifth: 4,
      '5th': 4,
    }[ordinalMatch[1].toLowerCase()];
    const selectedId = citedIds[ordinalIndex];
    return selectedId ? [selectedId] : [];
  }

  function getQuestionContinuation(history) {
    const assistant = [...history]
      .reverse()
      .find((message) =>
        message.role === 'assistant' &&
        Array.isArray(message.citations) &&
        message.citations.some((citation) =>
          typeof citation?.questionId === 'string' &&
          UUID_PATTERN.test(citation.questionId),
        ),
      );
    if (!assistant) return null;

    const citations = assistant.citations.filter((citation) =>
      typeof citation?.questionId === 'string' &&
      UUID_PATTERN.test(citation.questionId),
    );
    const excludedIds = [...new Set(citations.map((citation) => citation.questionId))];
    const mentionedSourceIds = [
      ...new Set([...assistant.content.matchAll(/\[(S\d+)\]/g)].map((match) => match[1])),
    ];
    const anchor = mentionedSourceIds
      .map((sourceId) => citations.find((citation) => citation.sourceId === sourceId))
      .find(Boolean) || citations[0];
    const searchQuery = typeof anchor.questionText === 'string'
      ? anchor.questionText
      : assistant.content.slice(0, 300);
    if (!searchQuery.trim()) return null;

    return {
      searchQuery: searchQuery.slice(0, 300),
      keywordQuery: buildContinuationKeywordQuery(searchQuery),
      subject: anchor.source?.subject || null,
      year: Number.isInteger(anchor.source?.year) ? anchor.source.year : null,
      excludedIds,
    };
  }

  function buildContinuationKeywordQuery(text) {
    const terms = [...new Set(
      (text.toLowerCase().match(/[\p{L}\p{N}]{2,}/gu) || [])
        .filter((term) => !CONTINUATION_STOP_WORDS.has(term)),
    )].slice(0, 8);
    return terms.length ? terms.join(' OR ') : text.slice(0, 300);
  }

  function normalizeReferenceText(text) {
    return text
      .toLowerCase()
      .replace(/[^\p{L}\p{N}]+/gu, ' ')
      .replace(/\s+/g, ' ')
      .trim();
  }

  function extractSourceQuestionReference(query) {
    const subject = SUBJECT_ALIASES.find(({ pattern }) => pattern.test(query))?.value;
    const match = query.match(
      /\b(19\d{2}|20\d{2})\b[\s,;:–—-]{0,30}(?:question|q)\s*(?:(?:number|no\.?|#)\s*)?(\d+)\b/i,
    );
    if (!subject || !match) return null;
    return {
      subject,
      year: Number(match[1]),
      questionNumber: Number(match[2]),
    };
  }

  function inferExamFilters(query) {
    let searchQuery = query;
    let subject = null;
    for (const alias of SUBJECT_ALIASES) {
      if (alias.pattern.test(query)) {
        subject = alias.value;
        searchQuery = searchQuery.replace(alias.pattern, ' ');
        break;
      }
      alias.pattern.lastIndex = 0;
    }
    const yearMatch = query.match(/\b(19\d{2}|20\d{2})\b/);
    const year = yearMatch ? Number(yearMatch[0]) : null;
    if (yearMatch) searchQuery = searchQuery.replace(yearMatch[0], ' ');
    searchQuery = searchQuery
      .replace(REQUEST_WORDS, ' ')
      .replace(/[^\p{L}\p{N}]+/gu, ' ')
      .replace(/\s+/g, ' ')
      .trim();
    return { subject, year, searchQuery };
  }

  return { answer };
}

function cosineSimilarity(left, right) {
  if (!isEmbedding(left) || !isEmbedding(right)) return -1;
  let dot = 0;
  let leftNorm = 0;
  let rightNorm = 0;
  for (let index = 0; index < left.length; index += 1) {
    dot += left[index] * right[index];
    leftNorm += left[index] * left[index];
    rightNorm += right[index] * right[index];
  }
  if (leftNorm === 0 || rightNorm === 0) return -1;
  return dot / (Math.sqrt(leftNorm) * Math.sqrt(rightNorm));
}

function isEmbedding(value) {
  return Array.isArray(value) &&
    value.length === 768 &&
    value.every((number) => Number.isFinite(number));
}

function formatChoices(choices) {
  if (!choices || typeof choices !== 'object' || Array.isArray(choices)) {
    return 'None supplied';
  }
  return Object.entries(choices)
    .map(([label, text]) => `${label}. ${text || ''}`)
    .join('; ');
}

module.exports = {
  createQuestionAnswerService,
  cosineSimilarity,
  isEmbedding,
};
