import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from embed import build_embedding_text, embedding_hash
from migration import (
    MigrationInputError,
    _png_is_valid,
    build_dry_run_report,
    escape_postgres_nul,
    normalize_subject,
)


ROOT = Path(__file__).resolve().parents[3]


class MigrationPreflightTests(unittest.TestCase):
    def test_normalizes_subject_aliases(self):
        self.assertEqual(normalize_subject("Aptitude"), "Scholastic Aptitude")
        self.assertEqual(normalize_subject("Scholastic_Aptitude"), "Scholastic Aptitude")
        self.assertEqual(normalize_subject("Mathematics"), "Mathematics")
        self.assertIsNone(normalize_subject("Biology"))

    def test_real_source_tree_has_expected_records_and_documented_gaps(self):
        report = build_dry_run_report(ROOT / "RAG")
        self.assertEqual(report["source_inventory"]["selected_source_files"], 12)
        self.assertEqual(report["aggregate_counts"]["source_questions"], 709)
        self.assertEqual(report["aggregate_counts"]["explicit_source_gaps"], 4)
        self.assertEqual(report["aggregate_counts"]["expected_questions"], 713)
        self.assertEqual(report["aggregate_counts"]["missing_answers"], 9)
        self.assertEqual(report["aggregate_counts"]["manual_review_records"], 23)
        self.assertEqual(report["validation"]["referenced_images_missing"], 0)
        self.assertEqual(report["validation"]["referenced_images_invalid_png"], 0)
        normalization = report["normalizations"]["postgres_nul_escape"]
        self.assertEqual(normalization["affected_records"], 5)
        self.assertEqual(normalization["affected_fields"], 6)
        self.assertEqual(normalization["escaped_codepoints"], 7)
        self.assertFalse(report["database_connected"])
        self.assertEqual(report["database_rows_inserted"], 0)

    def test_postgres_nul_escape_is_reversible_and_reports_field_paths(self):
        source = {
            "question_text": "Before\x00after",
            "choices": {"D": "A\x00B\x00"},
        }
        escaped, occurrences = escape_postgres_nul(source)

        self.assertEqual(
            escaped,
            {
                "question_text": r"Before\u0000after",
                "choices": {"D": r"A\u0000B\u0000"},
            },
        )
        self.assertEqual(
            occurrences,
            [
                {"field_path": "question_text", "count": 1},
                {"field_path": "choices.D", "count": 2},
            ],
        )
        restored = {
            "question_text": escaped["question_text"].replace(r"\u0000", "\x00"),
            "choices": {
                "D": escaped["choices"]["D"].replace(r"\u0000", "\x00")
            },
        }
        self.assertEqual(restored, source)

    def test_source_png_validation_decodes_image_payload(self):
        image = ROOT / "RAG/images/physics/2016/question_001.png"
        self.assertTrue(_png_is_valid(image))

    def test_invalid_choice_and_answer_are_not_silently_normalized(self):
        from migration import _validate_record

        with self.assertRaises(MigrationInputError):
            _validate_record(
                {"question_id": 1, "choices": {"E": "bad"}, "answer": "A"},
                root=ROOT / "RAG",
                file_path=ROOT / "RAG/example.jsonl",
                line_number=1,
                subject="Physics",
                year=2016,
            )
        with self.assertRaises(MigrationInputError):
            _validate_record(
                {"question_id": 1, "choices": {"A": "yes"}, "answer": "E"},
                root=ROOT / "RAG",
                file_path=ROOT / "RAG/example.jsonl",
                line_number=1,
                subject="Physics",
                year=2016,
            )


class EmbeddingInputTests(unittest.TestCase):
    def setUp(self):
        self.question = {
            "subject": "Physics",
            "year": 2016,
            "question_number": 2,
            "question_text": "Find the force.",
            "choices": {"A": "One", "B": None},
            "answer": None,
            "explanation": None,
            "passage": None,
            "passage_status": "not_provided",
            "instructions": None,
            "visuals": [{"type": "image/png", "data": "DO_NOT_EMBED_BASE64"}],
            "image_path": "/source/q2.png",
        }

    def test_search_mode_omits_answers_and_explanations(self):
        text = build_embedding_text(self.question, "search")
        self.assertIn("QUESTION: Find the force.", text)
        self.assertIn("CHOICE A: One", text)
        self.assertIn("[CHOICE B UNAVAILABLE IN SOURCE]", text)
        self.assertNotIn("ANSWER:", text)
        self.assertNotIn("EXPLANATION:", text)
        self.assertNotIn("DO_NOT_EMBED_BASE64", text)
        self.assertNotIn("None", text)

    def test_text_only_includes_explicit_missing_labels_without_fabrication(self):
        text = build_embedding_text(self.question, "text-only")
        self.assertIn("PASSAGE: [NO PASSAGE PROVIDED]", text)
        self.assertIn("ANSWER: [ANSWER UNAVAILABLE IN SOURCE]", text)
        self.assertIn("EXPLANATION: [EXPLANATION UNAVAILABLE IN SOURCE]", text)

    def test_hash_is_deterministic_and_tracks_mode_and_image(self):
        text = build_embedding_text(self.question, "text-only")
        first = embedding_hash(text, mode="text-only", model="model-a")
        self.assertEqual(first, embedding_hash(text, mode="text-only", model="model-a"))
        self.assertNotEqual(first, embedding_hash(text, mode="search", model="model-a"))
        self.assertNotEqual(
            embedding_hash(text, mode="multimodal", model="model-a", image_sha256="a"),
            embedding_hash(text, mode="multimodal", model="model-a", image_sha256="b"),
        )


if __name__ == "__main__":
    unittest.main()
