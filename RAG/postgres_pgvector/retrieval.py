from __future__ import annotations

import math
from typing import Any, Iterable

from embed import IMAGE_DIMENSIONS, _vector_literal
from migration import normalize_subject


QUESTION_SELECT = """
    SELECT q.id AS id,
           s.name AS subject,
           e.year AS year,
           e.title AS exam_title,
           q.question_number AS question_number,
           q.question_id AS question_id,
           q.question_text AS question_text,
           q.choices AS choices,
           q.answer AS answer,
           q.answer_status AS answer_status,
           q.explanation AS explanation,
           q.passage AS passage,
           q.passage_status AS passage_status,
           q.instructions AS instructions,
           q.pages AS pages,
           q.page AS page,
           q.visuals AS visuals,
           q.image_path AS image_path,
           q.image_status AS image_status,
           q.contains_equation AS contains_equation,
           q.contains_graph AS contains_graph,
           q.contains_diagram AS contains_diagram,
           q.contains_chemical_equation AS contains_chemical_equation,
           q.manual_review_required AS manual_review_required,
           q.manual_review_reasons AS manual_review_reasons
    FROM questions q
    JOIN exams e ON e.id = q.exam_id
    JOIN subjects s ON s.id = e.subject_id
"""

VISUAL_PREDICATE = """
    (
        q.has_image IS TRUE
        OR q.contains_equation IS TRUE
        OR q.contains_graph IS TRUE
        OR q.contains_diagram IS TRUE
        OR q.contains_chemical_equation IS TRUE
        OR (q.visuals IS NOT NULL AND q.visuals NOT IN ('[]'::jsonb, '{}'::jsonb))
    )
"""


def _validate_limit(limit: int) -> None:
    if limit < 1 or limit > 100:
        raise ValueError("limit must be between 1 and 100.")


def _filters(
    *,
    subject: str | None,
    year: int | None,
    visual_content: bool | None,
    manual_review_required: bool | None,
    answer_available: bool | None,
) -> tuple[list[str], list[Any]]:
    conditions = ["q.source_status = 'available'"]
    parameters: list[Any] = []
    normalized_subject = normalize_subject(subject) if subject else None
    if subject and normalized_subject is None:
        raise ValueError(f"Unsupported subject filter: {subject}")
    if normalized_subject:
        conditions.append("s.name = %s")
        parameters.append(normalized_subject)
    if year is not None:
        conditions.append("e.year = %s")
        parameters.append(year)
    if visual_content is not None:
        conditions.append(f"{VISUAL_PREDICATE} = %s")
        parameters.append(visual_content)
    if manual_review_required is not None:
        conditions.append("q.manual_review_required = %s")
        parameters.append(manual_review_required)
    if answer_available is not None:
        conditions.append(
            "q.answer_status = 'available'"
            if answer_available
            else "q.answer_status <> 'available'"
        )
    return conditions, parameters


def _rows(connection: Any, query: str, parameters: list[Any]) -> list[dict[str, Any]]:
    cursor = connection.execute(query, parameters)
    names = [column.name for column in cursor.description]
    rows = cursor.fetchall()
    return [row if isinstance(row, dict) else dict(zip(names, row)) for row in rows]


def _filtered_query(
    *,
    subject: str | None,
    year: int | None,
    visual_content: bool | None,
    manual_review_required: bool | None,
    answer_available: bool | None,
) -> tuple[list[str], list[Any]]:
    return _filters(
        subject=subject,
        year=year,
        visual_content=visual_content,
        manual_review_required=manual_review_required,
        answer_available=answer_available,
    )


def semantic_search(
    connection: Any,
    query_vector: Iterable[float],
    *,
    subject: str | None = None,
    year: int | None = None,
    visual_content: bool | None = None,
    manual_review_required: bool | None = None,
    answer_available: bool | None = None,
    embedding_model: str | None = None,
    embedding_mode: str | None = None,
    limit: int = 10,
) -> list[dict[str, Any]]:
    _validate_limit(limit)
    vector = list(query_vector)
    if len(vector) != 1536 or any(not math.isfinite(float(value)) for value in vector):
        raise ValueError("Text query vectors must contain 1536 finite values.")
    conditions, parameters = _filtered_query(
        subject=subject,
        year=year,
        visual_content=visual_content,
        manual_review_required=manual_review_required,
        answer_available=answer_available,
    )
    conditions.append("qe.embedding_model = %s")
    parameters.append(embedding_model or "text-embedding-3-small")
    if embedding_mode is not None:
        conditions.append("qe.embedding_mode = %s")
        parameters.append(embedding_mode)
    parameters.extend([_vector_literal(vector), limit])
    return _rows(
        connection,
        QUESTION_SELECT
        + """
        JOIN question_embeddings qe ON qe.question_id = q.id
        WHERE """
        + " AND ".join(conditions)
        + """
        ORDER BY qe.embedding <=> %s::vector
        LIMIT %s
        """,
        parameters,
    )


def keyword_search(
    connection: Any,
    query: str,
    *,
    subject: str | None = None,
    year: int | None = None,
    visual_content: bool | None = None,
    manual_review_required: bool | None = None,
    answer_available: bool | None = None,
    limit: int = 10,
) -> list[dict[str, Any]]:
    _validate_limit(limit)
    if not query.strip():
        raise ValueError("Keyword query must not be empty.")
    conditions, parameters = _filtered_query(
        subject=subject,
        year=year,
        visual_content=visual_content,
        manual_review_required=manual_review_required,
        answer_available=answer_available,
    )
    conditions.append(
        """
        to_tsvector('english', coalesce(q.question_text, '') || ' ' ||
                    coalesce(q.explanation, '') || ' ' ||
                    coalesce(q.passage, ''))
        @@ websearch_to_tsquery('english', %s)
        """
    )
    parameters.extend([query, query, limit])
    return _rows(
        connection,
        QUESTION_SELECT
        + " WHERE "
        + " AND ".join(conditions)
        + """
        ORDER BY ts_rank(
            to_tsvector('english', coalesce(q.question_text, '') || ' ' ||
                        coalesce(q.explanation, '') || ' ' ||
                        coalesce(q.passage, '')),
            websearch_to_tsquery('english', %s)
        ) DESC, e.year DESC, q.question_number ASC
        LIMIT %s
        """,
        parameters,
    )


def semantic_image_search(
    connection: Any,
    query_vector: Iterable[float],
    *,
    subject: str | None = None,
    year: int | None = None,
    manual_review_required: bool | None = None,
    answer_available: bool | None = None,
    embedding_model: str = "openai/clip-vit-base-patch32",
    limit: int = 10,
) -> list[dict[str, Any]]:
    _validate_limit(limit)
    vector = list(query_vector)
    if len(vector) != IMAGE_DIMENSIONS or any(
        not math.isfinite(float(value)) for value in vector
    ):
        raise ValueError(
            f"Image-text query vectors must contain {IMAGE_DIMENSIONS} finite values."
        )
    conditions, parameters = _filtered_query(
        subject=subject,
        year=year,
        visual_content=True,
        manual_review_required=manual_review_required,
        answer_available=answer_available,
    )
    conditions.extend(["q.image_path IS NOT NULL", "qie.embedding_model = %s"])
    parameters.append(embedding_model)
    parameters.extend([_vector_literal(vector), limit])
    return _rows(
        connection,
        QUESTION_SELECT
        + """
        JOIN question_image_embeddings qie ON qie.question_id = q.id
        WHERE """
        + " AND ".join(conditions)
        + """
        ORDER BY qie.embedding <=> %s::vector
        LIMIT %s
        """,
        parameters,
    )


def hybrid_search(
    connection: Any,
    query: str,
    query_vector: Iterable[float],
    *,
    subject: str | None = None,
    year: int | None = None,
    visual_content: bool | None = None,
    manual_review_required: bool | None = None,
    answer_available: bool | None = None,
    embedding_model: str | None = None,
    embedding_mode: str | None = None,
    limit: int = 10,
    rrf_constant: int = 60,
) -> list[dict[str, Any]]:
    _validate_limit(limit)
    if rrf_constant < 1:
        raise ValueError("rrf_constant must be positive.")
    semantic = semantic_search(
        connection,
        query_vector,
        subject=subject,
        year=year,
        visual_content=visual_content,
        manual_review_required=manual_review_required,
        answer_available=answer_available,
        embedding_model=embedding_model,
        embedding_mode=embedding_mode,
        limit=limit,
    )
    keyword = keyword_search(
        connection,
        query,
        subject=subject,
        year=year,
        visual_content=visual_content,
        manual_review_required=manual_review_required,
        answer_available=answer_available,
        limit=limit,
    )
    merged: dict[int, dict[str, Any]] = {}
    for ranking in (semantic, keyword):
        for rank, record in enumerate(ranking, 1):
            item = merged.setdefault(record["id"], {**record, "hybrid_score": 0.0})
            item["hybrid_score"] += 1.0 / (rrf_constant + rank)
    return sorted(
        merged.values(),
        key=lambda item: (-item["hybrid_score"], item["subject"], item["year"], item["question_number"]),
    )[:limit]
