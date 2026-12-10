function createAdminService({ prisma, cloudinaryUploader }) {
  async function listPendingUsers() {
    return prisma.user.findMany({
      where: { status: 'PENDING_ADMIN_APPROVAL' },
      select: {
        id: true,
        name: true,
        email: true,
        phone: true,
        createdAt: true,
      },
      orderBy: { createdAt: 'asc' },
      take: 10,
    });
  }

  async function approveUser(userId) {
    const result = await prisma.user.updateMany({
      where: { id: userId, status: 'PENDING_ADMIN_APPROVAL' },
      data: { status: 'ACTIVE' },
    });
    return result.count === 1;
  }

  async function uploadMaterial(input) {
    const uploaded = await cloudinaryUploader.upload({
      buffer: input.buffer,
      originalFileName: input.originalFileName,
      mimeType: input.mimeType,
    });
    try {
      return await prisma.studyMaterial.create({
        data: {
          title: input.title,
          type: input.type,
          subject: input.subject,
          grade: input.grade,
          examYear: input.examYear,
          cloudinaryPublicId: uploaded.publicId,
          fileUrl: uploaded.secureUrl,
          originalFileName: input.originalFileName,
          fileSizeBytes: input.buffer.length,
          uploadedByTelegramId: input.telegramId || null,
          uploadedByUserId: input.uploadedByUserId || null,
        },
      });
    } catch (error) {
      try {
        await cloudinaryUploader.destroy(uploaded.publicId, 'raw');
      } catch (cleanupError) {
        throw new AggregateError(
          [error, cleanupError],
          'The material record could not be saved and the uploaded file could not be removed.',
        );
      }
      throw error;
    }
  }

  return { listPendingUsers, approveUser, uploadMaterial };
}

module.exports = { createAdminService };
