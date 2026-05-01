#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")"

MLX_VLM_COMMIT="1884b551bc741f26b2d54d68fa89d4e934b9a3de"
APPLE_FASTVLM_REPO=".vendor/ml-fastvlm"
PATCHED_MLX_VLM_REPO=".vendor/mlx-vlm-fastvlm"
MODEL_DIR="fastvlm-local/0.5b-fp16"
NATIVE_MODEL_DIR="native/SnapNameApp/FastVLM/model"
INSIGHTKEEPER_4BIT_DIR="fastvlm-local/insightkeeper-0.5b-4bit"
MODEL_ZIP="fastvlm-local/.downloads/llava-fastvithd_0.5b_stage3_llm.fp16.zip"
MODEL_URL="https://ml-site.cdn-apple.com/datasets/fastvlm/llava-fastvithd_0.5b_stage3_llm.fp16.zip"

mkdir -p .vendor fastvlm-local/.downloads

if [ ! -d "$APPLE_FASTVLM_REPO/.git" ]; then
  git clone --depth 1 https://github.com/apple/ml-fastvlm.git "$APPLE_FASTVLM_REPO"
fi

if [ ! -d "$PATCHED_MLX_VLM_REPO/.git" ]; then
  git clone https://github.com/Blaizzy/mlx-vlm.git "$PATCHED_MLX_VLM_REPO"
fi

git -C "$PATCHED_MLX_VLM_REPO" checkout "$MLX_VLM_COMMIT"
if ! git -C "$PATCHED_MLX_VLM_REPO" apply --check "../ml-fastvlm/model_export/fastvlm_mlx-vlm.patch" >/dev/null 2>&1; then
  if ! git -C "$PATCHED_MLX_VLM_REPO" diff --quiet; then
    echo "FastVLM mlx-vlm patch appears to already be applied or the repo is dirty."
  else
    echo "Apple FastVLM patch does not apply cleanly." >&2
    exit 1
  fi
else
  git -C "$PATCHED_MLX_VLM_REPO" apply "../ml-fastvlm/model_export/fastvlm_mlx-vlm.patch"
fi

python3 -m venv .venv-fastvlm
.venv-fastvlm/bin/python -m pip install --upgrade pip
.venv-fastvlm/bin/python -m pip install \
  "numpy==1.26.4" \
  "transformers==4.48.3" \
  "tokenizers==0.21.0" \
  "coremltools==8.2" \
  "mlx==0.31.1" \
  "scipy==1.13.1" \
  "Pillow>=10.3.0" \
  "requests>=2.31.0" \
  "tqdm>=4.66.2" \
  "opencv-python==4.10.0.84" \
  "huggingface_hub" \
  "safetensors" \
  "protobuf>=3.1.0" \
  "jinja2>=3.1.0"
.venv-fastvlm/bin/python -m pip install --no-deps -e "$PATCHED_MLX_VLM_REPO"

if [ ! -f "$MODEL_DIR/model.safetensors" ]; then
  mkdir -p "$MODEL_DIR"
  if [ ! -f "$MODEL_ZIP" ]; then
    curl -L --fail --progress-bar -o "$MODEL_ZIP" "$MODEL_URL"
  fi
  rm -rf "fastvlm-local/.downloads/llava-fastvithd_0.5b_stage3_llm.fp16"
  unzip -q "$MODEL_ZIP" -d "fastvlm-local/.downloads"
  cp -R "fastvlm-local/.downloads/llava-fastvithd_0.5b_stage3_llm.fp16/." "$MODEL_DIR/"
fi

if [ ! -f "$NATIVE_MODEL_DIR/model.safetensors" ]; then
  mkdir -p "$NATIVE_MODEL_DIR"
  cp -R "$MODEL_DIR/." "$NATIVE_MODEL_DIR/"
fi

if [ ! -f "$INSIGHTKEEPER_4BIT_DIR/model.safetensors" ]; then
  .venv-fastvlm/bin/python - <<'PY'
from pathlib import Path
from huggingface_hub import snapshot_download
import shutil

snapshot = Path(snapshot_download(
    repo_id="InsightKeeper/FastVLM-0.5B-MLX-4bit",
    allow_patterns=[
        "*.json",
        "*.safetensors",
        "*.py",
        "*.model",
        "*.tiktoken",
        "tokenizer*",
        "vocab.json",
        "merges.txt",
        "fastvithd.mlpackage/**",
    ],
))
target = Path("fastvlm-local/insightkeeper-0.5b-4bit")
if target.exists():
    shutil.rmtree(target)
target.mkdir(parents=True)
for path in snapshot.iterdir():
    destination = target / path.name
    if path.is_dir():
        shutil.copytree(path, destination, symlinks=False)
    else:
        shutil.copy2(path, destination, follow_symlinks=True)
PY
fi

echo "FastVLM official runtime is ready."
