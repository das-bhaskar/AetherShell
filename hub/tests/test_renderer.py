# Tests for renderer.py. From hub/: venv/bin/python -m unittest discover -s tests

import os
import tempfile
import unittest

from PIL import Image

import renderer

SCALE = 8


def stroke(points):
    """A frame body as the DS sends it: every point, then the pen-lift marker."""
    return "".join(f"{x},{y};" for x, y in points) + "255,255;"


class RendererTest(unittest.TestCase):

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)

    def render(self, frames):
        names = renderer.draw_frame("abcd1234", frames, self.tmp.name, scale=SCALE)
        images = []
        for n in names:
            with Image.open(os.path.join(self.tmp.name, n)) as img:
                images.append(img.convert("RGBA"))
        return images

    @staticmethod
    def inked(img, x, y):
        """Whether DS pixel (x, y) is drawn, given the image's top-left DS pixel."""
        return img.getpixel((x, y))[3] > 0

    def test_the_pen_lift_marker_does_not_affect_the_crop(self):
        line = [(x, 100) for x in range(100, 124)]
        with_lift, = self.render([stroke(line)])
        without_lift, = self.render(["".join(f"{x},{y};" for x, y in line)])
        self.assertEqual(with_lift.size, without_lift.size)
        # 23 DS pixels wide plus 2 DS pixels of padding on each side.
        self.assertEqual(with_lift.size, ((23 + 4) * SCALE, 4 * SCALE))

    def test_a_pen_lift_separates_strokes(self):
        # Two strokes on one row with a 10 pixel gap between them.
        img, = self.render([stroke([(100, 100), (110, 100)]) + stroke([(120, 100), (130, 100)])])
        left, top = 100 * SCALE - 2 * SCALE, 100 * SCALE - 2 * SCALE
        row = 100 * SCALE - top
        self.assertTrue(self.inked(img, 105 * SCALE - left, row))
        self.assertTrue(self.inked(img, 125 * SCALE - left, row))
        for x in range(112, 119):
            self.assertFalse(self.inked(img, x * SCALE - left, row), f"gap pixel {x} is drawn")

    def test_points_of_one_stroke_are_joined(self):
        img, = self.render([stroke([(100, 100), (110, 100)])])
        left = 100 * SCALE - 2 * SCALE
        for x in range(100, 111):
            self.assertTrue(self.inked(img, x * SCALE - left, 2 * SCALE))

    def test_all_frames_of_a_session_share_one_crop_so_motion_is_kept(self):
        # A short dash moving right across three frames.
        frames = [stroke([(x, 100), (x + 4, 100)]) for x in (40, 120, 200)]
        images = self.render(frames)
        self.assertEqual({img.size for img in images}, {((204 - 40 + 4) * SCALE, 4 * SCALE)})
        left = 40 * SCALE - 2 * SCALE
        row = 2 * SCALE
        for img, x in zip(images, (40, 120, 200)):
            self.assertTrue(self.inked(img, (x + 2) * SCALE - left, row))
        # Each dash is only in its own frame.
        self.assertFalse(self.inked(images[0], 122 * SCALE - left, row))
        self.assertFalse(self.inked(images[2], 42 * SCALE - left, row))

    def test_a_tap_draws_a_dot(self):
        img, = self.render([stroke([(50, 60)])])
        self.assertEqual(img.size, (4 * SCALE, 4 * SCALE))
        self.assertTrue(self.inked(img, 2 * SCALE, 2 * SCALE))

    def test_an_empty_frame_takes_the_sessions_crop(self):
        drawn, empty = self.render([stroke([(10, 10), (20, 30)]), ""])
        self.assertEqual(drawn.size, empty.size)
        self.assertIsNone(empty.getbbox())

    def test_a_session_with_no_points_renders_the_full_canvas(self):
        img, = self.render(["255,255;"])
        self.assertEqual(img.size, (256 * SCALE, 192 * SCALE))
        self.assertIsNone(img.getbbox())

    def test_strokes_are_parsed_from_the_wire_format(self):
        self.assertEqual(renderer.parse_strokes("1,2;3,4;255,255;5,6;255,255;"), [[(1, 2), (3, 4)], [(5, 6)]])
        self.assertEqual(renderer.parse_strokes("10,10;20,20"), [[(10, 10), (20, 20)]])
        self.assertEqual(renderer.parse_strokes("255,255;255,255;"), [])
        # Malformed pairs and the old 0,0 glitch are skipped.
        self.assertEqual(renderer.parse_strokes("0,0;x,y;10,10;;7"), [[(10, 10)]])

    def test_files_are_named_by_session_and_index(self):
        names = renderer.draw_frame("abcd1234", [stroke([(10, 10)])] * 2, self.tmp.name, scale=SCALE)
        self.assertEqual(names, ["abcd1234_frame_0.png", "abcd1234_frame_1.png"])


if __name__ == "__main__":
    unittest.main()
