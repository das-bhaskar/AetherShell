# app.py

from flask import Flask, request, jsonify
from renderer import draw_frame, is_valid_session_id
from analyzer import analyze_with_gemini
import os
import uuid

app = Flask(__name__)

import sys

# Detect if running as a compiled binary
if getattr(sys, 'frozen', False):
    BASE_DIR = os.path.dirname(sys.executable)
else:
    BASE_DIR = os.path.dirname(os.path.abspath(__file__))

OUTPUT_DIR = os.path.join(BASE_DIR, "static", "output")
os.makedirs(OUTPUT_DIR, exist_ok=True)


@app.route('/process_vram', methods=['POST'])
def process():
    data = request.get_json(silent=True)
    if not isinstance(data, dict) or not data:
        return jsonify({"error": "No data received"}), 400

    session_id = data.get('session_id')
    frames = data.get('frames')  # List of coordinate strings from Java

    if not session_id or not frames:
        return jsonify({"error": "Missing session_id or frames"}), 400

    if not is_valid_session_id(session_id):
        return jsonify({"error": "Invalid session_id"}), 400

    if not isinstance(frames, list) or not all(isinstance(f, str) for f in frames):
        return jsonify({"error": "frames must be a list of strings"}), 400

    try:
        # 1. Render all frames → returns list of PNG filenames
        filenames = draw_frame(session_id, frames, OUTPUT_DIR, scale=8)
        print(f"DEBUG: Filenames being sent to Java: {filenames}")

        
        if not filenames:
            return jsonify({"error": "No frames rendered"}), 500

        # 2. Pick ONE image for AI analysis (last frame)
        image_path = os.path.join(OUTPUT_DIR, filenames[-1])

        # 3. Send to Gemini and get its classification (a word such as "cat")
        ai_description = analyze_with_gemini(image_path)

        # 4. Return result to Java
        return jsonify({
            "status": "success",
            "ai_description": ai_description,
            "images": filenames
        }), 200

    except Exception:
        # The details (paths, library internals) stay in the worker's log. The
        # caller gets a reference to find them there.
        reference = uuid.uuid4().hex[:8]
        app.logger.exception("Processing failed (reference %s)", reference)
        return jsonify({"error": "Processing failed", "reference": reference}), 500


if __name__ == '__main__':
    # Use port 5001 to match your worker setup
    app.run(port=5001)
