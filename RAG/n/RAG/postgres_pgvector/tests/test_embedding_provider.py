import io
import json
import os
import sys
import unittest
from pathlib import Path
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from embed import request_embeddings, resolve_embedding_settings


class EmbeddingProviderTests(unittest.TestCase):
    def test_gemini_is_selected_when_only_gemini_key_is_configured(self):
        with patch.dict(
            os.environ,
            {"GEMINI_API_KEY": "test-key", "EMBEDDING_API_KEY": ""},
            clear=True,
        ):
            self.assertEqual(
                resolve_embedding_settings(),
                (
                    "gemini",
                    "gemini-embedding-001",
                    1536,
                    "https://generativelanguage.googleapis.com/v1beta",
                ),
            )

    def test_gemini_batch_request_uses_document_task_and_configured_dimensions(self):
        response_body = json.dumps(
            {"embeddings": [{"values": [0.25, -0.5]}, {"values": [0.75, 0.1]}]}
        ).encode()
        with patch(
            "embed.urllib.request.urlopen",
            return_value=io.BytesIO(response_body),
        ) as urlopen:
            vectors = request_embeddings(
                ["question one", "question two"],
                api_key="test-key",
                base_url="https://generativelanguage.googleapis.com/v1beta",
                model="gemini-embedding-001",
                dimensions=2,
                provider="gemini",
            )

        request = urlopen.call_args.args[0]
        payload = json.loads(request.data)
        self.assertEqual(
            request.full_url,
            "https://generativelanguage.googleapis.com/v1beta/models/"
            "gemini-embedding-001:batchEmbedContents",
        )
        self.assertEqual(
            [entry["content"]["parts"][0]["text"] for entry in payload["requests"]],
            ["question one", "question two"],
        )
        self.assertTrue(
            all(entry["taskType"] == "RETRIEVAL_DOCUMENT" for entry in payload["requests"])
        )
        self.assertTrue(
            all(entry["outputDimensionality"] == 2 for entry in payload["requests"])
        )
        self.assertNotIn("test-key", request.full_url)
        self.assertEqual(vectors, [[0.25, -0.5], [0.75, 0.1]])

    def test_gemini_query_embedding_uses_query_task_type(self):
        response_body = json.dumps({"embeddings": [{"values": [0.25, -0.5]}]}).encode()
        with patch(
            "embed.urllib.request.urlopen",
            return_value=io.BytesIO(response_body),
        ) as urlopen:
            request_embeddings(
                ["search query"],
                api_key="test-key",
                base_url="https://generativelanguage.googleapis.com/v1beta",
                model="gemini-embedding-001",
                dimensions=2,
                provider="gemini",
                task_type="RETRIEVAL_QUERY",
            )

        payload = json.loads(urlopen.call_args.args[0].data)
        self.assertEqual(payload["requests"][0]["taskType"], "RETRIEVAL_QUERY")


if __name__ == "__main__":
    unittest.main()
