#!/usr/bin/env python3
"""
WebSocket Py-FEAT server
------------------------
Receives a binary JPEG/PNG image via WebSocket and returns a rich JSON
payload with facial analysis data, including emotion probabilities,
Action Units, and head pose.

Key Features:
- Uses Py-FEAT for detailed facial expression analysis.
- Asynchronous, non-blocking architecture using asyncio.to_thread.
- Efficient singleton pattern for model loading.
- Processes images via temporary files to work around a library bug.
- Wraps detection in `torch.no_grad()` to fix an internal library bug.
- Automatic GPU (CUDA) detection and utilization.
- Robust error handling for various edge cases.

Run:
    mkdir images
    conda create --name feat_env python=3.11
    conda activate feat_env
    pip install "py-feat[all]" "opencv-python<4.9" "scipy<1.14" websockets
    python server-full.py

Stop:
    conda deactivate

Clients connect to ws://localhost:8765 and send a raw image buffer.
"""

import asyncio
import json
import logging
import os
import tempfile

import torch
import websockets
from feat import Detector

# --- Basic Configuration ---
logging.basicConfig(
    level=logging.INFO,
    format="[%(asctime)s] %(levelname)s: %(message)s",
    datefmt="%Y-%m-%d %H:%M:%S",
)
PORT = 8765

# --- Py-FEAT Initialization (Singleton Pattern) ---
# Detect if a CUDA-enabled GPU is available, otherwise use CPU
DEVICE = "cuda" if torch.cuda.is_available() else "cpu"
logging.info("Using device: %s", DEVICE)

logging.info("Initializing Py-FEAT detector (this may take a moment)...")
DETECTOR = Detector(
    face_model="retinaface",
    landmark_model="mobilenet",
    au_model="svm",
    emotion_model="resmasknet",
    device=DEVICE,
)
logging.info("Detector initialized successfully.")


def run_detection_in_inference_mode(detector, image_paths):
    """
    Wrapper to run detection in a `torch.no_grad()` context.
    This prevents a known bug in some versions of py-feat where a tensor
    retains its gradient, causing a "Can't call numpy() on Tensor that
    requires grad" error during identity detection.
    """
    with torch.no_grad():
        return detector.detect_image(image_paths)


# --- Core WebSocket Handler ---
async def handler(websocket):
    """Handles WebSocket connections and processes incoming images."""
    client = websocket.remote_address
    logging.info("Connected %s:%s", *client)

    try:
        while True:
            data = await websocket.recv()
            if isinstance(data, str):  # Ignore text frames
                continue
            logging.info("Received %d bytes from %s:%s", len(data), *client)

            temp_path = None
            try:
                # WORKAROUND 1: Save to a temporary file for compatibility.
                with tempfile.NamedTemporaryFile(suffix=".jpg", delete=False) as tmp:
                    tmp.write(data)
                    temp_path = tmp.name

                # WORKAROUND 2: Run analysis within our wrapper function.
                fex_df = await asyncio.to_thread(
                    run_detection_in_inference_mode, DETECTOR, [temp_path]
                )

            except Exception:
                logging.exception("Py-FEAT analysis failed for client %s", client)
                await websocket.send(json.dumps({"error": "analysis_failure"}))
                continue
            finally:
                # Ensure the temporary file is always deleted
                if temp_path and os.path.exists(temp_path):
                    os.remove(temp_path)

            # Parse the Fex DataFrame and construct the JSON response
            if fex_df.empty:
                summary = {"face_detected": False, "error": "no_face_detected"}
            else:
                # Process the first detected face.
                #.iloc selects the first row and returns it as a pandas Series.
                first_face_series = fex_df.iloc[0]

                # Use the Fex object's properties to get emotions and AUs for the first face.
                #.iloc selects the first row from these sub-dataframes.
                emotions      = fex_df.emotions.iloc[0].to_dict()
                action_units  = fex_df.aus.iloc[0].to_dict()

                dominant_emotion = max(emotions, key=emotions.get)

                summary = {
                    "face_detected": True,
                    "bounding_box": {
                        "x": first_face_series.get("FaceRectX"),
                        "y": first_face_series.get("FaceRectY"),
                        "w": first_face_series.get("FaceRectWidth"),
                        "h": first_face_series.get("FaceRectHeight"),
                        "confidence": first_face_series.get("FaceScore"),
                    },
                    "dominant_emotion": dominant_emotion,
                    "emotion_probabilities": emotions,
                    "action_units": action_units,
                    "head_pose": {
                        "pitch": first_face_series.get("pitch"),
                        "roll": first_face_series.get("roll"),
                        "yaw": first_face_series.get("yaw"),
                    },
                }

            # Send the result back to the client
            await websocket.send(json.dumps(summary))

    except websockets.ConnectionClosed:
        logging.info("%s:%s disconnected", *client)
    except Exception:
        logging.exception("Handler failed for client %s", client)


# --- Server Entrypoint ---
async def main():
    """Starts the WebSocket server."""
    async with websockets.serve(
        handler, host="127.0.0.1", port=PORT, max_size=10 * 1024 * 1024
    ):
        logging.info("Server running on ws://127.0.0.1:%d", PORT)
        await asyncio.Future()  # Run forever


if __name__ == "__main__":
    try:
        asyncio.run(main())
    except KeyboardInterrupt:
        logging.info("Server shutting down.")