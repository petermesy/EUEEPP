function createStudyMaterialService({ prisma }) {
  async function listTextbooks() {
    const records = await prisma.studyMaterial.findMany({
      where: { type: 'TEXTBOOK' },
      orderBy: [{ subject: 'asc' }, { grade: 'asc' }, { title: 'asc' }],
      select: {
        id: true,
        title: true,
        subject: true,
        grade: true,
        examYear: true,
        fileUrl: true,
      },
    });

    return {
      items: records.map((record) => ({
        id: record.id,
        title: record.title,
        subject: record.subject,
        grade: record.grade,
        examYear: record.examYear,
        fileUrl: record.fileUrl,
      })),
    };
  }

  return { listTextbooks };
}

module.exports = { createStudyMaterialService };
