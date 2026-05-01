#!/usr/bin/env python3
from __future__ import annotations

import argparse
import os
import re
import subprocess
import signal
import shutil
import sys
import time
from pathlib import Path
from typing import Protocol


PROJECT_DIR = Path(__file__).resolve().parent
DEFAULT_SCREENSHOT_DIR = Path("~/Pictures/Screenshots").expanduser()
PRESET_MODELS = {
    "fastvlm": str(PROJECT_DIR / "fastvlm-local/0.5b-fp16"),
    "fastvlm-4bit": str(PROJECT_DIR / "fastvlm-local/insightkeeper-0.5b-4bit"),
    "balanced": "mlx-community/SmolVLM-500M-Instruct-4bit",
    "tiny": "mlx-community/SmolVLM-256M-Instruct-4bit",
}
DEFAULT_PRESET = "fastvlm"
FASTVLM_VENV_PYTHON = PROJECT_DIR / ".venv-fastvlm/bin/python"
FASTVLM_VENV_DIR = PROJECT_DIR / ".venv-fastvlm"
DEFAULT_MAX_TOKENS = 32
DEFAULT_DESCRIPTION_TOKENS = 220
MAX_LABEL_WORDS = 8
SCREENSHOT_EXTENSIONS = {".png", ".jpg", ".jpeg", ".heic", ".tiff"}
MACOS_SCREENSHOT_PREFIX = "Screenshot "
BANNED_LABEL_STARTS = {
    "a",
    "an",
    "file",
    "filename",
    "friend",
    "friends",
    "image",
    "me",
    "my",
    "myself",
    "name",
    "our",
    "photo",
    "picture",
    "return",
    "screenshot",
    "the",
    "this",
    "we",
}
FILLER_LABEL_WORDS = {
    "a",
    "an",
    "and",
    "friend",
    "friends",
    "me",
    "my",
    "myself",
    "of",
    "one",
    "other",
    "our",
    "the",
    "we",
    "wearing",
}
VLM_PROMPT = """Create a descriptive filename label for this screenshot.
Return only 4 to 8 lowercase words.
Use visible facts only: object, app, activity, text, or scene detail.
Do not use first person words like me, my, myself, we, our.
Do not guess relationships like friend, coworker, or family.
No punctuation or explanation.
Example: video two people colorful striped shirt"""
DESCRIPTION_PROMPT = """Describe this screenshot in detail for image metadata.
Use visible facts only. Do not identify private people by name.
Mention the apparent app, website, document, video, activity, layout, visible text, colors, objects, people, and notable UI elements when present.
Write one dense paragraph of 3 to 6 sentences. No markdown."""


class Labeler(Protocol):
    def label_for(self, path: Path) -> str:
        pass

    def description_for(self, path: Path) -> str:
        pass


class PlaceholderLabeler:
    def label_for(self, _path: Path) -> str:
        return "screenshot"

    def description_for(self, _path: Path) -> str:
        return "Screenshot captured on this Mac."


class MlxLabeler:
    def __init__(
        self,
        model_name: str,
        max_tokens: int,
        description_tokens: int,
        temperature: float,
    ) -> None:
        os.environ.setdefault("TOKENIZERS_PARALLELISM", "false")

        try:
            from mlx_vlm import apply_chat_template, generate, load
        except ImportError as error:
            raise RuntimeError(
                "mlx-vlm is not installed. Install it with: python3 -m pip install -U mlx-vlm"
            ) from error

        self.model_name = model_name
        self.max_tokens = max_tokens
        self.description_tokens = description_tokens
        self.temperature = temperature
        self._apply_chat_template = apply_chat_template
        self._generate = generate

        print(f"loading MLX VLM: {model_name}", flush=True)
        self.model, self.processor = load(model_name)
        print("MLX VLM ready", flush=True)

    def label_for(self, path: Path) -> str:
        text = self.generate_text(path, VLM_PROMPT, self.max_tokens)
        return clean_model_label(text)

    def description_for(self, path: Path) -> str:
        text = self.generate_text(path, DESCRIPTION_PROMPT, self.description_tokens)
        return clean_description(text)

    def generate_text(self, path: Path, prompt_text: str, max_tokens: int) -> str:
        try:
            prompt = self._apply_chat_template(
                self.processor,
                self.model.config,
                prompt_text,
                num_images=1,
            )
            result = self._generate(
                self.model,
                self.processor,
                prompt=prompt,
                image=[str(path)],
                max_tokens=max_tokens,
                temperature=self.temperature,
                verbose=False,
            )
        except Exception as error:
            print(f"MLX generation failed for {path.name}: {error}", flush=True)
            return ""

        text = result.text if hasattr(result, "text") else str(result)
        return text


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description="Watch for new macOS screenshots and rename them after they finish writing."
    )
    parser.add_argument(
        "--backend",
        choices=("mlx", "placeholder"),
        default="mlx",
        help="labeling backend to use (default: mlx)",
    )
    parser.add_argument(
        "--preset",
        choices=tuple(PRESET_MODELS),
        default=DEFAULT_PRESET,
        help=f"model preset to use when --model is not set (default: {DEFAULT_PRESET})",
    )
    parser.add_argument(
        "--model",
        default=None,
        help="explicit MLX VLM model to use instead of --preset",
    )
    parser.add_argument(
        "--max-tokens",
        type=int,
        default=DEFAULT_MAX_TOKENS,
        help=f"maximum VLM output tokens for the label (default: {DEFAULT_MAX_TOKENS})",
    )
    parser.add_argument(
        "--description-tokens",
        type=int,
        default=DEFAULT_DESCRIPTION_TOKENS,
        help=(
            "maximum VLM output tokens for metadata description "
            f"(default: {DEFAULT_DESCRIPTION_TOKENS})"
        ),
    )
    parser.add_argument(
        "--no-metadata",
        action="store_true",
        help="rename screenshots without writing description/comment metadata",
    )
    parser.add_argument(
        "--temperature",
        type=float,
        default=0.0,
        help="VLM sampling temperature (default: 0.0)",
    )
    parser.add_argument(
        "--dir",
        type=Path,
        default=DEFAULT_SCREENSHOT_DIR,
        help=f"folder to watch (default: {DEFAULT_SCREENSHOT_DIR})",
    )
    parser.add_argument(
        "--include-existing",
        action="store_true",
        help="process matching screenshots already present when the watcher starts",
    )
    parser.add_argument(
        "--interval",
        type=float,
        default=1.0,
        help="seconds between folder scans (default: 1.0)",
    )
    return parser.parse_args()


def make_labeler(args: argparse.Namespace) -> Labeler:
    if args.backend == "placeholder":
        return PlaceholderLabeler()

    model_name = args.model or PRESET_MODELS[args.preset]
    return MlxLabeler(
        model_name=model_name,
        max_tokens=args.max_tokens,
        description_tokens=args.description_tokens,
        temperature=args.temperature,
    )


def ensure_runtime(args: argparse.Namespace) -> None:
    if args.backend != "mlx":
        return

    model_name = args.model or PRESET_MODELS[args.preset]
    needs_fastvlm_runtime = "fastvlm" in model_name.lower()
    already_in_fastvlm_venv = Path(sys.prefix).resolve() == FASTVLM_VENV_DIR.resolve()

    if needs_fastvlm_runtime and not FASTVLM_VENV_PYTHON.exists():
        print(
            "FastVLM runtime is not set up. Run ./setup_fastvlm_official.sh first.",
            file=sys.stderr,
        )
        raise SystemExit(2)

    if needs_fastvlm_runtime and FASTVLM_VENV_PYTHON.exists() and not already_in_fastvlm_venv:
        os.environ.setdefault("TOKENIZERS_PARALLELISM", "false")
        os.execv(
            str(FASTVLM_VENV_PYTHON),
            [str(FASTVLM_VENV_PYTHON), str(Path(__file__).resolve()), *sys.argv[1:]],
        )


def is_candidate(path: Path) -> bool:
    return (
        path.is_file()
        and path.suffix.lower() in SCREENSHOT_EXTENSIONS
        and path.name.startswith(MACOS_SCREENSHOT_PREFIX)
    )


def candidate_paths(folder: Path) -> set[Path]:
    return {path for path in folder.iterdir() if is_candidate(path)}


def wait_until_stable(path: Path, timeout: float = 15.0) -> bool:
    deadline = time.monotonic() + timeout
    previous: tuple[int, int] | None = None
    stable_checks = 0

    while time.monotonic() < deadline:
        try:
            stat = path.stat()
        except FileNotFoundError:
            return False

        current = (stat.st_size, stat.st_mtime_ns)
        if current == previous and stat.st_size > 0:
            stable_checks += 1
            if stable_checks >= 2:
                return True
        else:
            stable_checks = 0
            previous = current

        time.sleep(0.35)

    return False


def slugify(value: str) -> str:
    value = value.lower()
    value = re.sub(r"[^a-z0-9]+", "-", value)
    return value.strip("-") or "screenshot"


def clean_model_label(value: str) -> str:
    label = value.strip().splitlines()[0] if value.strip() else ""
    label = re.sub(
        r"^(?:here(?:'s| is)\s+)?(?:the\s+)?(?:file\s*name|filename|name)(?:\s+is)?\s*[:\-]?\s*",
        "",
        label,
        flags=re.IGNORECASE,
    )
    label = re.sub(
        r"^(?:the|this|a|an)\s+(?:image|screenshot|picture|photo|frame)\s+"
        r"(?:(?:depicts|shows|features|contains)|(?:appears\s+to\s+show)|(?:is\s+(?:a|an)?\s*(?:screenshot|image|picture|photo)?\s*(?:of)?))\s+",
        "",
        label,
        flags=re.IGNORECASE,
    )
    label = re.sub(r"^(?:a|an|the)\s+", "", label, flags=re.IGNORECASE)
    label = label.strip("`'\".:-_ ")
    label = re.split(r"[;.!?]", label, maxsplit=1)[0]
    words = re.findall(r"[A-Za-z0-9]+", label.lower())
    words = drop_filler_words(words)[:MAX_LABEL_WORDS]

    if not is_usable_label(words):
        return "screenshot"

    return " ".join(words)


def clean_description(value: str) -> str:
    description = value.strip()
    description = re.sub(r"^description\s*:\s*", "", description, flags=re.IGNORECASE)
    description = re.sub(r"\s+", " ", description)
    return description.strip("`'\" ")


def drop_filler_words(words: list[str]) -> list[str]:
    filtered = [word for word in words if word not in FILLER_LABEL_WORDS]
    return filtered if len(filtered) >= 2 else words


def is_usable_label(words: list[str]) -> bool:
    if len(words) < 2:
        return False

    numeric_words = sum(word.isdigit() for word in words)
    if numeric_words >= 3 or numeric_words / len(words) > 0.5:
        return False

    if words[0] in BANNED_LABEL_STARTS:
        return False

    return True


def write_metadata(path: Path, description: str) -> None:
    if not description:
        return

    exiftool = shutil.which("exiftool")
    if exiftool is None:
        print("metadata skipped: exiftool is not installed", flush=True)
        return

    command = [
        exiftool,
        "-overwrite_original",
        "-P",
        f"-EXIF:ImageDescription={description}",
        f"-IFD0:ImageDescription={description}",
        f"-IPTC:Caption-Abstract={description}",
        f"-XMP:Description={description}",
        f"-XMP:Title={path.stem}",
        f"-PNG:Description={description}",
        f"-PNG:Comment={description}",
        str(path),
    ]

    result = subprocess.run(command, capture_output=True, text=True)
    if result.returncode != 0:
        message = (result.stderr or result.stdout).strip()
        print(f"metadata write failed for {path.name}: {message}", flush=True)


def next_available_path(folder: Path, stem: str, suffix: str) -> Path:
    candidate = folder / f"{stem}{suffix}"
    counter = 2

    while candidate.exists():
        candidate = folder / f"{stem}-{counter}{suffix}"
        counter += 1

    return candidate


def rename_screenshot(
    path: Path,
    labeler: Labeler,
    write_description_metadata: bool,
) -> Path | None:
    if not wait_until_stable(path):
        print(f"skipped unstable file: {path.name}", flush=True)
        return None

    label = slugify(labeler.label_for(path))
    stem = label
    target = next_available_path(path.parent, stem, path.suffix.lower())

    description = ""
    if write_description_metadata:
        description = labeler.description_for(path)
        write_metadata(path, description)

    path.rename(target)
    if write_description_metadata and description:
        write_metadata(target, description)

    return target


def install_signal_handlers() -> None:
    def handle_stop(_signum: int, _frame: object) -> None:
        print("\nstopping watcher", flush=True)
        raise SystemExit(0)

    signal.signal(signal.SIGINT, handle_stop)
    signal.signal(signal.SIGTERM, handle_stop)


def main() -> int:
    args = parse_args()
    ensure_runtime(args)
    folder = args.dir.expanduser().resolve()

    if not folder.exists():
        print(f"watch folder does not exist: {folder}", file=sys.stderr)
        return 2

    install_signal_handlers()
    labeler = make_labeler(args)

    seen = set() if args.include_existing else candidate_paths(folder)
    print(f"watching {folder}", flush=True)
    print("waiting for new screenshots...", flush=True)

    while True:
        current = candidate_paths(folder)
        for path in sorted(current - seen):
            renamed = rename_screenshot(
                path,
                labeler,
                write_description_metadata=not args.no_metadata,
            )
            if renamed is not None:
                print(f"renamed: {path.name} -> {renamed.name}", flush=True)

        seen = candidate_paths(folder)
        time.sleep(args.interval)


if __name__ == "__main__":
    raise SystemExit(main())
