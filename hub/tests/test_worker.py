# Tests for the Python worker. From hub/, with the worker's environment:
#   venv/bin/python -m unittest discover -s tests
# Images are written to a temporary folder, and Gemini is never called.

import os
import tempfile
import unittest
from unittest import mock

import app
import renderer


class WorkerTest(unittest.TestCase):

    def setUp(self):
        self.output = tempfile.TemporaryDirectory()
        patches = [
            mock.patch.object(app, "OUTPUT_DIR", self.output.name),
            mock.patch.object(app, "analyze_with_gemini", return_value="AI Offline"),
        ]
        for p in patches:
            p.start()
            self.addCleanup(p.stop)
        self.addCleanup(self.output.cleanup)
        self.client = app.app.test_client()

    def post(self, payload):
        return self.client.post("/process_vram", json=payload)

    def test_renders_each_frame_and_returns_the_result(self):
        r = self.post({"session_id": "abcd1234", "frames": ["10,10;20,20;255,255;", "30,30;40,40;"]})
        self.assertEqual(r.status_code, 200)
        self.assertEqual(r.get_json(), {
            "status": "success",
            "ai_description": "AI Offline",
            "images": ["abcd1234_frame_0.png", "abcd1234_frame_1.png"],
        })
        self.assertEqual(sorted(os.listdir(self.output.name)), ["abcd1234_frame_0.png", "abcd1234_frame_1.png"])

    def test_handled_analyzer_results_reach_the_caller_unchanged(self):
        for value in ("AI Offline", "No Image", "?", "B"):
            with mock.patch.object(app, "analyze_with_gemini", return_value=value):
                r = self.post({"session_id": "abcd1234", "frames": ["10,10;20,20;"]})
            self.assertEqual(r.status_code, 200)
            self.assertEqual(r.get_json()["ai_description"], value)

    def test_session_ids_that_could_form_a_path_are_refused(self):
        for bad in ("../../x", "..", "/tmp/abcd1234", "abcd1234/../../x", "ABCD1234", "abcd123", "abcd12345",
                    "abcd123\n", "abcd-234", 12345678, ["abcd1234"]):
            r = self.post({"session_id": bad, "frames": ["10,10;"]})
            self.assertEqual(r.status_code, 400, bad)
            self.assertEqual(r.get_json(), {"error": "Invalid session_id"})
        self.assertEqual(os.listdir(self.output.name), [])

    def test_the_renderer_refuses_an_invalid_session_id_itself(self):
        with self.assertRaises(ValueError):
            renderer.draw_frame("../x", ["10,10;"], self.output.name)
        self.assertEqual(os.listdir(self.output.name), [])

    def test_malformed_requests_are_refused(self):
        cases = [
            ("not json", 400, "No data received"),
            ([1, 2], 400, "No data received"),
            ({}, 400, "No data received"),
            ({"session_id": "abcd1234"}, 400, "Missing session_id or frames"),
            ({"session_id": "abcd1234", "frames": []}, 400, "Missing session_id or frames"),
            ({"session_id": "abcd1234", "frames": "10,10;"}, 400, "frames must be a list of strings"),
            ({"session_id": "abcd1234", "frames": [1, 2]}, 400, "frames must be a list of strings"),
        ]
        for payload, status, error in cases:
            if isinstance(payload, str):
                r = self.client.post("/process_vram", data=payload, content_type="application/json")
            else:
                r = self.post(payload)
            self.assertEqual(r.status_code, status, payload)
            self.assertEqual(r.get_json(), {"error": error}, payload)

    def test_an_unexpected_failure_returns_a_reference_but_no_details(self):
        secret = "/Users/someone/private/path/in/a/traceback"
        with mock.patch.object(app, "draw_frame", side_effect=OSError(f"[Errno 13] Permission denied: '{secret}'")), \
                self.assertLogs(app.app.logger, level="ERROR") as logged:
            r = self.post({"session_id": "abcd1234", "frames": ["10,10;"]})

        self.assertEqual(r.status_code, 500)
        body = r.get_json()
        self.assertEqual(set(body), {"error", "reference"})
        self.assertEqual(body["error"], "Processing failed")
        self.assertRegex(body["reference"], r"^[0-9a-f]{8}$")
        self.assertNotIn(secret, r.get_data(as_text=True))

        log = "\n".join(logged.output)
        self.assertIn(body["reference"], log)
        self.assertIn(secret, log)
        self.assertIn("Traceback", log)


if __name__ == "__main__":
    unittest.main()
