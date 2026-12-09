# RAG PostgreSQL/pgvector Migration Plan

## Scope and preflight status

This migration targets Chemistry, Physics, Mathematics, and Scholastic Aptitude
exams from 2016 through 2018. It uses `RAG/` as a read-only source tree and
PostgreSQL with pgvector as the destination. The initial workflow is
preflight/dry-run first; it must not connect to PostgreSQL or call an embedding
provider in dry-run mode. No database rows have been inserted.

Preflight selected 12 primary root-level JSONL files containing 709 question
records. The migration will explicitly represent the documented missing
Scholastic Aptitude 2016 questions 19–22 as four source-gap rows, making the
expected question-row count 713. It will not fabricate question text, choices,
answers, passages, explanations, or images for those gaps.

## Source selection and provenance

- Discover JSONL files recursively, infer exam year and subject from record
  fields first and filename/path second, and normalize `Aptitude` to
  `Scholastic Aptitude`.
- Select one primary file for each requested subject/year pair. Root-level
  enriched files are preferred over byte-identical copies under
  `RAG/jsonl_questions/`; source selection and excluded alternatives must be
  included in the report.
- `RAG/2017_Scholastic_Aptitude.jsonl` is an alternate 60-record export. Its
  answers and explanations are all null/missing; 58 items match the selected
  `RAG/2017_Aptitude-Entrance-Exam.jsonl` by ID, stem and choices, while two
  choice sets differ. Keep the richer primary file and report the alternate;
  never merge conflicting source values silently.
- Source-specific `manual_review_required` and `manual_review_reasons` are
  preserved. No separate uncertainty/confidence field or uncertainty wording
  was found in the selected aptitude records, so the migration must not infer
  answer confidence.
- The 2018 aptitude file has contiguous records 1–53. Do not invent 54–60
  source-gap records without evidence that those questions exist in the source.
- Store complete image paths as absolute, resolved paths when the source image
  exists. Math records have no complete-question PNG paths in the supplied
  image tree; retain a null path and explicit unavailable status rather than
  synthesizing one.

## Validation and run ordering

1. Discover files and form the primary source set; report duplicate and
   alternate candidates.
2. Parse every selected JSONL line; fail before database access on invalid JSON,
   missing identifiers, duplicate question numbers/IDs, out-of-range choice
   labels, invalid answers, path traversal, missing image files, or invalid PNG
   data.
3. Preserve JSON nulls. Store separate availability statuses for answers,
   passages, and images. A null answer in source remains null. Explicit source
   gaps use a stable synthetic `question_id` and `source_status='source_gap'`.
4. Resolve PDFs from `RAG/asset/<year>/` by subject/year and preserve their
   resolved paths as exam provenance.
5. Generate a machine-readable dry-run report before any apply operation.
6. Apply the idempotent SQL migration (`CREATE ... IF NOT EXISTS`) and import
   catalog/questions in transactions and batches of 50 only after preflight
   passes.
7. Generate deterministic structured text and SHA-256 hashes. In resume mode,
   skip an embedding only when its input hash and embedding model both match.
   Quarantine stale questions as `source_status='orphaned'`; do not delete
   source files.
8. Default to text-only embeddings. Search mode excludes answers and
   explanations. Multimodal mode additionally stores image vectors in the
   separate image-embedding table when the configured image-capable model is
   available. OCR is opt-in, supplementary, and records text/confidence/status.
9. Run post-import integrity checks and sample semantic/keyword/hybrid searches
   for each subject/year. Compare database counts to selected source rows plus
   explicitly represented source gaps.

## Planned deliverables

- Python dependency manifest and environment template.
- Idempotent PostgreSQL/pgvector schema migration and Python migration CLI.
- Configurable embedding CLI with text-only/search/multimodal modes, batching,
  retries, hashes, resume, and dry-run.
- Optional OCR support that never replaces the source image.
- Semantic, keyword, hybrid, and image-aware retrieval helpers with filters.
- Tests covering file discovery, source selection, schema validation, gaps,
  image validation, stable embedding text/hashes, and retrieval query building.
- Reproducible README instructions, migration report, and post-migration checks.

## Dry-run blockers / disclosed limitations

- No PostgreSQL migration or inserts were attempted; no database connection
  details were consulted.
- No embedding API calls were attempted; provider credentials are not required
  for dry-run.
- 180 Mathematics records have no complete-question PNG in `RAG/images/`.
- The alternate 2017 aptitude export differs in choices for two question IDs;
  this is reported, not silently merged.
- The input ends at question 53 for 2018 Scholastic Aptitude. Its source does not
  document whether additional questions exist.
