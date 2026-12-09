import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from retrieval import keyword_search, semantic_search


class _EmptyCursor:
    description = []

    def fetchall(self):
        return []


class _Connection:
    def __init__(self):
        self.query = None
        self.parameters = None

    def execute(self, query, parameters):
        self.query = query
        self.parameters = parameters
        return _EmptyCursor()


class RetrievalQueryTests(unittest.TestCase):
    def test_semantic_search_includes_filters_and_image_path(self):
        connection = _Connection()
        semantic_search(
            connection,
            [0.0] * 1536,
            subject="Aptitude",
            year=2016,
            visual_content=True,
            manual_review_required=True,
            answer_available=False,
            limit=4,
        )
        self.assertIn("q.image_path AS image_path", connection.query)
        self.assertIn("s.name = %s", connection.query)
        self.assertIn("q.manual_review_required = %s", connection.query)
        self.assertIn("q.answer_status <> 'available'", connection.query)
        self.assertIn("Scholastic Aptitude", connection.parameters)
        self.assertNotIn("'available'", connection.parameters)

    def test_answer_availability_filter_matches_all_missing_statuses(self):
        connection = _Connection()
        semantic_search(connection, [0.0] * 1536, answer_available=True)
        self.assertIn("q.answer_status = 'available'", connection.query)

        semantic_search(connection, [0.0] * 1536, answer_available=False)
        self.assertIn("q.answer_status <> 'available'", connection.query)

    def test_keyword_query_is_parameterized_and_rejects_empty_terms(self):
        connection = _Connection()
        keyword_search(connection, "acid OR base", subject="Chemistry", limit=3)
        self.assertIn("websearch_to_tsquery", connection.query)
        self.assertIn("acid OR base", connection.parameters)
        self.assertNotIn("acid OR base", connection.query)
        with self.assertRaises(ValueError):
            keyword_search(connection, "  ")


if __name__ == "__main__":
    unittest.main()
