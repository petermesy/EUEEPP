const { isDeepStrictEqual } = require('node:util');

const QUESTION_FIELDS = [
  'questionNumber',
  'year',
  'subject',
  'grade',
  'topic',
  'questionText',
  'choices',
  'passage',
  'instructions',
  'answerKey',
  'answerKeyVerified',
  'explanation',
  'explanationVerified',
  'sourcePage',
  'hasVisuals',
  'reviewStatus',
];
const EMBEDDING_SOURCE_FIELDS = [
  'questionText',
  'choices',
  'passage',
  'instructions',
];

async function importQuestionRecords({
  prisma,
  cloudinaryUploader,
  questions,
  forceImageRefresh = () => false,
  onProgress = () => {},
}) {
  const report = {
    inserted: 0,
    updatedExisting: 0,
    unchanged: 0,
    uploadedImages: 0,
    replacedImageSets: 0,
    cleanupFailures: [],
    processed: 0,
  };

  for (const question of questions) {
    const {
      images,
      unsupportedVisuals,
      ...questionData
    } = question;
    const existing = await prisma.examQuestion.findUnique({
      where: {
        sourceFile_sourceQuestionId: {
          sourceFile: question.sourceFile,
          sourceQuestionId: question.sourceQuestionId,
        },
      },
      select: {
        id: true,
        ...Object.fromEntries(QUESTION_FIELDS.map((field) => [field, true])),
        images: {
          select: {
            label: true,
            choiceLabel: true,
            displayOrder: true,
            mimeType: true,
            cloudinaryPublicId: true,
          },
        },
      },
    });
    if (existing) {
      await updateExistingQuestion({
        prisma,
        cloudinaryUploader,
        existing,
        questionData,
        images,
        forceReplaceImages: forceImageRefresh(questionData.sourceFile),
        report,
      });
      report.processed += 1;
      onProgress(report);
      continue;
    }

    let uploadedImages = [];
    try {
      uploadedImages = await uploadImages(images, cloudinaryUploader);

      await prisma.examQuestion.create({
        data: {
          ...questionData,
          images: {
            create: uploadedImages.map((image) => ({
              label: image.label,
              choiceLabel: image.choiceLabel,
              displayOrder: image.displayOrder,
              mimeType: image.mimeType,
              cloudinaryPublicId: image.publicId,
              fileUrl: image.secureUrl,
            })),
          },
        },
      });
      report.inserted += 1;
      report.uploadedImages += uploadedImages.length;
      report.processed += 1;
      onProgress(report);
    } catch (error) {
      if (uploadedImages.length) {
        await cleanupUploadedImages(cloudinaryUploader, uploadedImages, error);
      }
      throw error;
    }
  }
  return report;
}

async function updateExistingQuestion({
  prisma,
  cloudinaryUploader,
  existing,
  questionData,
  images,
  forceReplaceImages,
  report,
}) {
  const changedFields = QUESTION_FIELDS.filter(
    (field) => !isDeepStrictEqual(existing[field], questionData[field]),
  );
  const replaceImages = forceReplaceImages ||
    !sameImageMetadata(existing.images, images);
  if (changedFields.length === 0 && !replaceImages) {
    report.unchanged += 1;
    return;
  }

  const uploadedImages = replaceImages
    ? await uploadImages(images, cloudinaryUploader)
    : [];
  const semanticContentChanged = EMBEDDING_SOURCE_FIELDS.some((field) =>
    changedFields.includes(field),
  );
  try {
    await prisma.examQuestion.update({
      where: { id: existing.id },
      data: {
        ...questionData,
        ...(semanticContentChanged ? { embedding: null } : {}),
        ...(replaceImages
          ? {
              images: {
                deleteMany: {},
                create: uploadedImages.map(toImageRecord),
              },
            }
          : {}),
      },
    });
  } catch (error) {
    await cleanupUploadedImages(cloudinaryUploader, uploadedImages, error);
    throw error;
  }

  report.updatedExisting += 1;
  if (replaceImages) {
    report.replacedImageSets += 1;
    report.uploadedImages += uploadedImages.length;
    const cleanupResults = await Promise.allSettled(
      existing.images.map((image) =>
        cloudinaryUploader.destroy(image.cloudinaryPublicId, 'image'),
      ),
    );
    cleanupResults.forEach((result, index) => {
      if (result.status === 'rejected') {
        report.cleanupFailures.push({
          publicId: existing.images[index].cloudinaryPublicId,
          message: result.reason?.message || 'Image cleanup failed.',
        });
      }
    });
  }
}

function sameImageMetadata(existingImages = [], sourceImages = []) {
  if (existingImages.length !== sourceImages.length) return false;
  const existing = existingImages
    .map(({ label, choiceLabel, displayOrder, mimeType }) => ({
      label,
      choiceLabel,
      displayOrder,
      mimeType,
    }))
    .sort((left, right) => left.displayOrder - right.displayOrder);
  const source = sourceImages
    .map(({ label, choiceLabel, displayOrder, mimeType }) => ({
      label,
      choiceLabel,
      displayOrder,
      mimeType,
    }))
    .sort((left, right) => left.displayOrder - right.displayOrder);
  return isDeepStrictEqual(existing, source);
}

async function uploadImages(images, cloudinaryUploader) {
  const uploadedImages = [];
  try {
    for (const image of images) {
      const uploaded = await cloudinaryUploader.upload({
        buffer: image.buffer,
        originalFileName: image.originalFileName,
        mimeType: image.mimeType,
        resourceType: 'image',
      });
      uploadedImages.push({
        ...uploaded,
        label: image.label,
        choiceLabel: image.choiceLabel,
        displayOrder: image.displayOrder,
        mimeType: image.mimeType,
      });
    }
    return uploadedImages;
  } catch (error) {
    await cleanupUploadedImages(cloudinaryUploader, uploadedImages, error);
    throw error;
  }
}

function toImageRecord(image) {
  return {
    label: image.label,
    choiceLabel: image.choiceLabel,
    displayOrder: image.displayOrder,
    mimeType: image.mimeType,
    cloudinaryPublicId: image.publicId,
    fileUrl: image.secureUrl,
  };
}

async function cleanupUploadedImages(cloudinaryUploader, images, error) {
  const cleanup = await Promise.allSettled(
    images.map((image) => cloudinaryUploader.destroy(image.publicId, 'image')),
  );
  const failures = cleanup
    .filter((result) => result.status === 'rejected')
    .map((result) => result.reason);
  if (failures.length) {
    throw new AggregateError(
      [error, ...failures],
      'Question import failed and Cloudinary cleanup was incomplete.',
    );
  }
}

module.exports = { importQuestionRecords };
