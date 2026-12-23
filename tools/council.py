#!/usr/bin/env python3
"""
Local Multi-Model LLM Council for factorio-step-sequencer.

Runs a 3-stage Karpathy-style LLM Council across OpenAI + Anthropic (+ optional Gemini):
  Stage 1: Parallel independent code review (grounded in AGENTS.md & docs/architecture.md)
  Stage 2: Anonymized blind peer review (Reviewer A / B / C cross-critique)
  Stage 3: Chairman synthesis into a ranked, actionable Markdown report

Supports BOTH:
  - Direct API keys (OPENAI_API_KEY, ANTHROPIC_API_KEY, optional GEMINI_API_KEY)
    via pure Python stdlib (zero pip dependencies), OR
  - Consumer subscription CLIs (`codex` for ChatGPT Plus/Pro, `claude` for Claude Pro/Max)

Secrets are NEVER logged or written to output files. Put API keys in your shell env or
in a gitignored `.env.council` file in the repo root.
"""

import argparse
import base64
import concurrent.futures
import datetime
import json
import os
import pathlib
import random
import shutil
import subprocess
import sys
import tempfile
import urllib.error
import urllib.request

REPO_ROOT = pathlib.Path(__file__).resolve().parent.parent
OUT_DIR = REPO_ROOT / "tools" / "council_out"

SYSTEM_PROMPT = """You are a senior Factorio 2.0/2.1 Lua mod engineer and performance specialist
serving on a multi-model code review council for the `step-sequencer` mod.

Review strictly against the project's AGENTS.md and docs/architecture.md invariants:
- Factorio 2.0/2.1 APIs only (storage, entity.get_signal, defines.wire_connector_id.*).
- Hot-path UPS & zero-allocation on_tick discipline (no get_signals(), no per-tick table churn).
- Multiplayer / save-load determinism (no pairs() order side effects, clean migrations).
- Respect v1 scope guardrails (do NOT propose companion entities, scripting, or scope creep).

Be concrete, cite exact file paths and line numbers/functions, and rank findings by impact:
[CRITICAL], [PERF], [CORRECTNESS], [POLISH]. Omit nitpicks that don't measurably improve
correctness, UPS, or clarity."""


def load_dotenv(path: pathlib.Path) -> None:
    """Loads KEY=VALUE pairs from a local .env file into os.environ (without overwriting)."""
    if not path.is_file():
        return
    for raw_line in path.read_text(encoding="utf-8").splitlines():
        line = raw_line.strip()
        if not line or line.startswith("#") or "=" not in line:
            continue
        key, val = line.split("=", 1)
        key = key.strip()
        val = val.strip().strip('"').strip("'")
        if key and key not in os.environ:
            os.environ[key] = val


MAX_FILE_CHARS = 100000


def read_numbered_file(path: pathlib.Path, start_line: int | None = None, end_line: int | None = None) -> str:
    if not path.is_file():
        raise FileNotFoundError(f"Target file not found: {path}")
    raw_lines = path.read_text(encoding="utf-8", errors="replace").splitlines()
    lo = max(1, start_line or 1)
    hi = min(len(raw_lines), end_line or len(raw_lines))
    numbered = "\n".join(f"{idx}: {raw_lines[idx - 1]}" for idx in range(lo, hi + 1))
    if len(numbered) > MAX_FILE_CHARS:
        raise ValueError(
            f"File {path} ({len(numbered):,} chars) exceeds MAX_FILE_CHARS={MAX_FILE_CHARS:,}; "
            "pass a line range like path:1-800 instead of silently truncating."
        )
    return numbered


def read_text_clipped(path: pathlib.Path, max_chars: int = 24000) -> str:
    if not path.is_file():
        return ""
    text = path.read_text(encoding="utf-8", errors="replace")
    if len(text) > max_chars:
        raise ValueError(f"Context doc {path} ({len(text):,} chars) exceeds max_chars={max_chars:,}")
    return text


def parse_file_spec(spec: str) -> tuple[str, int | None, int | None]:
    """Parses 'path/to/file.lua' or 'path/to/file.lua:100-400'."""
    if ":" in spec:
        rel, rng = spec.rsplit(":", 1)
        if "-" in rng:
            a, b = rng.split("-", 1)
            if a.isdigit() and b.isdigit():
                return rel, int(a), int(b)
    return spec, None, None


def gather_target_material(args) -> tuple[str, str]:
    """Collects either a git commit/range diff or explicit line-numbered file contents."""
    parts = []
    label = "review"

    if args.range:
        label = args.range.replace("..", "_to_").replace("/", "_")
        res = subprocess.run(
            ["git", "diff", args.range, "--", "*.lua", "info.json"],
            cwd=REPO_ROOT, capture_output=True, text=True, check=True,
        )
        parts.append(f"### Git Diff (`{args.range}`)\n```diff\n{res.stdout}\n```")
    elif args.commit:
        label = args.commit
        res = subprocess.run(
            ["git", "show", "--stat", "--patch", args.commit, "--", "*.lua", "info.json"],
            cwd=REPO_ROOT, capture_output=True, text=True, check=True,
        )
        parts.append(f"### Git Commit (`{args.commit}`)\n```diff\n{res.stdout}\n```")

    if args.files:
        if label == "review":
            label = "_".join(pathlib.Path(parse_file_spec(f)[0]).stem for f in args.files[:3])
        for spec in args.files:
            rel, start_l, end_l = parse_file_spec(spec)
            fp = (REPO_ROOT / rel).resolve()
            content = read_numbered_file(fp, start_l, end_l)
            header = f"`{rel}` (lines {start_l}–{end_l})" if start_l else f"`{rel}`"
            parts.append(f"### File: {header}\n```lua\n{content}\n```")

    if not parts:
        # Default: review core runtime + lib files
        default_files = [
            "control.lua",
            "scripts/runtime.lua",
            "scripts/led.lua",
            "scripts/lib/evaluator.lua",
            "scripts/lib/buckets.lua",
            "scripts/lib/config.lua",
        ]
        label = "core_runtime"
        for rel in default_files:
            fp = REPO_ROOT / rel
            if fp.is_file():
                parts.append(f"### File: `{rel}`\n```lua\n{read_numbered_file(fp)}\n```")

    return label, "\n\n".join(parts)


def build_context_block() -> str:
    agents = read_text_clipped(REPO_ROOT / "AGENTS.md", 32000)
    arch = read_text_clipped(REPO_ROOT / "docs" / "architecture.md", 32000)
    return (
        "## Project Rules (`AGENTS.md`)\n" + agents
        + "\n\n## Architecture & Invariants (`docs/architecture.md`)\n" + arch
    )


def http_json(url: str, headers: dict, payload: dict, timeout: int = 180) -> dict:
    data = json.dumps(payload).encode("utf-8")
    req = urllib.request.Request(url, data=data, headers=headers, method="POST")
    try:
        with urllib.request.urlopen(req, timeout=timeout) as resp:
            return json.loads(resp.read().decode("utf-8"))
    except urllib.error.HTTPError as e:
        body = e.read().decode("utf-8", errors="replace")
        raise RuntimeError(f"HTTP {e.code} from {url}: {body[:400]}") from e


def call_openai_api(
    prompt: str, model: str, effort: str = "max", images: list[str] | None = None
) -> str:
    api_key = os.environ.get("OPENAI_API_KEY", "").strip()
    if not api_key:
        raise RuntimeError("OPENAI_API_KEY is not set")
    # OpenAI Chat Completions accepts low|medium|high|xhigh (map 'max' -> 'high' for broad compatibility)
    api_effort = "high" if effort in ("max", "xhigh") else effort
    if images:
        user_content: object = [{"type": "text", "text": prompt}]
        for img_path in images:
            p = pathlib.Path(img_path)
            b64 = base64.b64encode(p.read_bytes()).decode("ascii")
            ext = p.suffix.lower().lstrip(".")
            mime = "image/jpeg" if ext in ("jpg", "jpeg") else "image/png"
            user_content.append({
                "type": "image_url",
                "image_url": {"url": f"data:{mime};base64,{b64}", "detail": "high"},
            })
    else:
        user_content = prompt
    payload = {
        "model": model,
        "messages": [
            {"role": "system", "content": SYSTEM_PROMPT},
            {"role": "user", "content": user_content},
        ],
    }
    if api_effort:
        payload["reasoning_effort"] = api_effort
    try:
        resp = http_json(
            "https://api.openai.com/v1/chat/completions",
            headers={
                "Authorization": f"Bearer {api_key}",
                "Content-Type": "application/json",
            },
            payload=payload,
            timeout=600,
        )
    except RuntimeError as exc:
        if "reasoning_effort" in str(exc):
            payload.pop("reasoning_effort", None)
            resp = http_json(
                "https://api.openai.com/v1/chat/completions",
                headers={
                    "Authorization": f"Bearer {api_key}",
                    "Content-Type": "application/json",
                },
                payload=payload,
                timeout=600,
            )
        else:
            raise
    return resp["choices"][0]["message"]["content"].strip()


def call_anthropic_api(prompt: str, model: str) -> str:
    api_key = os.environ.get("ANTHROPIC_API_KEY", "").strip()
    if not api_key:
        raise RuntimeError("ANTHROPIC_API_KEY is not set")
    resp = http_json(
        "https://api.anthropic.com/v1/messages",
        headers={
            "x-api-key": api_key,
            "anthropic-version": "2023-06-01",
            "Content-Type": "application/json",
        },
        payload={
            "model": model,
            "max_tokens": 4096,
            "system": SYSTEM_PROMPT,
            "messages": [{"role": "user", "content": prompt}],
        },
    )
    blocks = [b.get("text", "") for b in resp.get("content", []) if b.get("type") == "text"]
    return "\n".join(blocks).strip()


def call_gemini_api(prompt: str, model: str) -> str:
    api_key = os.environ.get("GEMINI_API_KEY", "").strip()
    if not api_key:
        raise RuntimeError("GEMINI_API_KEY is not set")
    url = f"https://generativelanguage.googleapis.com/v1beta/models/{model}:generateContent?key={api_key}"
    resp = http_json(
        url,
        headers={"Content-Type": "application/json"},
        payload={
            "system_instruction": {"parts": [{"text": SYSTEM_PROMPT}]},
            "contents": [{"parts": [{"text": prompt}]}],
        },
    )
    parts = resp["candidates"][0]["content"]["parts"]
    return "\n".join(p.get("text", "") for p in parts).strip()


def call_claude_cli(
    prompt: str,
    model: str | None,
    images: list[str] | None = None,
    read_only_repo: bool = False,
    effort: str = "max",
) -> str:
    claude_bin = shutil.which("claude") or str(pathlib.Path.home() / ".local" / "bin" / "claude")
    cmd = [claude_bin, "-p", "--output-format", "text"]
    if model:
        cmd.extend(["--model", model])
    if effort:
        cmd.extend(["--effort", effort])
    if read_only_repo or images:
        cmd.extend(["--allowedTools", "Read,Glob,Grep" if read_only_repo else "Read"])
        if images:
            extra_dirs = sorted({str(pathlib.Path(img).resolve().parent) for img in images})
            for d in extra_dirs:
                cmd.extend(["--add-dir", d])
    else:
        cmd.extend(["--tools", ""])
    img_note = ""
    if images:
        listed = "\n".join(f"- {pathlib.Path(img).resolve()}" for img in images)
        img_note = f"\n\n## Attached Images (MUST inspect using the Read tool before reviewing)\n{listed}\n"
    full_prompt = f"{SYSTEM_PROMPT}\n\n---\n\n{prompt}{img_note}"
    res = subprocess.run(
        cmd, cwd=REPO_ROOT, input=full_prompt, capture_output=True, text=True, timeout=600, check=True
    )
    return res.stdout.strip()


def call_codex_cli(
    prompt: str,
    model: str | None,
    images: list[str] | None = None,
    read_only_repo: bool = False,
    effort: str = "max",
) -> str:
    codex_bin = shutil.which("codex") or str(pathlib.Path.home() / ".local" / "bin" / "codex")
    with tempfile.NamedTemporaryFile(suffix=".md", delete=False) as tf:
        out_file = tf.name
    try:
        cmd = [
            codex_bin, "exec",
            "-s", "read-only",
            "-C", str(REPO_ROOT),
            "-c", 'approval_policy="never"',
            "-c", f'model_reasoning_effort="{effort}"',
            "--ephemeral",
            "-o", out_file,
        ]
        if model:
            cmd.extend(["-m", model])
        if images:
            for img in images:
                cmd.extend(["-i", str(pathlib.Path(img).resolve())])
        cmd.append("-")
        full_prompt = f"{SYSTEM_PROMPT}\n\n---\n\n{prompt}"
        res = subprocess.run(
            cmd, cwd=REPO_ROOT, input=full_prompt, capture_output=True, text=True, timeout=600
        )
        if res.returncode != 0:
            err = (res.stderr or res.stdout or "").strip()
            raise RuntimeError(f"codex exec failed ({res.returncode}): {err[-500:]}")
        text = pathlib.Path(out_file).read_text(encoding="utf-8", errors="replace").strip()
        return text or res.stdout.strip()
    finally:
        if os.path.exists(out_file):
            os.remove(out_file)


def call_gemini_cli(prompt: str, model: str | None = None) -> str:
    gemini_bin = shutil.which("gemini") or str(pathlib.Path.home() / ".local" / "bin" / "gemini")
    cmd = [gemini_bin, "-p", ""]
    if model:
        cmd.extend(["-m", model])
    full_prompt = f"{SYSTEM_PROMPT}\n\n---\n\n{prompt}"
    res = subprocess.run(
        cmd, cwd=REPO_ROOT, input=full_prompt, capture_output=True, text=True, timeout=600, check=True
    )
    return res.stdout.strip()


def detect_members(args) -> list[dict]:
    """Builds the active council roster based on --backend and available keys/CLIs."""
    members = []
    backend = args.backend
    read_repo = bool(args.repo_access)
    effort = args.effort

    # Ensure ~/.local/bin is checked even when launched from minimal shells
    local_bin = pathlib.Path.home() / ".local" / "bin"
    codex_path = shutil.which("codex") or (str(local_bin / "codex") if (local_bin / "codex").is_file() else None)
    claude_path = shutil.which("claude") or (str(local_bin / "claude") if (local_bin / "claude").is_file() else None)
    gemini_path = shutil.which("gemini") or (str(local_bin / "gemini") if (local_bin / "gemini").is_file() else None)

    # OpenAI
    if backend in ("auto", "api") and os.environ.get("OPENAI_API_KEY"):
        members.append({
            "name": f"OpenAI ({args.openai_model}, effort={effort})",
            "fn": lambda p, imgs=None, repo=False, m=args.openai_model, e=effort: call_openai_api(
                p, m, effort=e, images=imgs
            ),
            "mode": "api",
        })
    elif backend in ("auto", "cli") and codex_path:
        members.append({
            "name": f"OpenAI Codex CLI ({args.openai_cli_model or 'default'}, effort={effort})",
            "fn": lambda p, imgs=None, repo=read_repo, m=args.openai_cli_model, e=effort: call_codex_cli(
                p, m, images=imgs, read_only_repo=repo, effort=e
            ),
            "mode": "cli",
        })

    # Anthropic
    if backend in ("auto", "api") and os.environ.get("ANTHROPIC_API_KEY"):
        members.append({
            "name": f"Anthropic ({args.claude_model})",
            "fn": lambda p, imgs=None, repo=False, m=args.claude_model: call_anthropic_api(p, m),
            "mode": "api",
        })
    elif backend in ("auto", "cli") and claude_path:
        members.append({
            "name": f"Claude Code CLI ({args.claude_cli_model or 'default'}, effort={effort})",
            "fn": lambda p, imgs=None, repo=read_repo, m=args.claude_cli_model, e=effort: call_claude_cli(
                p, m, images=imgs, read_only_repo=repo, effort=e
            ),
            "mode": "cli",
        })

    # Gemini (API key, or local `gemini` CLI if installed)
    if backend in ("auto", "api") and os.environ.get("GEMINI_API_KEY"):
        members.append({
            "name": f"Gemini ({args.gemini_model})",
            "fn": lambda p, imgs=None, repo=False, m=args.gemini_model: call_gemini_api(p, m),
            "mode": "api",
        })
    elif backend in ("auto", "cli") and gemini_path:
        members.append({
            "name": f"Gemini CLI ({args.gemini_model})",
            "fn": lambda p, imgs=None, repo=False, m=args.gemini_model: call_gemini_cli(p, m),
            "mode": "cli",
        })

    return members


def run_parallel(members: list[dict], prompt_builder, images: list[str] | None = None, allow_repo: bool = False) -> dict[str, str]:
    results = {}
    with concurrent.futures.ThreadPoolExecutor(max_workers=len(members)) as pool:
        futures = {pool.submit(m["fn"], prompt_builder(m), images, allow_repo): m["name"] for m in members}
        for fut in concurrent.futures.as_completed(futures):
            name = futures[fut]
            try:
                results[name] = fut.result()
            except Exception as exc:
                results[name] = f"[ERROR from {name}: {exc}]"
    return results


def main() -> int:
    load_dotenv(REPO_ROOT / ".env.council")

    parser = argparse.ArgumentParser(description="Run a local multi-model LLM Council code review.")
    parser.add_argument("--backend", choices=("auto", "api", "cli"), default="auto",
                        help="auto: use API keys if set, else fall back to claude/codex CLIs")
    parser.add_argument("--commit", help="Review a single git commit hash (e.g. 9caa71d)")
    parser.add_argument("--range", help="Review a git commit range (e.g. 2ca6371..9caa71d)")
    parser.add_argument("--files", nargs="+", help="Review specific workspace file paths")
    parser.add_argument("--prompt-file", help="Path to a custom Markdown prompt file for Stage 1")
    parser.add_argument("--images", nargs="+", help="Optional image paths to attach/expose for visual review (CLI mode)")
    parser.add_argument("--repo-access", action="store_true", help="Allow CLI agents read-only repo file inspection")
    parser.add_argument("--label", help="Optional label for the saved report filename")
    parser.add_argument("--question", help="Ask the council a direct question (skips default full-code dump unless --files/--commit/--range is also given)")
    parser.add_argument("--focus", default="UPS hot-path efficiency, Factorio 2.1 correctness, determinism, and code clarity",
                        help="Review focus rubric")
    parser.add_argument("--openai-model", default=os.environ.get("COUNCIL_OPENAI_MODEL", "gpt-6-luna"),
                        help="OpenAI API model ID (default: gpt-6-luna)")
    parser.add_argument("--claude-model", default=os.environ.get("COUNCIL_CLAUDE_MODEL", "claude-opus-5-6"),
                        help="Anthropic API model ID (default: claude-opus-5-6)")
    parser.add_argument("--gemini-model", default=os.environ.get("COUNCIL_GEMINI_MODEL", "gemini-2.5-pro"),
                        help="Optional Gemini API model ID (default: gemini-2.5-pro)")
    parser.add_argument("--openai-cli-model", default=os.environ.get("COUNCIL_OPENAI_MODEL", "gpt-6-luna"),
                        help="Model for `codex exec -m` (default: gpt-6-luna)")
    parser.add_argument("--claude-cli-model", default=os.environ.get("COUNCIL_CLAUDE_MODEL", "claude-opus-5-6"),
                        help="Model for `claude -p --model` (default: claude-opus-5-6)")
    parser.add_argument("--effort", choices=("low", "medium", "high", "xhigh", "max"), default="max",
                        help="Thinking/reasoning effort for Claude & Codex CLIs (default: max)")
    parser.add_argument("--extra-review", action="append", default=[],
                        help="Include an external pre-written Stage 1 review (e.g. 'Gemini (Antigravity):/path/to/review.md') shuffled & anonymized alongside CLI reviewers")
    parser.add_argument("--skip-peer-review", action="store_true", help="Only run Stage 1 parallel reviews")
    parser.add_argument("--blind", action=argparse.BooleanOptionalAction, default=True,
                        help="Obfuscate reviewer identities (Reviewer A/B/...) in output and logs; write reveal map to .key.json (default: True)")
    parser.add_argument("--dry-run", action="store_true", help="Check detected providers & prompt size without calling models")
    args = parser.parse_args()

    members = detect_members(args)
    target_material = ""
    if args.prompt_file:
        label = args.label or pathlib.Path(args.prompt_file).stem
        stage1_prompt = pathlib.Path(args.prompt_file).read_text(encoding="utf-8")
        if args.files or args.commit or args.range:
            _, target_material = gather_target_material(args)
            stage1_prompt = f"{stage1_prompt}\n\n## Attached Source Material (Line-Numbered)\n{target_material}"
    elif args.question and not (args.commit or args.range or args.files):
        label = args.label or "question"
        stage1_prompt = (
            f"## Question\n{args.question}\n\n"
            "## Instructions (Stage 1 — Independent Answer)\n"
            "Provide a clear, concise, well-reasoned answer."
        )
    else:
        label, target_material = gather_target_material(args)
        if args.label:
            label = args.label
        context_block = build_context_block()
        q_block = f"\n\n## Specific Question\n{args.question}" if args.question else ""
        stage1_prompt = (
            f"{context_block}\n\n"
            f"## Review Focus\n{args.focus}{q_block}\n\n"
            f"## Material Under Review (Line-Numbered)\n{target_material}\n\n"
            "## Instructions (Stage 1 — Independent Review)\n"
            "Identify concrete bugs, UPS/allocation hotspots, determinism risks, dead code, or structural simplifications.\n"
            "Output up to 12 atomic proposals (`[P1]`..`[P12]`), each with: Category (`CRITICAL|CORRECTNESS|PERF|DEDUP|CLARITY|DEAD_CODE`), "
            "Location (`file:start-end`), exact `Before` and `After` snippets, Benefit, and Risk/Verification check. Do NOT rewrite entire files."
        )

    # Parse any pre-written external Stage 1 reviews (e.g. Gemini from Antigravity)
    extra_entries = []
    for spec in args.extra_review:
        if ":" not in spec:
            raise ValueError(f"--extra-review must be 'Label:/path/to/file.md', got: {spec}")
        ext_name, ext_path = spec.split(":", 1)
        ext_text = pathlib.Path(ext_path).read_text(encoding="utf-8").strip()
        extra_entries.append({"name": ext_name.strip(), "text": ext_text, "mode": "external"})

    all_participants = list(members) + extra_entries

    if args.dry_run:
        print("=== COUNCIL DRY RUN ===")
        print(f"Target label  : {label}")
        print(f"Prompt length : {len(stage1_prompt):,} chars")
        print(f"Effort level  : {args.effort}")
        print(f"Blind mode    : {args.blind}")
        if args.blind:
            print(f"Detected panel: {len(all_participants)} member(s) (identities obfuscated; use --no-blind to show)")
        else:
            print(f"Detected panel: {[m['name'] + ' [' + m['mode'] + ']' for m in all_participants] or 'NONE'}")
        if not all_participants:
            print("Hint: set OPENAI_API_KEY / ANTHROPIC_API_KEY in `.env.council` (or install `codex` / `claude` CLIs).")
        return 0

    if not all_participants:
        print("Error: No providers detected. Set OPENAI_API_KEY and/or ANTHROPIC_API_KEY in `.env.council`, "
              "or install and sign in to `codex` / `claude` CLIs.", file=sys.stderr)
        return 1

    # Shuffle order across ALL participants (including Gemini extra-review) so Reviewer A/B/C has zero position bias
    if args.blind:
        random.shuffle(all_participants)

    anon_labels = [f"Reviewer {chr(65 + i)}" for i in range(len(all_participants))]
    name_to_anon = {m["name"]: anon_labels[i] for i, m in enumerate(all_participants)}

    print(f"[Stage 1] Running parallel independent review across {len(members)} live model(s) (+ {len(extra_entries)} pre-written)...")
    stage1_raw = run_parallel(members, lambda _m: stage1_prompt, images=args.images, allow_repo=bool(args.repo_access)) if members else {}
    for ext in extra_entries:
        stage1_raw[ext["name"]] = ext["text"]

    # Anonymize Stage 1 outputs for Stage 2 blind peer review
    anon_block = "\n\n---\n\n".join(
        f"### {name_to_anon[m['name']]}\n\n{stage1_raw[m['name']]}"
        for m in all_participants
    )

    live_ok = [m for m in members if not stage1_raw[m["name"]].startswith("[ERROR from ")]
    total_ok = [m for m in all_participants if not stage1_raw[m["name"]].startswith("[ERROR from ")]
    stage2_raw = {}
    if not args.skip_peer_review and len(live_ok) >= 1 and len(total_ok) >= 2:
        print(f"[Stage 2] Running anonymized blind peer review across {len(live_ok)} model(s)...")
        source_ref = f"\n\n## Source Material Under Review (Line-Numbered)\n{target_material}" if target_material else ""
        stage2_prompt = (
            f"## Review Focus\n{args.focus}{source_ref}\n\n"
            f"## Anonymized Stage 1 Reviews\n{anon_block}\n\n"
            "## Instructions (Stage 2 — Blind Peer Critique)\n"
            "Critique ALL anonymized reviews above against the actual source without knowing who wrote which:\n"
            "1. Tag each major proposal `[KEEP]` (strong consensus), `[CHALLENGE]` (flawed, risky, or false positive), "
            "or `[DROP]` (bikeshedding / scope creep).\n"
            "2. Note any important issue ALL reviewers missed.\n"
            "3. Produce your Top 5 ranked changes that would deliver the highest real-world quality or UPS gain."
        )
        stage2_raw = run_parallel(live_ok, lambda _m: stage2_prompt, images=None, allow_repo=False)

    chairman_synthesis = ""
    chairman = None
    if stage2_raw and live_ok:
        chairman = random.choice(live_ok) if args.blind else live_ok[0]
        chair_display = "Chairman (obfuscated)" if args.blind else chairman["name"]
        print(f"[Stage 3] Running Chairman synthesis ({chair_display})...")
        critique_block = "\n\n---\n\n".join(
            f"### Critique by {name_to_anon[m['name']]}\n\n{stage2_raw[m['name']]}"
            for m in live_ok
        )
        stage3_prompt = (
            f"## Stage 1 Anonymized Reviews\n{anon_block}\n\n"
            f"## Stage 2 Blind Critiques\n{critique_block}\n\n"
            "## Instructions (Stage 3 — Chairman Consensus Verdict)\n"
            "Synthesize a single, concise, consensus-ranked action list:\n"
            "- **Consensus Changes (Apply):** Backed by multiple reviewers and surviving critique.\n"
            "- **Contested / Needs Benchmark or Human Decision:** Explain both sides concisely.\n"
            "- **Rejected / Out of Scope:** Briefly list dropped ideas and why.\n"
            "Do not invent new requirements beyond AGENTS.md."
        )
        try:
            chairman_synthesis = chairman["fn"](stage3_prompt, None, False)
        except Exception as exc:
            chairman_synthesis = f"[ERROR in Stage 3 synthesis: {exc}]"

    OUT_DIR.mkdir(parents=True, exist_ok=True)
    ts = datetime.datetime.now().strftime("%Y%m%d_%H%M%S")
    out_path = OUT_DIR / f"{ts}_{label}.md"
    key_path = OUT_DIR / f"{ts}_{label}.key.json"

    def display_heading(m: dict) -> str:
        if args.blind:
            return name_to_anon[m["name"]]
        return f"{m['name']} (`{name_to_anon[m['name']]}`)"

    panel_summary = (
        ", ".join(name_to_anon[m["name"]] for m in all_participants) + " (double-blind; reveal key stored separately)"
        if args.blind
        else ", ".join(m["name"] for m in all_participants)
    )

    sections = [
        f"# Multi-Model Council Review — `{label}`",
        f"- **Date:** {datetime.datetime.now().isoformat(timespec='seconds')}",
        f"- **Panel:** {panel_summary}",
        f"- **Effort:** `{args.effort}`",
        f"- **Focus:** {args.focus}",
    ]
    if chairman_synthesis:
        sections.append("## Stage 3 — Consensus Verdict\n\n" + chairman_synthesis)
    sections.append("## Stage 1 — Independent Reviews\n\n" + "\n\n---\n\n".join(
        f"### {display_heading(m)}\n\n{stage1_raw[m['name']]}" for m in all_participants
    ))
    if stage2_raw:
        sections.append("## Stage 2 — Anonymized Peer Critiques\n\n" + "\n\n---\n\n".join(
            f"### {display_heading(m)}\n\n{stage2_raw[m['name']]}" for m in live_ok
        ))

    out_path.write_text("\n\n".join(sections) + "\n", encoding="utf-8")
    if args.blind:
        reveal = {name_to_anon[m["name"]]: m["name"] for m in all_participants}
        if chairman:
            reveal["Chairman"] = f"{name_to_anon[chairman['name']]} ({chairman['name']})"
        key_path.write_text(json.dumps(reveal, indent=2) + "\n", encoding="utf-8")
        print(f"\nBlind council report written to: {out_path}")
        print(f"Reveal key (do not open before synthesis): {key_path}")
    else:
        print(f"\nCouncil report written to: {out_path}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
