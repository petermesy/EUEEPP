const fs = require('node:fs/promises');
const path = require('node:path');

const MAX_IMAGE_BYTES = 8 * 1024 * 1024;
const IMAGE_TYPES = new Map([
  ['image/png', { extension: 'png', signature: Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]) }],
  ['image/jpeg', { extension: 'jpg', signature: Buffer.from([0xff, 0xd8, 0xff]) }],
  ['image/webp', { extension: 'webp', signature: Buffer.from('RIFF') }],
]);
const SUBJECTS = [
  ['scholastic aptitude', 'Aptitude'],
  ['aptitude', 'Aptitude'],
  ['biology', 'Biology'],
  ['chemistry', 'Chemistry'],
  ['mathematics', 'Mathematics'],
  ['physics', 'Physics'],
  ['english', 'English'],
];
const VISUAL_FLAGS = [
  'contains_equation',
  'contains_graph',
  'contains_diagram',
  'contains_chemical_equation',
];
const VISUAL_REFERENCE_PATTERN =
  /\b(?:equation|graph|diagram|figure|chart|plot|schematic|circuit|illustration|picture|image|shown below|shown above|as shown|see below|following table|table below|table above)\b/i;
const SYMBOLIC_CONTENT_PATTERN =
  /[=+×÷√∑∫≤≥≠±∞^₀-₉⁰-⁹]|\b\d{1,3}\s*\/\s*\d{1,3}\b|\b[A-Z][a-z]?\d+(?:[A-Z][a-z]?\d*)+\b|\b[A-Z][a-z]?\d+\b|\b[a-z]\s*=\s*/u;

function inferSource(filePath, rootDirectory) {
  const relativePath = path.relative(rootDirectory, filePath).split(path.sep).join('/');
  const basename = path.basename(filePath, path.extname(filePath));
  const yearMatch = basename.match(/(?:^|[^0-9])(19\d{2}|20\d{2})(?=$|[^0-9])/) ||
    relativePath.match(/(?:^|[^0-9])(19\d{2}|20\d{2})(?=$|[^0-9])/);
  if (!yearMatch) throw new Error(`Could not infer exam year from ${relativePath}`);

  const normalizedName = basename
    .replace(/(19\d{2}|20\d{2})/g, ' ')
    .replace(/[_-]+/g, ' ')
    .replace(/\b(entrance|exam|questions?|paper)\b/gi, ' ')
    .replace(/\s+/g, ' ')
    .trim()
    .toLowerCase();
  const subject = SUBJECTS.find(([needle]) => normalizedName.includes(needle))?.[1];
  if (!subject) throw new Error(`Could not infer subject from ${relativePath}`);
  return { sourceFile: relativePath, year: Number(yearMatch[1]), subject };
}

function normalizeChoices(choices) {
  if (!choices || typeof choices !== 'object' || Array.isArray(choices)) return {};
  const normalized = {};
  for (const [label, text] of Object.entries(choices)) {
    if (!/^[A-Z]$/.test(label)) continue;
    normalized[label] = typeof text === 'string' ? sanitizeText(text) : null;
  }
  return normalized;
}

function sanitizeText(value) {
  return value.replace(/\0/g, ' ');
}

function decodeImage(image, { label, choiceLabel, sourceQuestionId, index }) {
  if (!image || typeof image !== 'object' || image.encoding !== 'base64') return null;
  const definition = IMAGE_TYPES.get(image.type);
  if (!definition || typeof image.data !== 'string') return null;
  const encoded = image.data
    .replace(/^data:image\/[a-zA-Z0-9.+-]+;base64,/, '')
    .replace(/\s/g, '');
  if (!/^(?:[A-Za-z0-9+/]{4})*(?:[A-Za-z0-9+/]{2}==|[A-Za-z0-9+/]{3}=)?$/.test(encoded)) {
    return null;
  }
  const buffer = Buffer.from(encoded, 'base64');
  if (buffer.length === 0 || buffer.length > MAX_IMAGE_BYTES) return null;
  if (!buffer.subarray(0, definition.signature.length).equals(definition.signature)) {
    return null;
  }
  if (image.type === 'image/webp' && buffer.toString('ascii', 8, 12) !== 'WEBP') {
    return null;
  }
  return {
    buffer,
    mimeType: image.type,
    originalFileName: `question-${sourceQuestionId}-${index}.${definition.extension}`,
    label: typeof label === 'string'
      ? sanitizeText(label).slice(0, 160)
      : null,
    choiceLabel,
    displayOrder: index,
  };
}

function extractImages(record, sourceQuestionId) {
  if (!requiresVisualAsset(record)) {
    return { images: [], unsupported: 0 };
  }

  const images = [];
  let unsupported = 0;
  let index = 0;
  const candidates = [];
  const visuals = Array.isArray(record.visuals) ? record.visuals : [];
  const completeQuestionVisual = visuals.find(
    (visual) => visual?.label === 'complete-question',
  );
  if (completeQuestionVisual) {
    candidates.push({
      image: completeQuestionVisual,
      label: completeQuestionVisual.label,
      choiceLabel: null,
    });
  }
  const choiceLabelsByVisualIndex = new Map();
  if (
    !completeQuestionVisual &&
    record.choice_visuals &&
    typeof record.choice_visuals === 'object'
  ) {
    for (const [choiceLabel, visualList] of Object.entries(record.choice_visuals)) {
      if (!Array.isArray(visualList)) continue;
      for (const visual of visualList) {
        if (Number.isInteger(visual)) {
          if (visual < 0 || visual >= visuals.length) {
            unsupported += 1;
          } else if (/^[A-Z]$/.test(choiceLabel)) {
            choiceLabelsByVisualIndex.set(visual, choiceLabel);
          }
        } else if (visual && typeof visual === 'object') {
          candidates.push({
            image: visual,
            label: visual.label,
            choiceLabel: /^[A-Z]$/.test(choiceLabel) ? choiceLabel : null,
          });
        } else {
          unsupported += 1;
        }
      }
    }
  }
  if (!completeQuestionVisual) {
    visuals.forEach((image, visualIndex) => {
      candidates.push({
        image,
        label: image?.label,
        choiceLabel: choiceLabelsByVisualIndex.get(visualIndex) || null,
      });
    });
  }
  for (const candidate of candidates) {
    index += 1;
    const image = decodeImage(candidate.image, {
      label: candidate.label,
      choiceLabel: candidate.choiceLabel,
      sourceQuestionId,
      index,
    });
    if (image) images.push(image);
    else unsupported += 1;
  }
  return { images, unsupported };
}

function normalizeRecord(record, source, lineNumber) {
  const questionText = typeof record.question === 'string'
    ? sanitizeText(record.question).trim()
    : '';
  if (!questionText) return null;

  const rawId = record.question_id ?? record.id ?? lineNumber;
  const sourceQuestionId = String(rawId);
  const { images, unsupported } = extractImages(record, sourceQuestionId);
  const parsedNumber = Number(rawId);
  const page = Number(record.page);
  const answerKey = typeof record.answer === 'string' && record.answer.trim()
    ? sanitizeText(record.answer).trim()
    : null;
  const hasVisuals = requiresVisualAsset(record);

  return {
    ...source,
    sourceQuestionId,
    questionNumber: Number.isSafeInteger(parsedNumber) && parsedNumber > 0
      ? parsedNumber
      : null,
    grade: null,
    topic: null,
    questionText,
    choices: normalizeChoices(record.choices),
    passage: typeof record.passage === 'string'
      ? sanitizeText(record.passage)
      : null,
    instructions: typeof record.instructions === 'string'
      ? sanitizeText(record.instructions)
      : null,
    answerKey,
    answerKeyVerified: Boolean(answerKey),
    explanation: typeof record.explanation === 'string'
      ? sanitizeText(record.explanation)
      : null,
    explanationVerified: typeof record.explanation === 'string' &&
      sanitizeText(record.explanation).trim().length > 0,
    sourcePage: Number.isSafeInteger(page) && page > 0 ? page : null,
    hasVisuals,
    reviewStatus: record.manual_review_required === true
      ? 'NEEDS_REVIEW'
      : 'PUBLISHED',
    images,
    unsupportedVisuals: unsupported,
  };
}

function requiresVisualAsset(record) {
  if (
    Array.isArray(record.visuals) &&
    record.visuals.some((visual) => visual?.label === 'complete-question')
  ) {
    return true;
  }

  if (
    record.manual_review_required === true ||
    VISUAL_FLAGS.some((flag) => record[flag] === true)
  ) {
    return true;
  }

  const choiceVisuals = record.choice_visuals;
  if (
    choiceVisuals &&
    typeof choiceVisuals === 'object' &&
    Object.values(choiceVisuals).some(
      (visuals) => Array.isArray(visuals) && visuals.length > 0,
    )
  ) {
    return true;
  }

  const text = [
    record.question,
    record.question_text,
    record.passage,
    record.instructions,
    ...(record.choices && typeof record.choices === 'object'
      ? Object.values(record.choices)
      : []),
  ]
    .filter((value) => typeof value === 'string')
    .join(' ');
  return VISUAL_REFERENCE_PATTERN.test(text) ||
    SYMBOLIC_CONTENT_PATTERN.test(text);
}

async function loadQuestionFiles(rootDirectory) {
  const files = [];
  async function visit(directory) {
    const entries = await fs.readdir(directory, { withFileTypes: true });
    for (const entry of entries) {
      const filePath = path.join(directory, entry.name);
      if (entry.isDirectory()) {
        await visit(filePath);
      } else if (entry.isFile() && entry.name.endsWith('.jsonl')) {
        files.push(filePath);
      }
    }
  }
  await visit(rootDirectory);
  return files.sort();
}

async function parseQuestionFiles(rootDirectory) {
  const files = await loadQuestionFiles(rootDirectory);
  const questions = [];
  const report = {
    files: files.length,
    lines: 0,
    imported: 0,
    skippedMissingQuestion: 0,
    invalidJson: 0,
    missingAnswerKey: 0,
    needsReview: 0,
    hasVisuals: 0,
    imageAssets: 0,
    unsupportedVisuals: 0,
    imageBytes: 0,
  };

  for (const filePath of files) {
    const source = inferSource(filePath, rootDirectory);
    const contents = await fs.readFile(filePath, 'utf8');
    const lines = contents.split(/\r?\n/);
    for (let index = 0; index < lines.length; index += 1) {
      if (!lines[index].trim()) continue;
      report.lines += 1;
      let record;
      try {
        record = JSON.parse(lines[index]);
      } catch {
        report.invalidJson += 1;
        continue;
      }
      if (!record || typeof record !== 'object' || Array.isArray(record)) {
        report.invalidJson += 1;
        continue;
      }
      const question = normalizeRecord(record, source, index + 1);
      if (!question) {
        report.skippedMissingQuestion += 1;
        continue;
      }
      if (!question.answerKey) report.missingAnswerKey += 1;
      if (question.reviewStatus === 'NEEDS_REVIEW') report.needsReview += 1;
      if (question.hasVisuals) report.hasVisuals += 1;
      report.imageAssets += question.images.length;
      report.unsupportedVisuals += question.unsupportedVisuals;
      report.imageBytes += question.images.reduce(
        (total, image) => total + image.buffer.length,
        0,
      );
      questions.push(question);
    }
  }
  report.imported = questions.length;
  return { questions, report };
}

module.exports = {
  inferSource,
  extractImages,
  MAX_IMAGE_BYTES,
  normalizeChoices,
  normalizeRecord,
  parseQuestionFiles,
  requiresVisualAsset,
};
