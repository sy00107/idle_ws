#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/.."

set +u
source /opt/ros/humble/setup.bash
source install/setup.bash
set -u

DEBUG_ROOT="${VISION_DEBUG_ROOT:-$HOME/바탕화면/idle_vision_debug}"
mkdir -p "$DEBUG_ROOT"

RUN_INDEX=1
while [ -e "$DEBUG_ROOT/run_$(printf '%03d' "$RUN_INDEX")" ]; do
  RUN_INDEX=$((RUN_INDEX + 1))
done
RUN_DIR="$DEBUG_ROOT/run_$(printf '%03d' "$RUN_INDEX")"
mkdir -p "$RUN_DIR"

echo "vision debug run: $RUN_DIR"

PYTHON_CMD=(
  python3 src/ml/stage4/vision_task_orchestrator.py
  --vision-only \
  --capture-camera \
  --camera-device "${CAMERA_DEVICE:-1}" \
  --camera-width "${CAMERA_WIDTH:-1280}" \
  --camera-height "${CAMERA_HEIGHT:-720}" \
  --snapshot-out "$RUN_DIR/snapshot.jpg" \
  --camera-raw-out "$RUN_DIR/camera_raw.jpg" \
  --camera-crop-out "$RUN_DIR/camera_crop_1030x715.jpg" \
  --camera-crop-region-out "$RUN_DIR/crop_region_on_snapshot.jpg" \
  --stage4-ckpt "${STAGE4_CKPT:-checkpoints/stage4/best.pt}" \
  --device "${MODEL_DEVICE:-cuda}" \
  --present-thr "${PRESENT_THR:-0.5}" \
  --color-conf-thr "${COLOR_CONF_THR:-0.0}" \
  --image-correction "${IMAGE_CORRECTION:-none}" \
  --mask-bottom-pct "${GRIPPER_MASK_BOTTOM_PCT:-0.0}" \
  --mask-center-width-pct "${GRIPPER_MASK_CENTER_WIDTH_PCT:-1.0}" \
  --overlay-out "${OVERLAY_OUT:-$RUN_DIR/model_overlay.jpg}" \
  --model-input-out "${MODEL_INPUT_OUT:-$RUN_DIR/model_input_416x288.jpg}" \
  --scene-json-out "${SCENE_JSON_OUT:-$RUN_DIR/scene_state.json}" \
  --vision-debug-json-out "$RUN_DIR/vision_debug.json"
)

{
  printf 'CAMERA_DEVICE=%s\n' "${CAMERA_DEVICE:-1}"
  printf 'CAMERA_WIDTH=%s\n' "${CAMERA_WIDTH:-1280}"
  printf 'CAMERA_HEIGHT=%s\n' "${CAMERA_HEIGHT:-720}"
  printf 'MODEL_DEVICE=%s\n' "${MODEL_DEVICE:-cuda}"
  printf 'PRESENT_THR=%s\n' "${PRESENT_THR:-0.5}"
  printf 'COLOR_CONF_THR=%s\n' "${COLOR_CONF_THR:-0.0}"
  printf 'IMAGE_CORRECTION=%s\n' "${IMAGE_CORRECTION:-none}"
  printf 'GRIPPER_MASK_BOTTOM_PCT=%s\n' "${GRIPPER_MASK_BOTTOM_PCT:-0.0}"
  printf 'GRIPPER_MASK_CENTER_WIDTH_PCT=%s\n' "${GRIPPER_MASK_CENTER_WIDTH_PCT:-1.0}"
  printf 'STAGE4_CKPT=%s\n' "${STAGE4_CKPT:-checkpoints/stage4/best.pt}"
  printf 'command: PYTHONPATH=src/ml:${PYTHONPATH:-} '
  printf '%q ' "${PYTHON_CMD[@]}"
  printf '\n'
} > "$RUN_DIR/command.txt"

PYTHONPATH=src/ml:${PYTHONPATH:-} "${PYTHON_CMD[@]}"
