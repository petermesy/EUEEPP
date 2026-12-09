#!/usr/bin/env python3
from __future__ import annotations

import argparse
import json
import os
import sys
from datetime import datetime, timezone
from pathlib import Path
from typing import Any

from embed import (
    _read_image_hash,
    _load_env_file,
    build_embedding_text,
    embedding_hash,
    request_embeddings,
    resolve_embedding_settings,
)
from migration import (
    ExamSource,
    MigrationInputError,
    _png_is_valid,
    discover_exam_sources,
    escape_postgres_nul,
)
from retrieval import keyword_search, semantic_search


ROOT = Path(__file__).resolve().parents[1]


def validate_database(
    connection: Any,
    exams: list[ExamSource],
    *,
    embedding_model: str,
    semantic_samples: bool,
    require_embeddings: bool = False,
) -> dict[str, Any]:
    failures: list[str] = []
    scope_predicate = "(s.name, e.year) IN (" + ", ".join(["(%s, %s)"] * len(exams)) + ")"
    scope_parameters = [
        value for exam in exams for value in (exam.subject, exam.year)
    ]
    summary = {
        "subjects": 0,
        "exams": 0,
        "questions": 0,
        "expected_questions": sum(len(exam.records) for exam in exams),
        "explicit_source_gaps": 0,
        "missing_or_invalid_images": 0,
        "embedded_records": 0,
        "embedding_validation": "not_generated",
        "embedding_dimensions_valid": None,
        "embedding_hashes_valid": None,
        "keyword_sample_searches": 0,
        "semantic_sample_searches": 0,
    }

    subject_count = connection.execute(
        "SELECT COUNT(*) AS count FROM subjects"
    ).fetchone()["count"]
    summary["subjects"] = subject_count
    expected_subjects = len({exam.subject for exam in exams})
    if subject_count < expected_subjects:
        failures.append(f"Expected at least {expected_subjects} subjects, found {subject_count}.")

    for exam in exams:
        source_by_number = {record["question_number"]: record for record in exam.records}
        rows = connection.execute(
            """
            SELECT q.id, q.question_number, q.question_id, q.question_text, q.choices,
                   q.answer, q.explanation, q.passage, q.passage_status, q.instructions,
                   q.pages, q.page, q.visuals, q.image_path, q.image_dpi, q.has_image,
                   q.contains_equation, q.contains_graph, q.contains_diagram,
                   q.contains_chemical_equation, q.choices_extraction_status,
                   q.image_extraction_status, q.extraction_method,
                   q.manual_review_required, q.manual_review_reasons, q.answer_status,
                   q.question_text_status, q.image_status, q.source_status,
                   q.source_availability, q.source_file, q.source_line, q.source_hash,
                   q.ocr_text, q.ocr_confidence, q.ocr_status
            FROM questions q
            JOIN exams e ON e.id = q.exam_id
            JOIN subjects s ON s.id = e.subject_id
            WHERE s.name = %s AND e.year = %s AND q.source_status <> 'orphaned'
            ORDER BY q.question_number
            """,
            (exam.subject, exam.year),
        ).fetchall()
        summary["exams"] += 1
        summary["questions"] += len(rows)
        if len(rows) != len(exam.records):
            failures.append(
                f"{exam.subject} {exam.year}: expected {len(exam.records)} question rows, "
                f"found {len(rows)}."
            )
        by_number = {row["question_number"]: row for row in rows}
        if len(by_number) != len(rows):
            failures.append(f"{exam.subject} {exam.year}: duplicate question numbers found.")
        if len({row["question_id"] for row in rows}) != len(rows):
            failures.append(f"{exam.subject} {exam.year}: duplicate source question IDs found.")

        for number, source in source_by_number.items():
            row = by_number.get(number)
            if row is None:
                continue
            if row["source_hash"] != source["source_hash"]:
                failures.append(
                    f"{exam.subject} {exam.year} Q{number}: source hash differs from preflight."
                )
            if row["source_status"] != source["source_status"]:
                failures.append(
                    f"{exam.subject} {exam.year} Q{number}: source status mismatch."
                )
            if row["answer"] != source["answer"]:
                failures.append(
                    f"{exam.subject} {exam.year} Q{number}: source answer was not preserved."
                )
            if row["image_path"] != source["image_path"]:
                failures.append(
                    f"{exam.subject} {exam.year} Q{number}: image path mismatch."
                )
            for field in (
                "question_number",
                "question_id",
                "question_text",
                "choices",
                "answer",
                "explanation",
                "passage",
                "instructions",
                "pages",
                "page",
                "visuals",
                "image_path",
                "image_dpi",
                "has_image",
                "contains_equation",
                "contains_graph",
                "contains_diagram",
                "contains_chemical_equation",
                "choices_extraction_status",
                "image_extraction_status",
                "extraction_method",
                "manual_review_required",
                "manual_review_reasons",
                "source_status",
                "answer_status",
                "passage_status",
                "image_status",
                "question_text_status",
                "source_availability",
                "source_file",
                "source_line",
                "source_hash",
                "ocr_text",
                "ocr_confidence",
                "ocr_status",
            ):
                expected_value = escape_postgres_nul(source[field], field)[0]
                if row[field] != expected_value:
                    failures.append(
                        f"{exam.subject} {exam.year} Q{number}: {field} differs from source."
                    )
            if source["source_status"] == "source_gap":
                summary["explicit_source_gaps"] += 1
                if any(row[key] is not None for key in ("question_text", "answer", "passage")):
                    failures.append(
                        f"{exam.subject} {exam.year} Q{number}: source gap contains fabricated content."
                    )
            elif source["image_path"]:
                if not Path(source["image_path"]).is_file() or not _png_is_valid(
                    Path(source["image_path"])
                ):
                    summary["missing_or_invalid_images"] += 1
                    failures.append(
                        f"{exam.subject} {exam.year} Q{number}: referenced image is missing or invalid."
                    )

        if exam.records:
            sample = next(
                (
                    record
                    for record in exam.records
                    if record["source_status"] == "available"
                    and isinstance(record["question_text"], str)
                    and record["question_text"].strip()
                ),
                None,
            )
            if sample:
                results = keyword_search(
                    connection,
                    sample["question_text"],
                    subject=exam.subject,
                    year=exam.year,
                    limit=5,
                )
                summary["keyword_sample_searches"] += 1
                if not any(item["question_number"] == sample["question_number"] for item in results):
                    failures.append(
                        f"Keyword sample did not return {exam.subject} {exam.year} "
                        f"Q{sample['question_number']}."
                    )

    duplicate_count = connection.execute(
        """
        SELECT COUNT(*) AS count FROM (
            SELECT exam_id, question_id FROM questions
            WHERE source_status <> 'orphaned'
            GROUP BY exam_id, question_id HAVING COUNT(*) > 1
        ) duplicates
        """
    ).fetchone()["count"]
    if duplicate_count:
        failures.append(f"Found {duplicate_count} duplicate source question IDs.")

    gap_rows = connection.execute(
        """
        SELECT s.name, e.year, q.question_number, q.question_text, q.answer, q.passage
        FROM questions q
        JOIN exams e ON e.id = q.exam_id
        JOIN subjects s ON s.id = e.subject_id
        WHERE q.source_status = 'source_gap' AND {scope_predicate}
        ORDER BY s.name, e.year, q.question_number
        """.format(scope_predicate=scope_predicate),
        scope_parameters,
    ).fetchall()
    expected_gaps = {
        (exam.subject, exam.year, record["question_number"])
        for exam in exams
        for record in exam.records
        if record["source_status"] == "source_gap"
    }
    actual_gaps = {
        (row["name"], row["year"], row["question_number"]) for row in gap_rows
    }
    summary["explicit_source_gaps"] = len(gap_rows)
    if actual_gaps != expected_gaps:
        failures.append(
            f"Source-gap set differs from documented gaps: {sorted(actual_gaps)}."
        )
    if any(row["question_text"] is not None or row["answer"] is not None or row["passage"] is not None for row in gap_rows):
        failures.append("A source-gap row contains question, answer, or passage content.")

    expected_embedded = sum(
        record["source_status"] == "available"
        for exam in exams
        for record in exam.records
    )
    embeddings = connection.execute(
        """
        SELECT qe.question_id, qe.embedding, qe.embedded_text, qe.embedding_model,
               qe.embedding_mode, qe.model_dimensions, qe.content_hash, q.image_path,
               s.name AS subject, e.year, q.question_number, q.question_text, q.choices,
               q.answer, q.explanation, q.passage, q.passage_status, q.instructions,
               q.visuals, q.ocr_text
        FROM question_embeddings qe
        JOIN questions q ON q.id = qe.question_id
        JOIN exams e ON e.id = q.exam_id
        JOIN subjects s ON s.id = e.subject_id
        WHERE qe.embedding_model = %s AND q.source_status = 'available'
          AND {scope_predicate}
        """.format(scope_predicate=scope_predicate),
        (embedding_model, *scope_parameters),
    ).fetchall()
    summary["embedded_records"] = len(embeddings)
    if len(embeddings) == 0 and expected_embedded and not require_embeddings:
        summary["embedding_validation"] = "not_generated"
    elif len(embeddings) != expected_embedded:
        summary["embedding_validation"] = "incomplete"
        failures.append(
            f"Expected {expected_embedded} text embeddings for the selected source records, "
            f"found {len(embeddings)}."
        )
    else:
        summary["embedding_validation"] = "passed"
        summary["embedding_dimensions_valid"] = True
        summary["embedding_hashes_valid"] = True
    for row in embeddings:
        vector_dimensions = connection.execute(
            "SELECT vector_dims(%s::vector) AS dimensions", (row["embedding"],)
        ).fetchone()["dimensions"]
        if row["model_dimensions"] != 1536 or vector_dimensions != 1536:
            summary["embedding_dimensions_valid"] = False
            failures.append(f"Question {row['question_id']}: embedding dimension is not 1536.")
        question = {
            "subject": row["subject"],
            "year": row["year"],
            "question_number": row["question_number"],
            "question_text": row["question_text"],
            "choices": row["choices"],
            "answer": row["answer"],
            "explanation": row["explanation"],
            "passage": row["passage"],
            "passage_status": row["passage_status"],
            "instructions": row["instructions"],
            "visuals": row["visuals"],
            "image_path": row["image_path"],
            "ocr_text": row["ocr_text"],
        }
        expected_text = build_embedding_text(question, row["embedding_mode"])
        image_hash = (
            _read_image_hash(row["image_path"])
            if row["embedding_mode"] == "multimodal"
            else None
        )
        expected_hash = embedding_hash(
            expected_text,
            mode=row["embedding_mode"],
            model=row["embedding_model"],
            image_sha256=image_hash,
        )
        if row["embedded_text"] != expected_text or row["content_hash"] != expected_hash:
            summary["embedding_hashes_valid"] = False
            failures.append(
                f"Question {row['question_id']}: embedding input or content hash mismatch."
            )

    image_embeddings = connection.execute(
        """
        SELECT qie.question_id, qie.embedding, qie.image_path, qie.embedding_model,
               qie.model_dimensions, qie.content_hash, q.image_path AS source_image_path
        FROM question_image_embeddings qie
        JOIN questions q ON q.id = qie.question_id
        JOIN exams e ON e.id = q.exam_id
        JOIN subjects s ON s.id = e.subject_id
        WHERE q.source_status = 'available' AND {scope_predicate}
        """.format(scope_predicate=scope_predicate),
        scope_parameters,
    ).fetchall()
    for row in image_embeddings:
        dimensions = connection.execute(
            "SELECT vector_dims(%s::vector) AS dimensions", (row["embedding"],)
        ).fetchone()["dimensions"]
        if (
            row["model_dimensions"] != 512
            or dimensions != 512
            or row["image_path"] != row["source_image_path"]
        ):
            failures.append(
                f"Question {row['question_id']}: image embedding metadata is inconsistent."
            )
        image_path = Path(row["image_path"])
        if not image_path.is_file() or not _png_is_valid(image_path):
            summary["missing_or_invalid_images"] += 1
            failures.append(f"Question {row['question_id']}: image embedding PNG is invalid.")
        elif _read_image_hash(str(image_path)) != row["content_hash"]:
            failures.append(f"Question {row['question_id']}: image content hash mismatch.")

    provider, _, dimensions, api_base = resolve_embedding_settings()
    api_key = os.environ.get(
        "GEMINI_API_KEY" if provider == "gemini" else "EMBEDDING_API_KEY"
    )
    if semantic_samples and api_key:
        for exam in exams:
            sample = next(
                (
                    record
                    for record in exam.records
                    if record["source_status"] == "available"
                    and record["question_text"]
                    and record["question_text"].strip()
                ),
                None,
            )
            if not sample:
                continue
            text = sample["question_text"]
            query_vector = request_embeddings(
                [text],
                api_key=api_key,
                base_url=api_base,
                model=embedding_model,
                dimensions=dimensions,
                provider=provider,
                task_type="RETRIEVAL_QUERY",
            )[0]
            results = semantic_search(
                connection,
                query_vector,
                subject=exam.subject,
                year=exam.year,
                embedding_model=embedding_model,
                limit=5,
            )
            summary["semantic_sample_searches"] += 1
            if not results:
                failures.append(f"No semantic results for {exam.subject} {exam.year}.")

    return {
        "status": "passed" if not failures else "failed",
        "generated_at": datetime.now(timezone.utc).isoformat(),
        "summary": summary,
        "failures": failures,
    }


def main() -> int:
    _load_env_file()
    parser = argparse.ArgumentParser(description="Validate a completed PostgreSQL exam migration.")
    parser.add_argument("--root", type=Path, default=ROOT)
    parser.add_argument("--subject")
    parser.add_argument("--year", type=int, choices=[2016, 2017, 2018])
    parser.add_argument("--embedding-model")
    parser.add_argument(
        "--require-embeddings",
        action="store_true",
        help="Fail unless all available source questions have text embeddings.",
    )
    parser.add_argument("--semantic-samples", action="store_true")
    parser.add_argument("--report", type=Path, default=Path(__file__).with_name("validation_report.json"))
    args = parser.parse_args()
    try:
        _, configured_model, dimensions, _ = resolve_embedding_settings()
    except ValueError as error:
        print(str(error), file=sys.stderr)
        return 2
    if dimensions != 1536:
        print("This schema requires EMBEDDING_DIMENSIONS=1536.", file=sys.stderr)
        return 2
    embedding_model = args.embedding_model or configured_model
    database_url = os.environ.get("DATABASE_URL")
    if not database_url:
        print("DATABASE_URL is required for database validation.", file=sys.stderr)
        return 2
    try:
        import psycopg
        from psycopg.rows import dict_row
    except ImportError as error:
        raise RuntimeError("Install requirements.txt before database validation.") from error

    try:
        exams, _ = discover_exam_sources(
            args.root, subject_filter=args.subject, year_filter=args.year
        )
        with psycopg.connect(database_url, row_factory=dict_row) as connection:
            report = validate_database(
                connection,
                exams,
                embedding_model=embedding_model,
                semantic_samples=args.semantic_samples,
                require_embeddings=args.require_embeddings,
            )
    except (MigrationInputError, OSError) as error:
        report = {
            "status": "failed",
            "generated_at": datetime.now(timezone.utc).isoformat(),
            "failures": [str(error)],
        }
    args.report.parent.mkdir(parents=True, exist_ok=True)
    args.report.write_text(json.dumps(report, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
    print(json.dumps(report, indent=2, ensure_ascii=False))
    return 0 if report["status"] == "passed" else 1


if __name__ == "__main__":
    raise SystemExit(main())
