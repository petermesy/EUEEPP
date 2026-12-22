function createQuestionLibraryService({ prisma }) {
  const questionSelection = {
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
    answerKey: true,
    answerKeyVerified: true,
    explanation: true,
    explanationVerified: true,
    sourcePage: true,
    hasVisuals: true,
    reviewStatus: true,
    images: {
      orderBy: { displayOrder: 'asc' },
      select: {
        fileUrl: true,
        mimeType: true,
        label: true,
        choiceLabel: true,
        displayOrder: true,
      },
    },
  };

  function toLibraryItem(row) {
    return {
      id: row.id,
      questionText: row.questionText,
      options: row.choices,
      reviewStatus: row.reviewStatus,
      answer: row.answerKeyVerified ? row.answerKey : null,
      explanation: row.explanationVerified ? row.explanation : null,
      passage: row.passage,
      instructions: row.instructions,
      hasVisuals: row.hasVisuals,
      source: {
        year: row.year,
        subject: row.subject,
        file: row.sourceFile,
        grade: row.grade,
        topic: row.topic,
        questionNumber: row.questionNumber,
        page: row.sourcePage,
      },
      images: row.images.map((image) => ({
        url: image.fileUrl,
        mimeType: image.mimeType,
        label: image.label,
        choiceLabel: image.choiceLabel,
      })),
    };
  }

  async function listPage({ cursor = null, limit = 100 } = {}) {
    const safeLimit = Number.isInteger(limit)
      ? Math.min(Math.max(limit, 1), 200)
      : 100;
    const rows = await prisma.examQuestion.findMany({
      where: { reviewStatus: 'PUBLISHED' },
      orderBy: { id: 'asc' },
      take: safeLimit + 1,
      ...(cursor ? { cursor: { id: cursor }, skip: 1 } : {}),
      select: questionSelection,
    });

    const hasNextPage = rows.length > safeLimit;
    const pageRows = hasNextPage ? rows.slice(0, safeLimit) : rows;
    return {
      items: pageRows.map(toLibraryItem),
      nextCursor: hasNextPage ? pageRows.at(-1).id : null,
    };
  }

  return { listPage };
}

module.exports = { createQuestionLibraryService };
