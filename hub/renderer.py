#renderer.py

import math
import re
from PIL import Image, ImageDraw
import os

# The hub's session IDs are the first eight hex characters of a UUID. Anything
# else is refused, so a session ID can never form a path outside output_dir.
SESSION_ID = re.compile(r"[a-f0-9]{8}")

# The DS screen, and the point the DS sends when the pen is lifted. 255,255 is
# never a drawn point: the screen is 192 pixels high.
DS_WIDTH, DS_HEIGHT = 256, 192
PEN_LIFT = (255, 255)


def is_valid_session_id(session_id):
    return isinstance(session_id, str) and SESSION_ID.fullmatch(session_id) is not None


def parse_strokes(coords_string):
    """Splits a frame ("x,y;x,y;...") into strokes, breaking at each pen lift."""
    strokes, stroke = [], []
    for pair in coords_string.split(';'):
        pair = pair.strip()
        if ',' not in pair:
            continue
        try:
            x, y = map(int, pair.split(','))
        except (ValueError, TypeError):
            continue
        if (x, y) == PEN_LIFT:
            if stroke:
                strokes.append(stroke)
            stroke = []
            continue
        # Older firmware could record a spurious 0,0 touch.
        if x <= 1 and y <= 1:
            continue
        stroke.append((x, y))
    if stroke:
        strokes.append(stroke)
    return strokes


def draw_frame(session_id, frames, output_dir, scale=8):
    """Renders each frame to <session_id>_frame_<i>.png and returns the file names.

    Every frame of the session is cropped to the same box, the area all frames'
    drawings cover, so the frames stay aligned with each other in the animation.
    """
    if not is_valid_session_id(session_id):
        raise ValueError("invalid session_id")

    canvas_size = (DS_WIDTH * scale, DS_HEIGHT * scale)
    session_strokes = [parse_strokes(f) for f in frames]

    # One crop box for the whole session: no empty space around the drawing,
    # so its lowest point (the feet) touches the bottom edge.
    points = [p for strokes in session_strokes for stroke in strokes for p in stroke]
    crop = None
    if points:
        padding = scale * 2
        crop = (
            max(0, min(x for x, _ in points) * scale - padding),
            max(0, min(y for _, y in points) * scale - padding),
            min(canvas_size[0], max(x for x, _ in points) * scale + padding),
            min(canvas_size[1], max(y for _, y in points) * scale + padding),
        )

    generated_files = []
    for i, strokes in enumerate(session_strokes):
        img = Image.new("RGBA", canvas_size, (255, 255, 255, 0))
        draw = ImageDraw.Draw(img)

        for stroke in strokes:
            scaled = [(x * scale, y * scale) for x, y in stroke]
            if len(scaled) == 1:
                # A tap: the DS draws a dot.
                px, py = scaled[0]
                r = scale / 2
                draw.ellipse([px - r, py - r, px + r, py + r], fill="black")
                continue
            for p1, p2 in zip(scaled, scaled[1:]):
                dist = math.sqrt((p2[0] - p1[0])**2 + (p2[1] - p1[1])**2)
                if dist < (30 * scale):
                    draw.line([p1, p2], fill="black", width=scale, joint="curve")

        if crop:
            img = img.crop(crop)

        filename = f"{session_id}_frame_{i}.png"
        full_path = os.path.join(output_dir, filename)
        img.save(full_path, "PNG")
        generated_files.append(filename)

    return generated_files
