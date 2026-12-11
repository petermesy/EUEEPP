const { Prisma } = require('@prisma/client');
const { HttpError } = require('../errors/http-error');

function createQuestionSearchService({ prisma }) {
  const UUID_PATTERN =
    /^[\da-f]{8}-[\da-f]{4}-[1-8][\da-f]{3}-[89ab][\da-f]{3}-[\da-f]{12}$/i;

  async function listPublished({ subject = null, year = null, limit = 10 } = {}) {
    const safeLimit = Number.isInteger(limit) ? Math.min(Math.max(limit, 1), 10) : 10;
    const rows = await prisma.examQuestion.findMany({
      where: {
        reviewStatus: 'PUBLISHED',
        ...(subject ? { subject: { equals: subject, mode: 'insensitive' } } : {}),
        ...(year ? { year } : {}),
      },
      orderBy: [{ year: 'desc' }, { questionNumber: 'asc' }, { id: 'asc' }],
      take: safeLimit,
      select: {
        id: true,
        sourceFile: true,
        questionNumber: true,
        year: true,
        subject: true,
        grade: true,
        topic: true,
        questionText: true,
        choices: true,
        passage: true,
        instructions: true,
        sourcePage: true,
        hasVisuals: true,
        reviewStatus: true,
        answerKey: true,
        answerKeyVerified: true,
        explanation: true,
        explanationVerified: true,
      },
    });

    return {
      status: rows.length ? 'retrieved' : 'no_results',
      answer: rows.length
        ? `Found ${rows.length} published question${rows.length === 1 ? '' : 's'}.`
        : 'No published questions match those filters.',
      generatedContent: false,
      items: rows.map((row) => ({
        type: 'question_record',
        id: row.id,
        questionText: row.questionText,
        options: row.choices,
        passage: row.passage,
        instructions: row.instructions,
        answer: row.reviewStatus === 'PUBLISHED' && row.answerKeyVerified
          ? row.answerKey
          : null,
        explanation: row.reviewStatus === 'PUBLISHED' && row.explanationVerified
          ? row.explanation
          : null,
        reviewStatus: row.reviewStatus,
        hasVisuals: row.hasVisuals,
        source: {
          year: row.year,
          subject: row.subject,
          grade: row.grade,
          topic: row.topic,
          questionNumber: row.questionNumber,
          page: row.sourcePage,
          file: row.sourceFile,
        },
      })),
    };
  }

  async function search({
    query,
    subject = null,
    year = null,
    grade = null,
    topic = null,
    excludeQuestionIds = [],
    limit = 10,
  }) {
    const normalizedQuery = String(query || '').trim();
    if (normalizedQuery.length < 2 || normalizedQuery.length > 300) {
      throw new HttpError(400, 'Search text must be between 2 and 300 characters.');
    }

    const safeLimit = Number.isInteger(limit) ? Math.min(Math.max(limit, 1), 10) : 10;
    const searchVector = Prisma.sql`
      to_tsvector(
        'simple',
        coalesce("questionText", '') || ' ' ||
        coalesce("passage", '') || ' ' ||
        coalesce("instructions", '') || ' ' ||
        "choices"::text
      )
    `;
    const searchQuery = Prisma.sql`websearch_to_tsquery('simple', ${normalizedQuery})`;
    const excludedIds = [...new Set(
      Array.isArray(excludeQuestionIds)
        ? excludeQuestionIds.filter((id) =>
          typeof id === 'string' && UUID_PATTERN.test(id),
        )
        : [],
    )];
    const excludeClause = excludedIds.length
      ? Prisma.sql`AND "id" NOT IN (${Prisma.join(
        excludedIds.map((id) => Prisma.sql`${id}::uuid`),
      )})`
      : Prisma.empty;
    const rows = await prisma.$queryRaw(Prisma.sql`
      SELECT
        "id",
        "sourceFile",
        "questionNumber",
        "year",
        "subject",
        "grade",
        "topic",
        "questionText",
        "choices",
        "passage",
        "instructions",
        "sourcePage",
        "hasVisuals",
        "reviewStatus",
        CASE
          WHEN "reviewStatus" = 'PUBLISHED' AND "answerKeyVerified" = true
          THEN "answerKey"
          ELSE NULL
        END AS "verifiedAnswer",
        CASE
          WHEN "reviewStatus" = 'PUBLISHED' AND "explanationVerified" = true
          THEN "explanation"
          ELSE NULL
        END AS "verifiedExplanation",
        COALESCE((
          SELECT json_agg(json_build_object(
            'url', image."fileUrl",
            'mimeType', image."mimeType",
            'label', image."label",
            'choiceLabel', image."choiceLabel",
            'displayOrder', image."displayOrder"
          ) ORDER BY image."displayOrder")
          FROM "exam_question_images" AS image
          WHERE image."examQuestionId" = question."id"
        ), '[]'::json) AS "images",
        ts_rank_cd(${searchVector}, ${searchQuery}) AS "relevance"
      FROM "exam_questions" AS question
      WHERE ${searchVector} @@ ${searchQuery}
        AND "reviewStatus" = 'PUBLISHED'
        AND (${subject}::text IS NULL OR lower("subject") = lower(${subject}))
        AND (${year}::integer IS NULL OR "year" = ${year})
        AND (${grade}::text IS NULL OR lower("grade") = lower(${grade}))
        AND (${topic}::text IS NULL OR lower("topic") = lower(${topic}))
        ${excludeClause}
      ORDER BY "relevance" DESC, "year" DESC, "questionNumber" ASC
      LIMIT ${safeLimit}
    `);

    return {
      status: rows.length ? 'retrieved' : 'no_results',
      answer: rows.length
        ? `Found ${rows.length} matching reviewed question${rows.length === 1 ? '' : 's'}.`
        : 'No matching question was found in the imported question bank. Try a different keyword or filter.',
      generatedContent: false,
      items: rows.map((row) => ({
        type: 'question_record',
        id: row.id,
        questionText: row.questionText,
        options: row.choices,
        passage: row.passage,
        instructions: row.instructions,
        answer: row.verifiedAnswer,
        explanation: row.verifiedExplanation,
        reviewStatus: row.reviewStatus,
        hasVisuals: row.hasVisuals,
        images: row.images,
        source: {
          year: row.year,
          subject: row.subject,
          grade: row.grade,
          topic: row.topic,
          questionNumber: row.questionNumber,
          page: row.sourcePage,
          file: row.sourceFile,
        },
      })),
    };
  }

  return { search, listPublished };
}

module.exports = { createQuestionSearchService };
