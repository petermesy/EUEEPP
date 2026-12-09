#!/usr/bin/env python3
from __future__ import annotations

import argparse
import json
import os
import sys
from datetime import datetime, timezone
from pathlib import Path
from typing import Any, Callable

from migration import (
    ExamSource,
    MigrationInputError,
    build_dry_run_report,
    discover_exam_sources,
    escape_postgres_nul,
    extract_ocr,
)


ROOT = Path(__file__).resolve().parents[1]
BATCH_SIZE = 50
QUESTION_COLUMNS = (
    "exam_id",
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
)
JSON_COLUMNS = {
    "choices",
    "pages",
    "visuals",
    "manual_review_reasons",
    "source_availability",
}


def _load_env_file() -> None:
    env_file = Path(__file__).with_name(".env")
    if not env_file.is_file():
        return
    for line in env_file.read_text(encoding="utf-8").splitlines():
        stripped = line.strip()
        if not stripped or stripped.startswith("#") or "=" not in stripped:
            continue
        key, value = stripped.split("=", 1)
        key = key.strip()
        value = value.strip().strip("\"'")
        os.environ.setdefault(key, value)


def _question_values(exam_id: int, record: dict[str, Any]) -> tuple[Any, ...]:
    values = {"exam_id": exam_id, **record}
    return tuple(
        escape_postgres_nul(values[column], column)[0]
        for column in QUESTION_COLUMNS
    )


def apply_sources(
    exams: list[ExamSource],
    *,
    database_url: str,
    resume: bool,
    on_connected: Callable[[], None] | None = None,
) -> dict[str, int]:
    try:
        import psycopg
        from psycopg.types.json import Jsonb
    except ImportError as error:
        raise RuntimeError(
            "psycopg is required for --apply. Install requirements.txt first."
        ) from error

    schema = Path(__file__).with_name("001_schema.sql").read_text(encoding="utf-8")
    result = {
        "subjects_migrated": 0,
        "exams_migrated": 0,
        "questions_migrated": 0,
        "records_skipped": 0,
        "unchanged_records": 0,
        "orphaned_records": 0,
        "embedded_records": 0,
        "active_question_rows": 0,
    }
    staged_logs: list[tuple[str, int, str]] = []

    try:
        with psycopg.connect(database_url) as connection:
            if on_connected:
                on_connected()
            with connection.transaction():
                connection.execute(schema)
                subjects = sorted({exam.subject for exam in exams})
                subject_ids: dict[str, int] = {}
                for subject in subjects:
                    row = connection.execute(
                        """
                        INSERT INTO subjects (name) VALUES (%s)
                        ON CONFLICT (name) DO UPDATE SET name = EXCLUDED.name
                        RETURNING id
                        """,
                        (subject,),
                    ).fetchone()
                    subject_ids[subject] = row[0]
                    result["subjects_migrated"] += 1

                exam_ids: dict[tuple[str, int], int] = {}
                for exam in exams:
                    title = f"{exam.year} {exam.subject} Entrance Examination"
                    row = connection.execute(
                        """
                        INSERT INTO exams (subject_id, year, title, source_pdf)
                        VALUES (%s, %s, %s, %s)
                        ON CONFLICT (subject_id, year) DO UPDATE
                        SET title = EXCLUDED.title, source_pdf = EXCLUDED.source_pdf
                        RETURNING id
                        """,
                        (
                            subject_ids[exam.subject],
                            exam.year,
                            title,
                            str(exam.source_pdf.resolve()),
                        ),
                    ).fetchone()
                    exam_ids[(exam.subject, exam.year)] = row[0]
                    result["exams_migrated"] += 1

                names = ", ".join(QUESTION_COLUMNS)
                placeholders = ", ".join(["%s"] * len(QUESTION_COLUMNS))
                updates = ", ".join(
                    f"{column} = EXCLUDED.{column}"
                    for column in QUESTION_COLUMNS
                    if column not in {"exam_id", "question_number"}
                )
                insert_sql = f"""
                    INSERT INTO questions ({names})
                    VALUES ({placeholders})
                    ON CONFLICT (exam_id, question_number) DO UPDATE
                    SET {updates}, updated_at = NOW()
                    {"WHERE questions.source_hash IS DISTINCT FROM EXCLUDED.source_hash" if resume else ""}
                """

                for exam in exams:
                    exam_id = exam_ids[(exam.subject, exam.year)]
                    existing = {}
                    if resume:
                        existing = {
                            row[0]: row[1]
                            for row in connection.execute(
                                "SELECT question_number, source_hash FROM questions WHERE exam_id = %s",
                                (exam_id,),
                            ).fetchall()
                        }
                    pending = []
                    selected_numbers = []
                    for record in exam.records:
                        selected_numbers.append(record["question_number"])
                        if resume and existing.get(record["question_number"]) == record["source_hash"]:
                            result["unchanged_records"] += 1
                            print(
                                f"unchanged {exam.subject} {exam.year} "
                                f"Q{record['question_number']}"
                            )
                            continue
                        pending.append((record, _question_values(exam_id, record)))

                    with connection.cursor() as cursor:
                        for start in range(0, len(pending), BATCH_SIZE):
                            batch = pending[start : start + BATCH_SIZE]
                            parameter_rows = [
                                tuple(
                                    Jsonb(value)
                                    if column in JSON_COLUMNS and value is not None
                                    else value
                                    for column, value in zip(QUESTION_COLUMNS, values)
                                )
                                for _, values in batch
                            ]
                            try:
                                cursor.executemany(insert_sql, parameter_rows)
                            except Exception as error:
                                for record, _ in batch:
                                    print(
                                        f"failed {exam.subject} {exam.year} "
                                        f"Q{record['question_number']}: {error}",
                                        file=sys.stderr,
                                    )
                                raise
                            for record, _ in batch:
                                result["questions_migrated"] += 1
                                staged_logs.append(
                                    (exam.subject, exam.year, str(record["question_number"]))
                                )

                    orphaned = connection.execute(
                        """
                        UPDATE questions
                        SET source_status = 'orphaned', updated_at = NOW()
                        WHERE exam_id = %s
                          AND question_number <> ALL(%s)
                          AND source_status <> 'orphaned'
                        """,
                        (exam_id, selected_numbers),
                    ).rowcount
                    result["orphaned_records"] += max(orphaned, 0)

                    active_count = connection.execute(
                        """
                        SELECT COUNT(*) FROM questions
                        WHERE exam_id = %s AND source_status <> 'orphaned'
                        """,
                        (exam_id,),
                    ).fetchone()[0]
                    if active_count != len(exam.records):
                        raise RuntimeError(
                            f"Post-import count mismatch for {exam.subject} {exam.year}: "
                            f"expected {len(exam.records)}, found {active_count}."
                        )
                    result["active_question_rows"] += active_count

                result["embedded_records"] = connection.execute(
                    "SELECT COUNT(DISTINCT question_id) FROM question_embeddings"
                ).fetchone()[0]
    except Exception as error:
        for subject, year, question_number in staged_logs:
            print(
                f"failed {subject} {year} Q{question_number}: transaction rolled back: {error}",
                file=sys.stderr,
            )
        raise
    for subject, year, question_number in staged_logs:
        print(f"migrated {subject} {year} Q{question_number}")
    return result


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description="Validate and migrate RAG JSONL exams to PostgreSQL/pgvector."
    )
    parser.add_argument("--root", type=Path, default=ROOT)
    parser.add_argument("--dry-run", action="store_true", help="Validate and report only (default).")
    parser.add_argument("--apply", action="store_true", help="Apply the schema and import records.")
    parser.add_argument("--subject", help="Limit to one requested subject.")
    parser.add_argument("--year", type=int, choices=sorted({2016, 2017, 2018}))
    parser.add_argument("--resume", action="store_true", help="Skip unchanged question source hashes.")
    parser.add_argument(
        "--ocr",
        action="store_true",
        help="Run optional Tesseract OCR and save text/confidence as a supplement.",
    )
    parser.add_argument(
        "--report",
        type=Path,
        default=Path(__file__).with_name("dry_run_report.json"),
        help="Path for the JSON migration report.",
    )
    return parser.parse_args()


def main() -> int:
    _load_env_file()
    args = parse_args()
    if args.apply and args.dry_run:
        print("Choose either --apply or --dry-run, not both.", file=sys.stderr)
        return 2
    if args.resume and not args.apply:
        print("--resume requires --apply.", file=sys.stderr)
        return 2
    if args.ocr and not args.apply:
        print("--ocr requires --apply; dry-run never reads or transforms image content.", file=sys.stderr)
        return 2

    try:
        exams, _ = discover_exam_sources(
            args.root, subject_filter=args.subject, year_filter=args.year
        )
        report = build_dry_run_report(
            args.root, subject_filter=args.subject, year_filter=args.year
        )
    except (MigrationInputError, OSError) as error:
        report = {
            "report_version": 1,
            "status": "preflight_failed",
            "mode": "dry-run" if not args.apply else "apply",
            "database_connected": False,
            "database_rows_inserted": 0,
            "embedding_api_called": False,
            "failures": [str(error)],
        }
        args.report.parent.mkdir(parents=True, exist_ok=True)
        args.report.write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")
        print(json.dumps(report, indent=2))
        return 1

    report["mode"] = "apply" if args.apply else "dry-run"
    if args.ocr:
        ocr_failures = []
        ocr_completed = 0
        try:
            for exam in exams:
                for record in exam.records:
                    image_path = record["image_path"]
                    if not image_path:
                        continue
                    try:
                        text, confidence, status = extract_ocr(image_path)
                    except RuntimeError as error:
                        record["ocr_status"] = "failed"
                        ocr_failures.append(
                            {
                                "subject": exam.subject,
                                "year": exam.year,
                                "question_number": record["question_number"],
                                "error": str(error),
                            }
                        )
                        print(
                            f"OCR failed {exam.subject} {exam.year} "
                            f"Q{record['question_number']}: {error}",
                            file=sys.stderr,
                        )
                        continue
                    record["ocr_text"] = text
                    record["ocr_confidence"] = confidence
                    record["ocr_status"] = status
                    ocr_completed += status == "completed"
                    print(
                        f"OCR {status} {exam.subject} {exam.year} "
                        f"Q{record['question_number']}"
                    )
        except MigrationInputError as error:
            report["status"] = "preflight_failed"
            report.setdefault("failures", []).append(str(error))
            args.report.parent.mkdir(parents=True, exist_ok=True)
            args.report.write_text(
                json.dumps(report, indent=2, ensure_ascii=False) + "\n",
                encoding="utf-8",
            )
            print(json.dumps(report, indent=2, ensure_ascii=False))
            return 1
        report["ocr"] = {
            "requested": True,
            "completed": ocr_completed,
            "failed": len(ocr_failures),
            "failures": ocr_failures,
            "original_images_preserved": True,
        }

    if args.apply:
        database_url = os.environ.get("DATABASE_URL")
        if not database_url:
            report["status"] = "apply_blocked"
            report["failures"] = ["DATABASE_URL is required for --apply."]
            args.report.parent.mkdir(parents=True, exist_ok=True)
            args.report.write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")
            print(json.dumps(report, indent=2))
            return 2
        try:
            applied = apply_sources(
                exams,
                database_url=database_url,
                resume=args.resume,
                on_connected=lambda: report.update(
                    database_connected=True,
                    database_migration={
                        "required": True,
                        "attempted": True,
                        "inserted": False,
                    },
                ),
            )
            report["status"] = "migration_applied"
            report["mode"] = "apply"
            report["database_connected"] = True
            report["database_rows_inserted"] = applied["questions_migrated"]
            report["database_question_rows"] = applied["active_question_rows"]
            report["database_migration"] = {"required": True, "attempted": True, "inserted": True}
            report["migration_result"] = applied
            report["aggregate_counts"].update(
                {
                    "questions_migrated": applied["questions_migrated"],
                    "records_embedded": applied["embedded_records"],
                    "unchanged_records": applied["unchanged_records"],
                    "failures": 0,
                }
            )
        except Exception as error:
            report["status"] = "migration_failed"
            report["mode"] = "apply"
            report.setdefault("failures", []).append(str(error))
            report["aggregate_counts"]["failures"] = 1
            args.report.parent.mkdir(parents=True, exist_ok=True)
            args.report.write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")
            raise

    args.report.parent.mkdir(parents=True, exist_ok=True)
    report["generated_at"] = datetime.now(timezone.utc).isoformat()
    args.report.write_text(json.dumps(report, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
    print(json.dumps(report, indent=2, ensure_ascii=False))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
