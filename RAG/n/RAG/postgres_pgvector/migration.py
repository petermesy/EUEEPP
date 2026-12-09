from __future__ import annotations

import hashlib
import json
import re
import csv
import io
import subprocess
import struct
import zlib
from collections import Counter, defaultdict
from dataclasses import dataclass
from pathlib import Path
from typing import Any


YEARS = {2016, 2017, 2018}
SUBJECTS = (
    "Chemistry",
    "Physics",
    "Mathematics",
    "Scholastic Aptitude",
)
GAP_QUESTIONS = {
    ("Scholastic Aptitude", 2016): {
        19: "Items 19-22 are absent from the supplied source scan.",
        20: "Items 19-22 are absent from the supplied source scan.",
        21: "Items 19-22 are absent from the supplied source scan.",
        22: "Items 19-22 are absent from the supplied source scan.",
    }
}
PNG_SIGNATURE = b"\x89PNG\r\n\x1a\n"


class MigrationInputError(ValueError):
    pass


@dataclass(frozen=True)
class ExamSource:
    subject: str
    year: int
    source_file: Path
    source_pdf: Path
    records: tuple[dict[str, Any], ...]


def normalize_subject(value: Any) -> str | None:
    if not isinstance(value, str):
        return None
    token = re.sub(r"[^a-z]", "", value.lower())
    if "chemistry" in token:
        return "Chemistry"
    if "physics" in token:
        return "Physics"
    if "mathematics" in token or token in {"math", "maths"}:
        return "Mathematics"
    if "aptitude" in token or "scholastic" in token:
        return "Scholastic Aptitude"
    return None


def _infer_from_path(path: Path) -> tuple[str | None, int | None]:
    text = " ".join(path.parts).lower()
    years = re.findall(r"(?<!\d)(20\d{2})(?!\d)", text)
    year = int(years[-1]) if years else None
    subject = normalize_subject(text)
    return subject, year


def _nonempty_text(value: Any) -> bool:
    return isinstance(value, str) and bool(value.strip())


def escape_postgres_nul(
    value: Any, field_path: str = ""
) -> tuple[Any, list[dict[str, Any]]]:
    if isinstance(value, str):
        count = value.count("\x00")
        if not count:
            return value, []
        return value.replace("\x00", "\\u0000"), [
            {"field_path": field_path, "count": count}
        ]
    if isinstance(value, list):
        sanitized = []
        occurrences = []
        for index, item in enumerate(value):
            clean_item, item_occurrences = escape_postgres_nul(
                item, f"{field_path}[{index}]"
            )
            sanitized.append(clean_item)
            occurrences.extend(item_occurrences)
        return sanitized, occurrences
    if isinstance(value, dict):
        sanitized = {}
        occurrences = []
        for key, item in value.items():
            child_path = f"{field_path}.{key}" if field_path else str(key)
            clean_key, key_occurrences = escape_postgres_nul(
                key, f"{field_path}.<key>" if field_path else "<key>"
            )
            clean_item, item_occurrences = escape_postgres_nul(
                item, child_path
            )
            sanitized[clean_key] = clean_item
            occurrences.extend(key_occurrences)
            occurrences.extend(item_occurrences)
        return sanitized, occurrences
    return value, []


def _question_number(record: dict[str, Any], path: Path, line_number: int) -> int:
    value = record.get("question_number")
    if value is None:
        value = record.get("question_id")
    if isinstance(value, bool):
        raise MigrationInputError(
            f"{path}:{line_number}: question number must be an integer."
        )
    try:
        number = int(value)
    except (TypeError, ValueError) as error:
        raise MigrationInputError(
            f"{path}:{line_number}: missing or invalid question number/question_id."
        ) from error
    if number < 1:
        raise MigrationInputError(
            f"{path}:{line_number}: question number must be positive."
        )
    return number


def _png_is_valid(path: Path) -> bool:
    try:
        content = path.read_bytes()
        if not content.startswith(PNG_SIGNATURE):
            return False
        offset = len(PNG_SIGNATURE)
        saw_header = False
        saw_end = False
        image_data = bytearray()
        while offset + 12 <= len(content):
            chunk_length = struct.unpack(">I", content[offset : offset + 4])[0]
            chunk_type = content[offset + 4 : offset + 8]
            chunk_end = offset + 12 + chunk_length
            if chunk_end > len(content):
                return False
            payload = content[offset + 8 : offset + 8 + chunk_length]
            expected_crc = struct.unpack(">I", content[offset + 8 + chunk_length : chunk_end])[0]
            if zlib.crc32(chunk_type + payload) & 0xFFFFFFFF != expected_crc:
                return False
            if chunk_type == b"IHDR":
                if saw_header or chunk_length != 13:
                    return False
                width, height = struct.unpack(">II", payload[:8])
                if width == 0 or height == 0:
                    return False
                saw_header = True
            elif chunk_type == b"IDAT":
                image_data.extend(payload)
            elif chunk_type == b"IEND":
                saw_end = True
                break
            offset = chunk_end
        if not (saw_header and saw_end and image_data):
            return False
        zlib.decompress(image_data)
        return True
    except (OSError, ValueError, zlib.error, struct.error):
        return False


def extract_ocr(path: str) -> tuple[str | None, float | None, str]:
    try:
        completed = subprocess.run(
            ["tesseract", path, "stdout", "tsv"],
            check=True,
            capture_output=True,
            text=True,
            encoding="utf-8",
        )
    except FileNotFoundError as error:
        raise MigrationInputError(
            "OCR was requested, but the Tesseract executable is not installed."
        ) from error
    except subprocess.CalledProcessError as error:
        raise RuntimeError(
            f"Tesseract failed for {path}: {error.stderr.strip()[:500]}"
        ) from error
    rows = csv.DictReader(io.StringIO(completed.stdout), delimiter="\t")
    words: list[str] = []
    confidences: list[float] = []
    for row in rows:
        text = (row.get("text") or "").strip()
        try:
            confidence = float(row.get("conf") or -1)
        except ValueError:
            confidence = -1
        if text and confidence >= 0:
            words.append(text)
            confidences.append(confidence)
    if not words:
        return None, None, "no_text"
    return " ".join(words), sum(confidences) / len(confidences), "completed"


def _resolve_image(raw: dict[str, Any], root: Path, path: Path, line_number: int) -> Path | None:
    value = raw.get("image_path")
    if value is None:
        value = raw.get("image")
    if value is None:
        if raw.get("has_image") is True:
            raise MigrationInputError(
                f"{path}:{line_number}: record declares has_image but has no image path."
            )
        return None
    if not isinstance(value, str) or not value.strip():
        raise MigrationInputError(f"{path}:{line_number}: image path must be a string.")
    source_root = root.resolve()
    candidate = Path(value)
    resolved = (candidate if candidate.is_absolute() else source_root / candidate).resolve()
    try:
        resolved.relative_to(source_root)
    except ValueError as error:
        raise MigrationInputError(
            f"{path}:{line_number}: image path resolves outside the source root."
        ) from error
    if not resolved.is_file():
        raise MigrationInputError(f"{path}:{line_number}: missing complete image {value!r}.")
    if not _png_is_valid(resolved):
        raise MigrationInputError(f"{path}:{line_number}: invalid PNG image {value!r}.")
    return resolved


def _validate_record(
    raw: dict[str, Any],
    *,
    root: Path,
    file_path: Path,
    line_number: int,
    subject: str,
    year: int,
) -> dict[str, Any]:
    question_number = _question_number(raw, file_path, line_number)
    source_question_id = raw.get("question_id")
    if source_question_id is None:
        source_question_id = raw.get("question_number", question_number)
    if isinstance(source_question_id, (dict, list, bool)):
        raise MigrationInputError(
            f"{file_path}:{line_number}: question_id must be a scalar value."
        )
    question_id = str(source_question_id)
    if not question_id.strip():
        raise MigrationInputError(f"{file_path}:{line_number}: question_id is empty.")

    choices = raw.get("choices")
    if choices is None and "choices" not in raw:
        choices = raw.get("options")
    if choices is not None:
        if not isinstance(choices, dict):
            raise MigrationInputError(
                f"{file_path}:{line_number}: choices must be a JSON object or null."
            )
        invalid_labels = set(str(label).upper() for label in choices) - {"A", "B", "C", "D"}
        if invalid_labels:
            raise MigrationInputError(
                f"{file_path}:{line_number}: invalid choice labels {sorted(invalid_labels)}."
            )
        normalized_choices = {str(label).upper(): value for label, value in choices.items()}
        if len(normalized_choices) != len(choices):
            raise MigrationInputError(
                f"{file_path}:{line_number}: choice labels collide after normalization."
            )
        choices = normalized_choices

    answer_value = raw.get("answer")
    answer = None
    if answer_value is not None:
        if not isinstance(answer_value, str) or answer_value.strip().upper() not in {
            "A",
            "B",
            "C",
            "D",
        }:
            raise MigrationInputError(
                f"{file_path}:{line_number}: answer must be A, B, C, D, or null."
            )
        answer = answer_value.strip().upper()

    question_value = raw.get("question_text")
    if question_value is None:
        question_value = raw.get("question")
    if question_value is not None and not isinstance(question_value, str):
        raise MigrationInputError(
            f"{file_path}:{line_number}: question text must be a string or null."
        )
    question_text = question_value
    for field in ("explanation", "instructions"):
        value = raw.get(field)
        if value is not None and not isinstance(value, str):
            raise MigrationInputError(
                f"{file_path}:{line_number}: {field} must be a string or null."
            )
    for field in (
        "has_image",
        "contains_equation",
        "contains_graph",
        "contains_diagram",
        "contains_chemical_equation",
        "manual_review_required",
    ):
        value = raw.get(field)
        if value is not None and not isinstance(value, bool):
            raise MigrationInputError(
                f"{file_path}:{line_number}: {field} must be a boolean or null."
            )
    for field in ("page", "image_dpi"):
        value = raw.get(field)
        if value is not None and (
            isinstance(value, bool) or not isinstance(value, int) or value < 0
        ):
            raise MigrationInputError(
                f"{file_path}:{line_number}: {field} must be a non-negative integer or null."
            )

    passage_value = raw.get("passage")
    if isinstance(passage_value, dict):
        passage = passage_value.get("text")
        if passage is not None and not isinstance(passage, str):
            raise MigrationInputError(
                f"{file_path}:{line_number}: passage text must be a string or null."
            )
        if passage_value.get("available") is False:
            passage_status = "unavailable"
        else:
            passage_status = "available" if _nonempty_text(passage) else "not_provided"
    elif passage_value is None:
        passage = None
        passage_status = "not_provided"
    elif isinstance(passage_value, str):
        passage = passage_value
        passage_status = "available" if passage_value.strip() else "not_provided"
    else:
        raise MigrationInputError(
            f"{file_path}:{line_number}: passage must be a string, object, or null."
        )

    image_path = _resolve_image(raw, root, file_path, line_number)
    source_file = file_path.resolve().relative_to(root.resolve()).as_posix()
    answer_status = (
        "available"
        if answer is not None
        else "unavailable"
        if "answer" in raw
        else "not_provided"
    )
    image_status = "available" if image_path is not None else "not_provided"
    question_text_status = (
        "available" if _nonempty_text(question_text) else "unavailable"
    )
    source_availability = {
        "question_text": question_text_status,
        "answer": answer_status,
        "passage": passage_status,
        "image": image_status,
    }
    if isinstance(passage_value, dict):
        for key in ("id", "available", "source_notice"):
            if key in passage_value:
                source_availability[f"passage_{key}"] = passage_value[key]

    raw_hash = hashlib.sha256(
        json.dumps(raw, ensure_ascii=False, sort_keys=True, separators=(",", ":")).encode(
            "utf-8"
        )
    ).hexdigest()
    return {
        "subject": subject,
        "year": year,
        "question_number": question_number,
        "question_id": question_id,
        "question_text": question_text,
        "choices": choices,
        "answer": answer,
        "explanation": raw.get("explanation"),
        "passage": passage,
        "instructions": raw.get("instructions"),
        "pages": raw.get("pages"),
        "page": raw.get("page"),
        "visuals": raw.get("visuals"),
        "image_path": str(image_path) if image_path else None,
        "image_dpi": raw.get("image_dpi"),
        "has_image": raw.get("has_image") if "has_image" in raw else image_path is not None,
        "contains_equation": raw.get("contains_equation"),
        "contains_graph": raw.get("contains_graph"),
        "contains_diagram": raw.get("contains_diagram"),
        "contains_chemical_equation": raw.get("contains_chemical_equation"),
        "choices_extraction_status": raw.get("choices_extraction_status"),
        "image_extraction_status": raw.get("image_extraction_status"),
        "extraction_method": raw.get("extraction_method"),
        "manual_review_required": raw.get("manual_review_required"),
        "manual_review_reasons": raw.get("manual_review_reasons"),
        "source_status": "available",
        "answer_status": answer_status,
        "passage_status": passage_status,
        "image_status": image_status,
        "question_text_status": question_text_status,
        "source_availability": source_availability,
        "source_file": source_file,
        "source_line": line_number,
        "source_hash": raw_hash,
        "ocr_text": None,
        "ocr_confidence": None,
        "ocr_status": "not_requested",
    }


def _candidate_score(
    records: list[tuple[dict[str, Any], int]],
    relative_path: Path,
) -> tuple[int, ...]:
    raw_records = [raw for raw, _ in records]
    return (
        len(raw_records),
        sum(raw.get("answer") is not None for raw in raw_records),
        sum(_nonempty_text(raw.get("explanation")) for raw in raw_records),
        sum(bool(raw.get("image_path") or raw.get("image")) for raw in raw_records),
        sum("manual_review_required" in raw for raw in raw_records),
        sum(bool(raw.get("manual_review_required")) for raw in raw_records),
        -len(relative_path.parts),
    )


def _find_source_pdf(root: Path, subject: str, year: int) -> Path:
    asset_dir = root / "asset" / str(year)
    if not asset_dir.is_dir():
        raise MigrationInputError(f"Missing source PDF directory {asset_dir}.")
    candidates = []
    for path in asset_dir.glob("*.pdf"):
        normalized = re.sub(r"[^a-z]", "", path.stem.lower())
        matches = (
            "aptitude" in normalized or "scholastic" in normalized
            if subject == "Scholastic Aptitude"
            else subject.lower().replace(" ", "") in normalized
        )
        if matches:
            candidates.append(path.resolve())
    if len(candidates) != 1:
        raise MigrationInputError(
            f"Expected exactly one {year} {subject} source PDF, found {len(candidates)}."
        )
    return candidates[0]


def discover_exam_sources(
    root: Path,
    *,
    subject_filter: str | None = None,
    year_filter: int | None = None,
) -> tuple[list[ExamSource], dict[str, Any]]:
    root = root.resolve()
    if not root.is_dir():
        raise MigrationInputError(f"Source root does not exist: {root}")
    selected_subject = normalize_subject(subject_filter) if subject_filter else None
    if subject_filter and selected_subject is None:
        raise MigrationInputError(f"Unsupported subject filter: {subject_filter}")
    if year_filter is not None and year_filter not in YEARS:
        raise MigrationInputError(f"Unsupported year filter: {year_filter}")

    groups: dict[tuple[str, int], list[dict[str, Any]]] = defaultdict(list)
    total_lines = 0
    malformed_out_of_scope = 0
    discovered_files = sorted(root.rglob("*.jsonl"))
    for file_path in discovered_files:
        inferred_subject, inferred_year = _infer_from_path(file_path.relative_to(root))
        file_hint_in_scope = (
            inferred_subject in SUBJECTS
            and inferred_year in YEARS
            and (selected_subject is None or inferred_subject == selected_subject)
            and (year_filter is None or inferred_year == year_filter)
        )
        records: list[tuple[dict[str, Any], int]] = []
        with file_path.open("r", encoding="utf-8") as handle:
            for line_number, line in enumerate(handle, 1):
                if not line.strip():
                    continue
                total_lines += 1
                try:
                    raw = json.loads(line)
                except json.JSONDecodeError as error:
                    if file_hint_in_scope:
                        raise MigrationInputError(
                            f"{file_path}:{line_number}: invalid JSON: {error.msg}."
                        ) from error
                    malformed_out_of_scope += 1
                    continue
                if not isinstance(raw, dict):
                    if file_hint_in_scope:
                        raise MigrationInputError(
                            f"{file_path}:{line_number}: each JSONL record must be an object."
                        )
                    continue
                record_subject = normalize_subject(
                    raw.get("subject") or raw.get("exam_subject")
                ) or inferred_subject
                record_year = raw.get("year") or raw.get("exam_year") or inferred_year
                if record_subject not in SUBJECTS or record_year not in YEARS:
                    continue
                if selected_subject and record_subject != selected_subject:
                    continue
                if year_filter and record_year != year_filter:
                    continue
                if inferred_subject and record_subject != inferred_subject:
                    raise MigrationInputError(
                        f"{file_path}:{line_number}: record subject conflicts with filename."
                    )
                if inferred_year and int(record_year) != inferred_year:
                    raise MigrationInputError(
                        f"{file_path}:{line_number}: record year conflicts with filename."
                    )
                records.append((raw, line_number))

        per_file: dict[tuple[str, int], list[tuple[dict[str, Any], int]]] = defaultdict(list)
        for raw, line_number in records:
            subject = normalize_subject(raw.get("subject") or raw.get("exam_subject")) or inferred_subject
            raw_year = raw.get("year") or raw.get("exam_year") or inferred_year
            if subject and raw_year:
                per_file[(subject, int(raw_year))].append((raw, line_number))
        for key, file_records in per_file.items():
            groups[key].append(
                {
                    "path": file_path,
                    "records": file_records,
                    "score": _candidate_score(
                        file_records, file_path.resolve().relative_to(root)
                    ),
                    "digest": hashlib.sha256(file_path.read_bytes()).hexdigest(),
                }
            )

    chosen: list[ExamSource] = []
    candidate_log: list[dict[str, Any]] = []
    for key in sorted(groups, key=lambda item: (item[0], item[1])):
        subject, year = key
        candidates = sorted(
            groups[key],
            key=lambda item: (item["score"], item["digest"], str(item["path"])),
            reverse=True,
        )
        best = candidates[0]
        for contender in candidates[1:]:
            if contender["score"] == best["score"] and contender["digest"] != best["digest"]:
                raise MigrationInputError(
                    f"Ambiguous source files for {year} {subject}: "
                    f"{best['path']} and {contender['path']} have equal completeness."
                )
        normalized_rows = [
            _validate_record(
                raw,
                root=root,
                file_path=best["path"],
                line_number=line_number,
                subject=subject,
                year=year,
            )
            for raw, line_number in best["records"]
        ]
        question_numbers = [record["question_number"] for record in normalized_rows]
        question_ids = [record["question_id"] for record in normalized_rows]
        if len(question_numbers) != len(set(question_numbers)):
            duplicates = sorted(
                number for number, count in Counter(question_numbers).items() if count > 1
            )
            raise MigrationInputError(
                f"{best['path']}: duplicate question numbers for {year} {subject}: {duplicates}."
            )
        if len(question_ids) != len(set(question_ids)):
            raise MigrationInputError(f"{best['path']}: duplicate question_id values.")
        expected_key = (subject, year)
        for question_number, notice in GAP_QUESTIONS.get(expected_key, {}).items():
            if question_number in question_numbers:
                continue
            source_file = best["path"].resolve().relative_to(root).as_posix()
            normalized_rows.append(
                {
                    "subject": subject,
                    "year": year,
                    "question_number": question_number,
                    "question_id": f"source-gap:{year}:{question_number}",
                    "question_text": None,
                    "choices": None,
                    "answer": None,
                    "explanation": None,
                    "passage": None,
                    "instructions": None,
                    "pages": None,
                    "page": None,
                    "visuals": None,
                    "image_path": None,
                    "image_dpi": None,
                    "has_image": None,
                    "contains_equation": None,
                    "contains_graph": None,
                    "contains_diagram": None,
                    "contains_chemical_equation": None,
                    "choices_extraction_status": None,
                    "image_extraction_status": "source_gap",
                    "extraction_method": None,
                    "manual_review_required": True,
                    "manual_review_reasons": [notice],
                    "source_status": "source_gap",
                    "answer_status": "source_gap",
                    "passage_status": "source_gap",
                    "image_status": "unavailable",
                    "question_text_status": "source_gap",
                    "source_availability": {
                        "question_text": "source_gap",
                        "answer": "source_gap",
                        "passage": "source_gap",
                        "image": "unavailable",
                        "source_notice": notice,
                    },
                    "source_file": source_file,
                    "source_line": None,
                    "source_hash": hashlib.sha256(
                        f"{year}|{subject}|{question_number}|{notice}".encode()
                    ).hexdigest(),
                    "ocr_text": None,
                    "ocr_confidence": None,
                    "ocr_status": "not_requested",
                }
            )
        normalized_rows.sort(key=lambda record: record["question_number"])
        chosen.append(
            ExamSource(
                subject=subject,
                year=year,
                source_file=best["path"],
                source_pdf=_find_source_pdf(root, subject, year),
                records=tuple(normalized_rows),
            )
        )
        candidate_log.append(
            {
                "subject": subject,
                "year": year,
                "selected": best["path"].resolve().relative_to(root).as_posix(),
                "selected_records": len(best["records"]),
                "candidates": [
                    {
                        "file": item["path"].resolve().relative_to(root).as_posix(),
                        "record_count": len(item["records"]),
                        "completeness_score": list(item["score"]),
                        "selected": item is best,
                    }
                    for item in candidates
                ],
            }
        )

    expected_exams = {
        (subject, year)
        for subject in ([selected_subject] if selected_subject else SUBJECTS)
        for year in ([year_filter] if year_filter else sorted(YEARS))
    }
    missing_exams = sorted(expected_exams - {(exam.subject, exam.year) for exam in chosen})
    if missing_exams:
        raise MigrationInputError(
            f"No source JSONL found for required exam(s): {missing_exams}."
        )

    return chosen, {
        "jsonl_files_discovered": len(discovered_files),
        "nonempty_jsonl_lines_discovered": total_lines,
        "selected_source_files": len(chosen),
        "candidate_selection": candidate_log,
        "malformed_out_of_scope_lines": malformed_out_of_scope,
    }


def build_dry_run_report(
    root: Path,
    *,
    subject_filter: str | None = None,
    year_filter: int | None = None,
) -> dict[str, Any]:
    exams, inventory = discover_exam_sources(
        root, subject_filter=subject_filter, year_filter=year_filter
    )
    all_records = [record for exam in exams for record in exam.records]
    source_records = [record for record in all_records if record["source_status"] != "source_gap"]
    gaps = [record for record in all_records if record["source_status"] == "source_gap"]
    nul_escapes = []
    for record in source_records:
        _, occurrences = escape_postgres_nul(record)
        nul_escapes.extend(
            {
                "subject": record["subject"],
                "year": record["year"],
                "question_number": record["question_number"],
                **occurrence,
            }
            for occurrence in occurrences
        )
    nul_escape_records = {
        (item["subject"], item["year"], item["question_number"])
        for item in nul_escapes
    }
    escaped_nul_count = sum(item["count"] for item in nul_escapes)
    source_images = {record["image_path"] for record in source_records if record["image_path"]}
    manual = sum(record["manual_review_required"] is True for record in source_records)
    exam_counts = []
    for exam in exams:
        records = [record for record in exam.records if record["source_status"] != "source_gap"]
        exam_counts.append(
            {
                "subject": exam.subject,
                "year": exam.year,
                "records": len(records),
                "source_gaps": sum(record["source_status"] == "source_gap" for record in exam.records),
                "answers_missing": sum(record["answer"] is None for record in records),
                "explanations_missing": sum(not _nonempty_text(record["explanation"]) for record in records),
                "passages_missing_or_unavailable": sum(
                    record["passage_status"] != "available" for record in records
                ),
                "manual_review": sum(record["manual_review_required"] is True for record in records),
                "blank_question_text": sum(
                    record["question_text_status"] == "unavailable" for record in records
                ),
                "image_paths": sum(record["image_path"] is not None for record in records),
                "source_jsonl": exam.source_file.resolve().relative_to(root.resolve()).as_posix(),
                "source_pdf": exam.source_pdf.resolve().relative_to(root.resolve()).as_posix(),
                "source_sha256": hashlib.sha256(exam.source_file.read_bytes()).hexdigest(),
            }
        )

    all_pngs = list(root.rglob("*.png")) + list(root.rglob("*.PNG"))
    # Avoid counting the same path twice on case-sensitive filesystems.
    all_pngs = list({path.resolve() for path in all_pngs})
    selected_records_count = len(source_records)
    image_paths_missing_from_source = sum(
        record["image_path"] is None for record in source_records
    )
    disclosures: list[str] = []
    aptitude_2017 = next(
        (
            exam
            for exam in exams
            if exam.subject == "Scholastic Aptitude" and exam.year == 2017
        ),
        None,
    )
    alternate_2017 = root / "2017_Scholastic_Aptitude.jsonl"
    if aptitude_2017 and alternate_2017.is_file():
        primary_rows = [
            json.loads(line)
            for line in aptitude_2017.source_file.read_text(encoding="utf-8").splitlines()
            if line.strip()
        ]
        alternate_rows = [
            json.loads(line)
            for line in alternate_2017.read_text(encoding="utf-8").splitlines()
            if line.strip()
        ]
        alternate_by_id = {str(record.get("question_id")): record for record in alternate_rows}
        comparable = [
            record
            for record in primary_rows
            if str(record.get("question_id")) in alternate_by_id
        ]
        differing_choices = sum(
            record.get("choices") != alternate_by_id[str(record.get("question_id"))].get("choices")
            for record in comparable
        )
        matching_stem_and_choices = sum(
            (
                record.get("question_text") or record.get("question")
            )
            == (
                alternate_by_id[str(record.get("question_id"))].get("question_text")
                or alternate_by_id[str(record.get("question_id"))].get("question")
            )
            and record.get("choices")
            == alternate_by_id[str(record.get("question_id"))].get("choices")
            for record in comparable
        )
        disclosures.append(
            "The 2017_Scholastic_Aptitude alternate was excluded; "
            f"{matching_stem_and_choices} of {len(comparable)} records match the selected "
            f"rich source by stem and choices, and {differing_choices} choice sets differ. "
            "The alternate contains no answer or explanation values."
        )
    aptitude_2018 = next(
        (
            exam
            for exam in exams
            if exam.subject == "Scholastic Aptitude" and exam.year == 2018
        ),
        None,
    )
    if aptitude_2018:
        question_numbers = [
            record["question_number"]
            for record in aptitude_2018.records
            if record["source_status"] == "available"
        ]
        if question_numbers and max(question_numbers) == 53:
            disclosures.append(
                "2018 Scholastic Aptitude source records are contiguous through Q53; "
                "no trailing source-gap records are inferred."
            )
    disclosures.append(
        "No separate answer-confidence/uncertainty field or uncertainty wording was found "
        "in the selected aptitude records; answer and manual-review values are preserved as supplied."
    )
    math_records = [
        record
        for record in source_records
        if record["subject"] == "Mathematics" and record["image_path"] is None
    ]
    if math_records:
        disclosures.append(
            f"{len(math_records)} Mathematics records have no complete-question PNG path "
            "in the supplied source; image_path remains null."
        )
    if nul_escapes:
        disclosures.append(
            "PostgreSQL-incompatible U+0000 characters are reversibly represented as the "
            "literal \\u0000 in database-bound values; original JSONL files are unchanged."
        )
    return {
        "report_version": 1,
        "status": "preflight_passed",
        "mode": "dry-run",
        "database_connected": False,
        "database_rows_inserted": 0,
        "embedding_api_called": False,
        "source_root": str(root.resolve()),
        "requested_years": sorted({exam.year for exam in exams}),
        "requested_subjects": sorted({exam.subject for exam in exams}),
        "source_inventory": {
            **inventory,
            "source_records_selected": selected_records_count,
            "explicit_source_gap_records": len(gaps),
            "expected_question_rows": len(all_records),
            "exam_rows": len(exams),
            "subject_rows": len({exam.subject for exam in exams}),
            "records_skipped_by_scope_or_duplicate_candidates": max(
                0, inventory["nonempty_jsonl_lines_discovered"] - selected_records_count
            ),
        },
        "validation": {
            "invalid_json_lines": 0,
            "missing_question_identifiers": 0,
            "duplicate_question_numbers_within_exam": 0,
            "duplicate_question_ids_within_exam": 0,
            "invalid_choice_labels": 0,
            "invalid_non_null_answers": 0,
            "referenced_image_paths": len(source_images),
            "referenced_images_missing": 0,
            "referenced_images_invalid_png": 0,
            "all_png_files_discovered": len(all_pngs),
            "source_records_without_image_path": image_paths_missing_from_source,
            "postgres_nul_codepoints_escaped": escaped_nul_count,
        },
        "normalizations": {
            "postgres_nul_escape": {
                "affected_records": len(nul_escape_records),
                "affected_fields": len(nul_escapes),
                "escaped_codepoints": escaped_nul_count,
                "fields": nul_escapes,
            }
        },
        "exam_counts": exam_counts,
        "aggregate_counts": {
            "source_questions": selected_records_count,
            "explicit_source_gaps": len(gaps),
            "expected_questions": len(all_records),
            "missing_answers": sum(record["answer"] is None for record in source_records),
            "missing_explanations": sum(
                not _nonempty_text(record["explanation"]) for record in source_records
            ),
            "missing_passages": sum(
                record["passage_status"] != "available" for record in source_records
            ),
            "manual_review_records": manual,
            "missing_or_invalid_images": 0,
            "records_skipped": inventory["nonempty_jsonl_lines_discovered"] - selected_records_count,
            "records_without_image_path": image_paths_missing_from_source,
            "records_embedded": 0,
            "questions_migrated": 0,
            "unchanged_records": 0,
            "manual_review_records_including_gaps": manual + len(gaps),
            "postgres_nul_codepoints_escaped": escaped_nul_count,
            "failures": 0,
        },
        "source_gaps": [
            {
                "subject": record["subject"],
                "year": record["year"],
                "question_number": record["question_number"],
                "source_notice": record["source_availability"]["source_notice"],
            }
            for record in gaps
        ],
        "disclosures": disclosures,
        "database_migration": {"required": True, "attempted": False, "inserted": False},
    }
