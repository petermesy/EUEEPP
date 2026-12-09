#!/usr/bin/env python3
from __future__ import annotations

import argparse
import hashlib
import json
import math
import os
import random
import sys
import time
import urllib.error
import urllib.request
from pathlib import Path
from typing import Any, Iterable

from migration import normalize_subject

BATCH_SIZE = 50
DEFAULT_TEXT_MODEL = "text-embedding-3-small"
DEFAULT_GEMINI_MODEL = "gemini-embedding-001"
DEFAULT_TEXT_DIMENSIONS = 1536
DEFAULT_GEMINI_API_BASE = "https://generativelanguage.googleapis.com/v1beta"
DEFAULT_IMAGE_MODEL = "openai/clip-vit-base-patch32"
IMAGE_DIMENSIONS = 512
MODES = {"text-only", "search", "multimodal"}
EMBEDDING_PROVIDERS = {"gemini", "openai"}


def resolve_embedding_settings() -> tuple[str, str, int, str]:
    provider = os.environ.get("EMBEDDING_PROVIDER", "").strip()
    if not provider:
        provider = (
            "gemini"
            if os.environ.get("GEMINI_API_KEY") and not os.environ.get("EMBEDDING_API_KEY")
            else "openai"
        )
    provider = provider.lower()
    if provider not in EMBEDDING_PROVIDERS:
        raise ValueError(f"Unsupported embedding provider: {provider}")
    default_model = (
        DEFAULT_GEMINI_MODEL if provider == "gemini" else DEFAULT_TEXT_MODEL
    )
    model = os.environ.get("EMBEDDING_MODEL", "").strip() or default_model
    dimensions = int(
        os.environ.get("EMBEDDING_DIMENSIONS", str(DEFAULT_TEXT_DIMENSIONS))
    )
    base_url = (
        os.environ.get("GEMINI_API_BASE", DEFAULT_GEMINI_API_BASE)
        if provider == "gemini"
        else os.environ.get("EMBEDDING_API_BASE", "https://api.openai.com/v1")
    )
    return provider, model, dimensions, base_url


def _load_env_file() -> None:
    env_file = Path(__file__).with_name(".env")
    if not env_file.is_file():
        return
    for line in env_file.read_text(encoding="utf-8").splitlines():
        stripped = line.strip()
        if not stripped or stripped.startswith("#") or "=" not in stripped:
            continue
        key, value = stripped.split("=", 1)
        os.environ.setdefault(key.strip(), value.strip().strip("\"'"))


def _present(value: Any) -> bool:
    return isinstance(value, str) and bool(value.strip())


def _visual_descriptions(value: Any) -> list[str]:
    descriptions: list[str] = []
    ignored = {"data", "base64", "encoding", "image_bytes", "bytes"}

    def walk(item: Any, label: str = "") -> None:
        if isinstance(item, dict):
            for key, nested in sorted(item.items(), key=lambda pair: str(pair[0])):
                if str(key).lower() in ignored:
                    continue
                walk(nested, str(key))
        elif isinstance(item, list):
            for nested in item:
                walk(nested, label)
        elif isinstance(item, str) and item.strip():
            descriptions.append(f"{label}: {item.strip()}" if label else item.strip())

    walk(value)
    return descriptions


def build_embedding_text(question: dict[str, Any], mode: str) -> str:
    if mode not in MODES:
        raise ValueError(f"Embedding mode must be one of {sorted(MODES)}.")
    lines = [
        f"SUBJECT: {question['subject']}",
        f"YEAR: {question['year']}",
        f"QUESTION NUMBER: {question['question_number']}",
    ]
    if _present(question.get("instructions")):
        lines.append(f"INSTRUCTIONS: {question['instructions'].strip()}")
    else:
        lines.append("INSTRUCTIONS: [INSTRUCTIONS UNAVAILABLE]")

    passage = question.get("passage")
    if _present(passage):
        lines.append(f"PASSAGE: {passage.strip()}")
    elif question.get("passage_status") == "unavailable":
        lines.append("PASSAGE: [PASSAGE UNAVAILABLE IN SOURCE]")
    else:
        lines.append("PASSAGE: [NO PASSAGE PROVIDED]")

    stem = question.get("question_text")
    lines.append(
        f"QUESTION: {stem.strip()}"
        if _present(stem)
        else "QUESTION: [QUESTION TEXT UNAVAILABLE IN SOURCE]"
    )
    choices = question.get("choices")
    if not isinstance(choices, dict):
        choices = {}
    for label in "ABCD":
        choice = choices.get(label)
        lines.append(
            f"CHOICE {label}: {choice.strip()}"
            if _present(choice)
            else f"CHOICE {label}: [CHOICE {label} UNAVAILABLE IN SOURCE]"
        )

    for description in _visual_descriptions(question.get("visuals")):
        lines.append(f"VISUAL: {description}")
    if not _visual_descriptions(question.get("visuals")):
        lines.append("VISUALS: [NO VISUAL DESCRIPTION PROVIDED]")
    image_path = question.get("image_path")
    lines.append(
        f"COMPLETE QUESTION IMAGE: {image_path}"
        if _present(image_path)
        else "COMPLETE QUESTION IMAGE: [IMAGE UNAVAILABLE IN SOURCE]"
    )

    if mode != "search":
        answer = question.get("answer")
        lines.append(
            f"ANSWER: {answer}"
            if answer in {"A", "B", "C", "D"}
            else "ANSWER: [ANSWER UNAVAILABLE IN SOURCE]"
        )
        explanation = question.get("explanation")
        lines.append(
            f"EXPLANATION: {explanation.strip()}"
            if _present(explanation)
            else "EXPLANATION: [EXPLANATION UNAVAILABLE IN SOURCE]"
        )
    if _present(question.get("ocr_text")):
        lines.append(f"OCR SUPPLEMENT (not source text): {question['ocr_text'].strip()}")
    return "\n".join(lines)


def embedding_hash(
    text: str,
    *,
    mode: str,
    model: str,
    image_sha256: str | None = None,
) -> str:
    digest = hashlib.sha256()
    digest.update(f"mode={mode}\nmodel={model}\n".encode("utf-8"))
    digest.update(text.encode("utf-8"))
    if mode == "multimodal":
        digest.update(f"\nimage_sha256={image_sha256 or '[IMAGE UNAVAILABLE]'}".encode("utf-8"))
    return digest.hexdigest()


def _read_image_hash(path: str | None) -> str | None:
    if not path:
        return None
    digest = hashlib.sha256()
    with Path(path).open("rb") as image_file:
        for chunk in iter(lambda: image_file.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def _vector_literal(vector: Iterable[float]) -> str:
    values = list(vector)
    if not values or not all(math.isfinite(float(value)) for value in values):
        raise ValueError("Embedding vectors must contain finite values.")
    return "[" + ",".join(format(float(value), ".9g") for value in values) + "]"


def request_embeddings(
    texts: list[str],
    *,
    api_key: str,
    base_url: str,
    model: str,
    dimensions: int,
    provider: str = "openai",
    task_type: str = "RETRIEVAL_DOCUMENT",
    retries: int = 6,
) -> list[list[float]]:
    if not texts:
        return []
    if provider not in EMBEDDING_PROVIDERS:
        raise ValueError(f"Unsupported embedding provider: {provider}")
    if provider == "gemini":
        if task_type not in {"RETRIEVAL_DOCUMENT", "RETRIEVAL_QUERY"}:
            raise ValueError(f"Unsupported Gemini embedding task type: {task_type}")
        model_id = model.removeprefix("models/")
        endpoint = f"{base_url.rstrip('/')}/models/{model_id}:batchEmbedContents"
        payload_value = {
            "requests": [
                {
                    "model": f"models/{model_id}",
                    "content": {"parts": [{"text": text}]},
                    "taskType": task_type,
                    "outputDimensionality": dimensions,
                }
                for text in texts
            ]
        }
        headers = {
            "x-goog-api-key": api_key,
            "Content-Type": "application/json",
        }
    else:
        endpoint = f"{base_url.rstrip('/')}/embeddings"
        payload_value = {
            "model": model,
            "input": texts,
            "dimensions": dimensions,
        }
        headers = {
            "Authorization": f"Bearer {api_key}",
            "Content-Type": "application/json",
        }
    payload = json.dumps(payload_value).encode("utf-8")
    last_error: Exception | None = None
    for attempt in range(retries + 1):
        try:
            request = urllib.request.Request(
                endpoint,
                data=payload,
                headers=headers,
                method="POST",
            )
            with urllib.request.urlopen(request, timeout=90) as response:
                decoded = json.loads(response.read().decode("utf-8"))
            if provider == "gemini":
                vectors = [item["values"] for item in decoded["embeddings"]]
            else:
                items = sorted(decoded["data"], key=lambda item: item["index"])
                vectors = [item["embedding"] for item in items]
            if len(vectors) != len(texts):
                raise ValueError("Embedding API returned a different number of vectors.")
            if any(len(vector) != dimensions for vector in vectors):
                raise ValueError(
                    f"Embedding API dimensions must be {dimensions} for every record."
                )
            if any(
                not isinstance(value, (int, float)) or not math.isfinite(value)
                for vector in vectors
                for value in vector
            ):
                raise ValueError("Embedding API returned non-finite vector values.")
            return vectors
        except urllib.error.HTTPError as error:
            body = error.read().decode("utf-8", errors="replace")
            last_error = RuntimeError(f"Embedding API HTTP {error.code}: {body[:500]}")
            if error.code not in {408, 429, 500, 502, 503, 504}:
                raise last_error from error
        except (urllib.error.URLError, TimeoutError, ConnectionError) as error:
            last_error = error
        if attempt < retries:
            delay = min(60.0, 2**attempt) + random.random() * 0.25
            time.sleep(delay)
    raise RuntimeError(f"Embedding API failed after {retries + 1} attempts: {last_error}")


class ClipImageEmbedder:
    def __init__(self, model_name: str) -> None:
        try:
            import torch
            from PIL import Image
            from transformers import CLIPModel, CLIPProcessor
        except ImportError as error:
            raise RuntimeError(
                "Install requirements-image.txt to use multimodal image embeddings."
            ) from error
        self._torch = torch
        self._image_type = Image.Image
        self._processor = CLIPProcessor.from_pretrained(model_name)
        self._model = CLIPModel.from_pretrained(model_name)
        self._device = "cuda" if torch.cuda.is_available() else "cpu"
        self._model.to(self._device)
        self._model.eval()

    def embed_images(self, paths: list[str]) -> list[list[float]]:
        images = [self._image_type.open(path).convert("RGB") for path in paths]
        try:
            inputs = self._processor(images=images, return_tensors="pt", padding=True)
            inputs = {key: value.to(self._device) for key, value in inputs.items()}
            with self._torch.no_grad():
                features = self._model.get_image_features(**inputs)
                if not isinstance(features, self._torch.Tensor):
                    features = features.pooler_output
                features = self._torch.nn.functional.normalize(features, dim=-1)
            vectors = features.cpu().tolist()
            if any(len(vector) != IMAGE_DIMENSIONS for vector in vectors):
                raise ValueError(
                    f"Image model must return {IMAGE_DIMENSIONS}-dimension vectors."
                )
            return vectors
        finally:
            for image in images:
                image.close()

    def embed_text(self, text: str) -> list[float]:
        inputs = self._processor(text=[text], return_tensors="pt", padding=True)
        inputs = {key: value.to(self._device) for key, value in inputs.items()}
        with self._torch.no_grad():
            features = self._model.get_text_features(**inputs)
            if not isinstance(features, self._torch.Tensor):
                features = features.pooler_output
            features = self._torch.nn.functional.normalize(features, dim=-1)
        vector = features[0].cpu().tolist()
        if len(vector) != IMAGE_DIMENSIONS:
            raise ValueError(f"Image-text model must return {IMAGE_DIMENSIONS} dimensions.")
        return vector


def _query_questions(
    connection: Any,
    *,
    subject: str | None,
    year: int | None,
) -> list[dict[str, Any]]:
    conditions = ["q.source_status = 'available'"]
    parameters: list[Any] = []
    normalized_subject = normalize_subject(subject) if subject else None
    if subject and normalized_subject is None:
        raise ValueError(f"Unsupported subject filter: {subject}")
    if normalized_subject:
        conditions.append("s.name = %s")
        parameters.append(normalized_subject)
    if year:
        conditions.append("e.year = %s")
        parameters.append(year)
    rows = connection.execute(
        f"""
        SELECT q.id, s.name AS subject, e.year, q.question_number,
               q.question_text, q.choices, q.answer, q.explanation, q.passage,
               q.passage_status, q.instructions, q.visuals, q.image_path,
               q.ocr_text, q.source_hash
        FROM questions q
        JOIN exams e ON e.id = q.exam_id
        JOIN subjects s ON s.id = e.subject_id
        WHERE {' AND '.join(conditions)}
        ORDER BY s.name, e.year, q.question_number
        """,
        parameters,
    ).fetchall()
    return list(rows)


def _embed_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(description="Generate resumable pgvector embeddings.")
    parser.add_argument("--apply", action="store_true", help="Generate embeddings and persist them.")
    parser.add_argument("--dry-run", action="store_true", help="Report pending embeddings only.")
    parser.add_argument("--subject")
    parser.add_argument("--year", type=int, choices=[2016, 2017, 2018])
    parser.add_argument("--resume", action="store_true", help="Skip matching input hashes (default).")
    parser.add_argument("--mode", choices=sorted(MODES), default=None)
    parser.add_argument("--batch-size", type=int, default=BATCH_SIZE)
    return parser.parse_args()


def main() -> int:
    _load_env_file()
    args = _embed_args()
    if args.apply and args.dry_run:
        print("Choose either --apply or --dry-run, not both.", file=sys.stderr)
        return 2
    if args.batch_size < 1 or args.batch_size > 50:
        print("--batch-size must be between 1 and 50.", file=sys.stderr)
        return 2
    mode = args.mode or os.environ.get("EMBEDDING_MODE", "text-only")
    try:
        provider, model, dimensions, base_url = resolve_embedding_settings()
    except ValueError as error:
        print(str(error), file=sys.stderr)
        return 2
    if dimensions != DEFAULT_TEXT_DIMENSIONS:
        print("This schema requires EMBEDDING_DIMENSIONS=1536.", file=sys.stderr)
        return 2
    if mode not in MODES:
        print(f"Unsupported embedding mode: {mode}", file=sys.stderr)
        return 2
    api_key = os.environ.get(
        "GEMINI_API_KEY" if provider == "gemini" else "EMBEDDING_API_KEY"
    )

    if not args.apply:
        print(
            json.dumps(
                {
                    "embedding_provider": provider,
                    "mode": mode,
                    "embedding_model": model,
                    "model_dimensions": dimensions,
                    "batch_size": args.batch_size,
                    "credential_configured": bool(api_key),
                    "database_connected": False,
                    "embedding_api_called": False,
                    "next_step": (
                        "Review this configuration, then run with --apply."
                        if api_key
                        else "Set the provider API key, then review and run with --apply."
                    ),
                },
                indent=2,
            )
        )
        return 0

    database_url = os.environ.get("DATABASE_URL")
    if not database_url or not api_key:
        key_name = "GEMINI_API_KEY" if provider == "gemini" else "EMBEDDING_API_KEY"
        print(f"DATABASE_URL and {key_name} are required with --apply.", file=sys.stderr)
        return 2
    try:
        import psycopg
        from psycopg.rows import dict_row
    except ImportError as error:
        raise RuntimeError("Install requirements.txt before generating embeddings.") from error

    image_model = os.environ.get("IMAGE_EMBEDDING_MODEL", DEFAULT_IMAGE_MODEL)
    image_embedder = ClipImageEmbedder(image_model) if mode == "multimodal" else None
    total_embedded = 0
    total_unchanged = 0
    failures: list[str] = []
    with psycopg.connect(database_url, row_factory=dict_row) as connection:
        questions = _query_questions(
            connection, subject=args.subject, year=args.year
        )
        existing_text = {
            row["question_id"]: (row["content_hash"], row["embedding_mode"])
            for row in connection.execute(
                """
                SELECT qe.question_id, qe.content_hash, qe.embedding_mode
                FROM question_embeddings qe
                JOIN questions q ON q.id = qe.question_id
                JOIN exams e ON e.id = q.exam_id
                JOIN subjects s ON s.id = e.subject_id
                WHERE qe.embedding_model = %s
                  AND (%s::text IS NULL OR s.name = %s)
                  AND (%s::integer IS NULL OR e.year = %s)
                """,
                (
                    model,
                    normalize_subject(args.subject) if args.subject else None,
                    normalize_subject(args.subject) if args.subject else None,
                    args.year,
                    args.year,
                ),
            ).fetchall()
        }
        existing_images = {}
        if image_embedder:
            existing_images = {
                row["question_id"]: row["content_hash"]
                for row in connection.execute(
                    """
                    SELECT qie.question_id, qie.content_hash
                    FROM question_image_embeddings qie
                    JOIN questions q ON q.id = qie.question_id
                    JOIN exams e ON e.id = q.exam_id
                    JOIN subjects s ON s.id = e.subject_id
                    WHERE qie.embedding_model = %s
                      AND (%s::text IS NULL OR s.name = %s)
                      AND (%s::integer IS NULL OR e.year = %s)
                    """,
                    (
                        image_model,
                        normalize_subject(args.subject) if args.subject else None,
                        normalize_subject(args.subject) if args.subject else None,
                        args.year,
                        args.year,
                    ),
                ).fetchall()
            }
        prepared = []
        for question in questions:
            image_hash = _read_image_hash(question["image_path"]) if mode == "multimodal" else None
            text = build_embedding_text(question, mode)
            digest = embedding_hash(text, mode=mode, model=model, image_sha256=image_hash)
            old = existing_text.get(question["id"])
            image_unchanged = (
                not image_embedder
                or (
                    existing_images.get(question["id"]) == image_hash
                    if question["image_path"]
                    else question["id"] not in existing_images
                )
            )
            if args.resume and old == (digest, mode) and image_unchanged:
                total_unchanged += 1
                print(
                    f"unchanged {question['subject']} {question['year']} "
                    f"Q{question['question_number']}"
                )
                continue
            prepared.append((question, text, digest, image_hash))

        for start in range(0, len(prepared), args.batch_size):
            batch = prepared[start : start + args.batch_size]
            try:
                vectors = request_embeddings(
                    [item[1] for item in batch],
                    api_key=api_key,
                    base_url=base_url,
                    model=model,
                    dimensions=dimensions,
                    provider=provider,
                )
                image_paths = [
                    item[0]["image_path"] for item in batch if item[0]["image_path"]
                ]
                image_vectors = (
                    image_embedder.embed_images(image_paths) if image_embedder else []
                )
                image_vector_index = 0
                with connection.transaction():
                    for (question, text, digest, image_hash), vector in zip(batch, vectors):
                        connection.execute(
                            """
                            INSERT INTO question_embeddings
                                (question_id, embedding, embedded_text, embedding_model,
                                 embedding_mode, model_dimensions, content_hash)
                            VALUES (%s, %s::vector, %s, %s, %s, %s, %s)
                            ON CONFLICT (question_id, embedding_model) DO UPDATE SET
                                embedding = EXCLUDED.embedding,
                                embedded_text = EXCLUDED.embedded_text,
                                embedding_mode = EXCLUDED.embedding_mode,
                                model_dimensions = EXCLUDED.model_dimensions,
                                content_hash = EXCLUDED.content_hash,
                                updated_at = NOW()
                            """,
                            (
                                question["id"],
                                _vector_literal(vector),
                                text,
                                model,
                                mode,
                                dimensions,
                                digest,
                            ),
                        )
                        if image_embedder and question["image_path"]:
                            image_vector = image_vectors[image_vector_index]
                            image_vector_index += 1
                            image_digest = image_hash or _read_image_hash(question["image_path"])
                            connection.execute(
                                """
                                INSERT INTO question_image_embeddings
                                        (question_id, embedding, image_path, embedding_model,
                                         model_dimensions, content_hash)
                                    VALUES (%s, %s::vector, %s, %s, %s, %s)
                                ON CONFLICT (question_id, embedding_model) DO UPDATE SET
                                    embedding = EXCLUDED.embedding,
                                    image_path = EXCLUDED.image_path,
                                        model_dimensions = EXCLUDED.model_dimensions,
                                    content_hash = EXCLUDED.content_hash,
                                    updated_at = NOW()
                                """,
                                (
                                    question["id"],
                                    _vector_literal(image_vector),
                                    question["image_path"],
                                    image_model,
                                    IMAGE_DIMENSIONS,
                                    image_digest,
                                ),
                            )
                        elif image_embedder:
                            connection.execute(
                                """
                                DELETE FROM question_image_embeddings
                                WHERE question_id = %s AND embedding_model = %s
                                """,
                                (question["id"], image_model),
                            )
                for question, _, _, _ in batch:
                    total_embedded += 1
                    print(
                        f"embedded {question['subject']} {question['year']} "
                        f"Q{question['question_number']}"
                    )
                # Keep completed batches durable if a later API batch fails.
                connection.commit()
            except Exception as error:
                failure = f"batch starting at record {start}: {error}"
                failures.append(failure)
                for question, _, _, _ in batch:
                    print(
                        f"failed {question['subject']} {question['year']} "
                        f"Q{question['question_number']}: {error}",
                        file=sys.stderr,
                    )
                raise

    print(
        json.dumps(
            {
                "mode": mode,
                "embedding_provider": provider,
                "embedding_model": model,
                "model_dimensions": dimensions,
                "embedded_records": total_embedded,
                "unchanged_records": total_unchanged,
                "failures": failures,
                "status": "complete",
            },
            indent=2,
        )
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
