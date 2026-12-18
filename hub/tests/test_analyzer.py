# Tests for analyzer.py. From hub/: venv/bin/python -m unittest discover -s tests
# Gemini is never called: the client is replaced with a stand-in.

import os
import tempfile
import unittest
from types import SimpleNamespace
from unittest import mock

from PIL import Image

import analyzer


class FakeClient:
    def __init__(self, text=None, error=None):
        self.models = SimpleNamespace(generate_content=self.generate_content)
        self.text, self.error = text, error

    def generate_content(self, **kwargs):
        if self.error:
            raise self.error
        return SimpleNamespace(text=self.text)


class AnalyzerTest(unittest.TestCase):

    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.image = os.path.join(tmp.name, "abcd1234_frame_0.png")
        Image.new("RGBA", (16, 16)).save(self.image)

    def analyze(self, client, image=None):
        with mock.patch.object(analyzer, "client", client):
            return analyzer.analyze_with_gemini(image or self.image)

    def test_every_label_is_returned_as_itself(self):
        for label in analyzer.LABELS:
            self.assertEqual(self.analyze(FakeClient(text=label)), label)

    def test_answers_are_matched_loosely(self):
        self.assertEqual(self.analyze(FakeClient(text=" Cat.\n")), "cat")
        self.assertEqual(self.analyze(FakeClient(text="Ice-Cream")), "ice cream")
        self.assertEqual(self.analyze(FakeClient(text="t shirt")), "t-shirt")
        self.assertEqual(self.analyze(FakeClient(text="**owl**")), "owl")

    def test_a_number_is_returned_with_its_digits(self):
        self.assertEqual(self.analyze(FakeClient(text="7")), "number 7")
        self.assertEqual(self.analyze(FakeClient(text="42.")), "number 42")
        self.assertEqual(self.analyze(FakeClient(text="1234567")), "?")

    def test_the_prompt_lists_every_label(self):
        for label in analyzer.LABELS:
            self.assertIn(label, analyzer.PROMPT)

    def test_failure_results_pass_through_unchanged(self):
        self.assertEqual(self.analyze(None), "AI Offline")
        self.assertEqual(self.analyze(FakeClient(text="cat"), image=self.image + ".missing"), "No Image")
        self.assertEqual(self.analyze(FakeClient(text="a dog and a cat")), "?")
        self.assertEqual(self.analyze(FakeClient(text="A")), "?")
        self.assertEqual(self.analyze(FakeClient(text="")), "?")
        self.assertEqual(self.analyze(FakeClient(text=None)), "?")
        self.assertEqual(self.analyze(FakeClient(error=RuntimeError("quota"))), "?")

if __name__ == "__main__":
    unittest.main()
