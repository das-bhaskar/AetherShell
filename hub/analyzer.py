# analyzer.py

import os
import re
from pathlib import Path
from dotenv import load_dotenv
from PIL import Image
import sys

from google import genai
from google.genai import types


if getattr(sys, 'frozen', False):
    # Running as binary: look one level up from .backend/
    bundle_dir = os.path.dirname(os.path.dirname(sys.executable))
else:
    # Running as script: look one level up from .backend/
    bundle_dir = str(Path(__file__).resolve().parent.parent)

env_path = os.path.join(bundle_dir, ".env")
load_dotenv(dotenv_path=env_path)

API_KEY = os.getenv("GEMINI_API_KEY")

client = None
if API_KEY:
    client = genai.Client(
        api_key=API_KEY,
        http_options=types.HttpOptions(
            api_version="v1",
            timeout=10_000,  # 10 seconds hard cap
        ),
    )


# What Gemini may answer: common things people draw. Gemini must answer with one
# of these words exactly, with a number written as digits, or with "unknown".
LABELS = (
    # people and faces
    "stickman", "face", "smiley face", "eye", "hand",
    # animals
    "cat", "dog", "bird", "fish", "snake", "rabbit", "mouse", "bear", "horse",
    "cow", "pig", "duck", "owl", "frog", "turtle", "snail", "spider", "bee",
    "butterfly", "octopus", "whale", "shark", "elephant", "giraffe", "lion",
    "dinosaur",
    # imaginary
    "ghost", "monster", "alien", "robot", "dragon",
    # nature and sky
    "tree", "flower", "leaf", "mushroom", "mountain", "sun", "moon", "star",
    "cloud", "rain", "lightning", "rainbow", "fire", "snowman",
    # food
    "apple", "banana", "carrot", "pizza", "ice cream", "cake",
    # buildings and vehicles
    "house", "castle", "car", "bus", "truck", "train", "airplane",
    "helicopter", "boat", "bicycle", "rocket",
    # everyday things
    "ball", "balloon", "umbrella", "cup", "chair", "table", "bed", "door",
    "book", "clock", "key", "light bulb", "phone", "computer", "television",
    "guitar", "crown", "hat", "glasses", "shoe", "t-shirt", "sword", "flag",
    "gift", "envelope",
    # shapes and symbols
    "heart", "circle", "square", "triangle", "arrow", "spiral",
    "unknown",
)

# Each label by its spelling with spaces for hyphens, so "ice-cream" finds
# "ice cream" and "t shirt" finds "t-shirt".
_BY_SPELLING = {label.replace("-", " "): label for label in LABELS}

PROMPT = (
    "You are classifying a simple hand-drawn sketch made on a small touchscreen.\n\n"
    "If it shows a written number, answer with the number in digits only, "
    "such as 7 or 42.\n"
    "Otherwise answer with exactly one item from this list, written as it "
    "appears, and nothing else. If nothing fits, answer unknown.\n\n"
    + ", ".join(LABELS)
)

# Core analyzer (ONE IMAGE PER SESSION)

def analyze_with_gemini(image_path: str) -> str:
    """
    Sends exactly one PNG image to Gemini and returns its classification: a
    word from LABELS ("stickman", "cat", ...) or "number N" for a drawn number.
    Returns "AI Offline" without an API key, "No Image" if the image is
    missing, and "?" if Gemini fails or answers with something else.
    """

    if not client:
        return "AI Offline"

    if not image_path or not os.path.exists(image_path):
        return "No Image"

    try:
        # Load the image into memory and close the file.
        with Image.open(image_path) as opened:
            img = opened.copy()

        response = client.models.generate_content(
            model="gemini-2.5-flash-lite",
            contents=[
                PROMPT,
                img,
            ],
            config=types.GenerateContentConfig(
                temperature=0.0,        # deterministic
                max_output_tokens=10,   # one label or number
            ),
        )

        return decode_label(response.text or "")

    except Exception as e:
        print("Gemini Vision Error:", e)
        return "?"


def decode_label(answer: str) -> str:
    """Turns Gemini's answer into a label from LABELS, "number N", or "?"."""
    text = " ".join(answer.strip().lower().strip(" .,!\"'`*").replace("_", " ").replace("-", " ").split())
    if text in _BY_SPELLING:
        return _BY_SPELLING[text]
    if re.fullmatch(r"[0-9]{1,6}", text):
        return "number " + text
    return "?"
