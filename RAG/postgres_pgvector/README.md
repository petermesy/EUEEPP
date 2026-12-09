# PostgreSQL + pgvector exam question bank

This package loads the reviewed JSONL source records under `RAG/` into a
PostgreSQL database, generates reproducible embeddings, and exposes semantic,
keyword, hybrid, and optional image-semantic retrieval helpers.

The original JSONL, PDFs, and PNGs are read-only inputs. A dry run does not
connect to PostgreSQL, call an embedding API, or change any source file.

## Preflight result

See [`MIGRATION_PLAN.md`](MIGRATION_PLAN.md) and
[`dry_run_report.json`](dry_run_report.json). The current audited sources have
709 question records, plus four explicit source-gap rows for the documented
2016 Scholastic Aptitude questions 19–22. The expected question count is 713.
There are 12 requested exams and four subjects. The report records the
alternate 2017 aptitude export, missing answers/passages, manual review flags,
and image coverage.

All 529 image paths referenced by the selected primary sources exist and pass
PNG integrity checks. The 180 Mathematics records have no supplied complete
question image; their `image_path` remains null. No image is inferred or
generated. The 2018 aptitude file contains questions 1–53; questions 54–60 are
not created without evidence that they are missing source items.

The primary 2017 aptitude file is `2017_Aptitude-Entrance-Exam.jsonl`.
`2017_Scholastic_Aptitude.jsonl` is an alternate with all answers and
explanations absent, and two choice sets differ. It is reported but not merged.
Answer and manual-review values in the selected records are preserved; null
answers remain null.

## Requirements and configuration

PostgreSQL must have the pgvector extension available. The configured database
role needs permission to create the extension the first time, or an
administrator must install it beforehand.

```bash
cd RAG/postgres_pgvector
python3 -m venv .venv
source .venv/bin/activate
pip install -r requirements.txt
cp .env.example .env
```

Set `DATABASE_URL` in `.env` only for an apply or database-validation run. The
provided `.env.example` selects Gemini (`gemini-embedding-001`, 1536
dimensions); if `GEMINI_API_KEY` is present without an explicit provider, the
script selects Gemini automatically. OpenAI-compatible embeddings remain
available by setting `EMBEDDING_PROVIDER=openai`,
`EMBEDDING_API_KEY`, and `EMBEDDING_MODEL=text-embedding-3-small`. Never put
secrets in source control; `.env` is ignored.

## Dry run, apply, resume

Preflight is the default and is safe to repeat:

```bash
python migrate.py --dry-run
python migrate.py --dry-run --subject "Scholastic Aptitude" --year 2016
```

The preflight validates JSONL, identifiers, per-exam uniqueness, choice labels,
answers, image containment, PNG structure/CRC/data, and matching source PDFs.
It writes a JSON report. Invalid in-scope input stops the run before database
connection.

Review the report and migration plan before applying:

```bash
python migrate.py --apply
python migrate.py --apply --resume
python migrate.py --apply --resume --subject Chemistry --year 2017
```

The SQL file uses idempotent extension/table/index creation. Import is
transactional, uses 50-record batches, updates changed records, and marks
records absent from a refreshed source snapshot as `orphaned` rather than
deleting them. `--resume` compares source hashes and skips unchanged rows.
Source gaps are explicit rows with null content and `source_status='source_gap'`.

## Embeddings

The default embedding mode is text-only. It embeds structured subject/year/
question metadata, instructions, passage, stem, choices, answer, explanation,
visual descriptions, and image path. Missing values use explicit markers and
are never replaced with invented content.

Gemini uses `RETRIEVAL_DOCUMENT` for indexed questions and
`RETRIEVAL_QUERY` for semantic-search queries, with `outputDimensionality=1536`
to match the existing pgvector schema. Each API batch contains at most 50
records.

```bash
python embed.py --dry-run
python embed.py --apply --resume
python embed.py --apply --mode search --resume
python embed.py --apply --mode multimodal --resume
```

`search` excludes answers and explanations. `multimodal` additionally stores
local CLIP image vectors separately from the 1536-dimensional text vectors;
install `requirements-image.txt` first. The image table uses the
512-dimensional `openai/clip-vit-base-patch32` model and stores image SHA-256
hashes. The three text modes share one row per question/model as required by
the unique key; selecting a different mode replaces that model's current text
embedding after its content hash changes.

Embedding input batches are capped at 50. Transient API/network errors are
retried with exponential backoff; invalid responses or exhausted retries stop
the run and are logged. Source gaps and orphaned questions are not embedded.

Optional OCR runs Tesseract TSV on supplied PNGs during migration and stores
recognized text, mean word confidence (0–100), and status. OCR is a supplement,
never replaces the original image:

```bash
sudo apt install tesseract-ocr
python migrate.py --apply --resume --ocr
```

## Retrieval

The `retrieval.py` module exports `semantic_search`, `keyword_search`,
`hybrid_search`, and `semantic_image_search`. All return the question's full
`image_path` field (null only where the source has no image) and accept subject,
year, visual-content, manual-review, and answer-availability filters. The image
retriever uses a text vector from the same CLIP model as the image vectors.

Import from a Python process whose current working directory is this package:

```python
import os
from embed import (
    ClipImageEmbedder,
    _load_env_file,
    request_embeddings,
    resolve_embedding_settings,
)
from retrieval import hybrid_search

_load_env_file()
query = "How does induced current oppose a change in magnetic flux?"
provider, model, dimensions, base_url = resolve_embedding_settings()
key_name = "GEMINI_API_KEY" if provider == "gemini" else "EMBEDDING_API_KEY"
vector = request_embeddings(
    [query],
    api_key=os.environ[key_name],
    base_url=base_url,
    model=model,
    dimensions=dimensions,
    provider=provider,
    task_type="RETRIEVAL_QUERY",
)[0]
results = hybrid_search(
    connection,
    query,
    vector,
    subject="Physics",
    year=2016,
    answer_available=True,
    limit=10,
)
```

## Post-migration validation and tests

```bash
python validate.py
python validate.py --require-embeddings
python validate.py --semantic-samples
python -m unittest discover -s tests -v
```

Validation compares active per-exam row counts with the selected JSONL plus
explicit source gaps, checks source IDs and image paths, verifies 1536-vector
dimensions and deterministic text/hash agreement when embeddings are present,
confirms only the documented source-gap keys, and performs keyword sample
searches for each selected subject/year. Without embeddings, the default
validation reports them as `not_generated`; `--require-embeddings` makes that
state a failure. `--semantic-samples` additionally calls the configured
embedding API and checks semantic retrieval for each exam.

## Migration data semantics

- `answer_status`, `passage_status`, `image_status`, and
  `question_text_status` distinguish available, unavailable, not-provided, and
  source-gap data.
- Original `manual_review_required`, `manual_review_reasons`, extraction flags,
  source line/file, and source hash are retained.
- PostgreSQL-incompatible U+0000 characters are stored as the literal `\u0000`
  escape only in database-bound values. Original JSONL files and source hashes
  remain unchanged; affected field paths and escape counts are reported.
- Questions with null answers or absent passages remain searchable; their
  missing fields are explicitly labeled in embedding text. Do not interpret
  every null answer/passage as a source gap.
- Source `question_id` values are namespaced by exam because many exam papers
  reuse identifiers such as `1`.
