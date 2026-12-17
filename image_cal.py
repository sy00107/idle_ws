import argparse
import sys
from pathlib import Path

import cv2


ROOT = Path(__file__).resolve().parent
sys.path.insert(0, str(ROOT / "src/ml"))

from stage1.dataset import CROP_X0, CROP_X1, CROP_Y0


def ensure_frame_size(frame, width: int, height: int):
    if frame.shape[1] == width and frame.shape[0] == height:
        return frame
    return cv2.resize(frame, (width, height), interpolation=cv2.INTER_LINEAR)


def make_model_view(frame_bgr, input_w: int, input_h: int):
    crop = frame_bgr[CROP_Y0:, CROP_X0:CROP_X1]
    return cv2.resize(crop, (input_w, input_h), interpolation=cv2.INTER_LINEAR)


def draw_crop_region(frame_bgr):
    vis = frame_bgr.copy()
    cv2.rectangle(vis, (CROP_X0, CROP_Y0), (CROP_X1, vis.shape[0] - 1), (0, 255, 255), 2)
    return vis


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--camera-device", type=int, default=1)
    parser.add_argument("--camera-width", type=int, default=1280)
    parser.add_argument("--camera-height", type=int, default=720)
    parser.add_argument("--input-w", type=int, default=416)
    parser.add_argument("--input-h", type=int, default=288)
    args = parser.parse_args()

    cap = cv2.VideoCapture(args.camera_device)
    if not cap.isOpened():
        raise RuntimeError(f"failed to open camera device: {args.camera_device}")

    cap.set(cv2.CAP_PROP_FRAME_WIDTH, args.camera_width)
    cap.set(cv2.CAP_PROP_FRAME_HEIGHT, args.camera_height)

    print("press q or Esc to quit")
    try:
        while True:
            ok, frame = cap.read()
            if not ok:
                raise RuntimeError("failed to read camera frame")

            frame = ensure_frame_size(frame, args.camera_width, args.camera_height)
            cv2.imshow("snapshot crop region", draw_crop_region(frame))
            cv2.imshow("stage1 crop resized", make_model_view(frame, args.input_w, args.input_h))

            key = cv2.waitKey(1) & 0xFF
            if key in (27, ord("q")):
                break
    finally:
        cap.release()
        cv2.destroyAllWindows()


if __name__ == "__main__":
    main()
