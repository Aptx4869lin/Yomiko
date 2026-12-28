#!/bin/bash
# Creates the Python environment and downloads the model (about 3 GB on disk in total).
set -euo pipefail
cd "$(dirname "$0")/.."

export YOMIKO_HOME="${YOMIKO_HOME:-$HOME/Library/Application Support/Yomiko}"
VENV="$YOMIKO_HOME/venv"
PY="$VENV/bin/python"
mkdir -p "$YOMIKO_HOME"

if [[ "$(uname -m)" != arm64 ]]; then
  echo "Yomiko needs a Mac with Apple silicon." >&2; exit 1
fi

if [[ ! -x "$PY" ]]; then
  if command -v uv >/dev/null; then
    uv venv --seed --python 3.12 "$VENV"
  elif command -v python3.12 >/dev/null; then
    python3.12 -m venv "$VENV"
  else
    echo "Python 3.12 is required: brew install python@3.12 (or install uv)." >&2; exit 1
  fi
fi

echo "==> Installing Python packages"
"$PY" -m pip install -r backend/requirements.txt

echo "==> Downloading the Japanese dictionary"
"$PY" -c 'import os, sys, unidic; sys.exit(not os.path.exists(os.path.join(unidic.DICDIR, "sys.dic")))' \
  || "$PY" -m unidic download

echo "==> Downloading the Kokoro-82M model and voices"
HF_HOME="$YOMIKO_HOME/huggingface" HF_HUB_DISABLE_TELEMETRY=1 "$PY" - <<'PYTHON'
from huggingface_hub import snapshot_download
voices = ["zf_xiaoni", "zf_xiaobei", "zm_yunjian", "af_heart", "af_bella", "af_nicole",
          "jf_alpha", "jf_gongitsune", "jf_tebukuro"]
snapshot_download("hexgrad/Kokoro-82M",
                  allow_patterns=["config.json", "kokoro-v1_0.pth", *(f"voices/{v}.pt" for v in voices)])
PYTHON

echo "==> Checking"
PYTHONDONTWRITEBYTECODE=1 "$PY" backend/worker.py --check
echo "Done. If Yomiko is already installed, choose Local Kokoro in its menu. Otherwise run: make install"
