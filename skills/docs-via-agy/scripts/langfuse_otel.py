#!/usr/bin/env python3
"""claude-code-kit: send traces to Langfuse over OTLP (OpenTelemetry), without Langfuse SDK internals.

Commands:
  stop-hook        Claude Code Stop hook: reads the JSON payload from stdin, reads the transcript from the
                   previous byte offset; each turn (user prompt → final answer) becomes one trace
                   "Claude Code - Turn N" (a generation per model message, a tool span per tool call).
  agy              Record one trace for one agy call (skills fe-via-agy / dual-brainstorm / docs-via-agy).
  check            Check host + keys (GET /api/public/projects), standard library only.

Active when TRACE_TO_LANGFUSE=true and LANGFUSE_PUBLIC_KEY, LANGFUSE_SECRET_KEY, LANGFUSE_BASE_URL are set
(Claude Code passes the "env" block of settings.json to hooks and Bash commands). Any error is only logged
(~/.claude/state/claude-code-kit-langfuse.log) and the exit code is 0, so Claude Code is never blocked.

Run: uv run --no-project --with "opentelemetry-sdk>=1.20,<2" \
        --with "opentelemetry-exporter-otlp-proto-http>=1.20,<2" python langfuse_otel.py <command>
There are 4 identical copies of this file: hooks/ and each skill's scripts/ (checked by the tests).
"""
from __future__ import annotations

import argparse
import base64
import json
import os
import sys
import time
import traceback
import urllib.request
from datetime import datetime
from pathlib import Path

STATE_DIR = Path(os.environ.get("CLAUDE_CONFIG_DIR", Path.home() / ".claude")) / "state"
LOG_FILE = STATE_DIR / "claude-code-kit-langfuse.log"
STATE_FILE = STATE_DIR / "claude-code-kit-langfuse.json"
LOCK_FILE = STATE_DIR / "claude-code-kit-langfuse.lock"
# Some hosts (e.g. behind Cloudflare) block the default "Python-urllib" User-Agent → 403: always set our own.
USER_AGENT = "claude-code-kit/1.0"
MAX_CHARS = int(os.environ.get("LANGFUSE_MAX_CHARS", "20000") or 20000)
DEBUG = os.environ.get("LANGFUSE_DEBUG", "").lower() == "true"


# ---------------------------------------------------------------- helpers
def log(msg: str) -> None:
    try:
        STATE_DIR.mkdir(parents=True, exist_ok=True)
        with LOG_FILE.open("a", encoding="utf-8") as f:
            f.write(f"{datetime.now().isoformat(timespec='seconds')} {msg}\n")
    except Exception:
        pass


def config() -> dict | None:
    if os.environ.get("TRACE_TO_LANGFUSE", "").lower() != "true":
        return None
    pk = os.environ.get("LANGFUSE_PUBLIC_KEY", "").strip()
    sk = os.environ.get("LANGFUSE_SECRET_KEY", "").strip()
    host = os.environ.get("LANGFUSE_BASE_URL", "").strip().rstrip("/")
    if not (pk and sk and host):
        log("skipped: missing LANGFUSE_PUBLIC_KEY / LANGFUSE_SECRET_KEY / LANGFUSE_BASE_URL")
        return None
    return {"pk": pk, "sk": sk, "host": host}


def auth_header(cfg: dict) -> str:
    return "Basic " + base64.b64encode(f"{cfg['pk']}:{cfg['sk']}".encode()).decode()


def clip(value) -> str:
    s = value if isinstance(value, str) else json.dumps(value, ensure_ascii=False, default=str)
    if len(s) > MAX_CHARS:
        s = s[:MAX_CHARS] + f"… [truncated {len(s) - MAX_CHARS} characters]"
    return s


def ts_ns(iso: str | None, fallback: int | None = None) -> int:
    if iso:
        try:
            return int(datetime.fromisoformat(iso.replace("Z", "+00:00")).timestamp() * 1e9)
        except ValueError:
            pass
    return fallback if fallback is not None else time.time_ns()


class Tracer:
    """OpenTelemetry wrapper: spans with arbitrary start/end times, exported to Langfuse over OTLP/HTTP."""

    def __init__(self, cfg: dict, service: str):
        from opentelemetry.exporter.otlp.proto.http.trace_exporter import OTLPSpanExporter
        from opentelemetry.sdk.resources import Resource
        from opentelemetry.sdk.trace import TracerProvider
        from opentelemetry.sdk.trace.export import BatchSpanProcessor

        exporter = OTLPSpanExporter(
            endpoint=f"{cfg['host']}/api/public/otel/v1/traces",
            headers={"Authorization": auth_header(cfg), "User-Agent": USER_AGENT},
            timeout=10,
        )
        self.provider = TracerProvider(resource=Resource.create({"service.name": service}))
        self.provider.add_span_processor(BatchSpanProcessor(exporter))
        self.tracer = self.provider.get_tracer("claude-code-kit")

    def span(self, name, start, attrs, parent=None):
        from opentelemetry import context, trace

        ctx = trace.set_span_in_context(parent) if parent is not None else context.Context()
        clean = {k: v for k, v in attrs.items() if v is not None and v != ""}
        return self.tracer.start_span(name, context=ctx, start_time=start, attributes=clean)

    def close(self) -> None:
        self.provider.force_flush(timeout_millis=8000)
        self.provider.shutdown()


def trace_attrs(name, session_id, tags, metadata, inp=None, out=None) -> dict:
    a = {
        "langfuse.trace.name": name,
        "session.id": session_id,
        "langfuse.trace.tags": list(tags),
        "langfuse.trace.input": clip(inp) if inp is not None else None,
        "langfuse.trace.output": clip(out) if out is not None else None,
    }
    for k, v in (metadata or {}).items():
        if v is not None:
            a[f"langfuse.trace.metadata.{k}"] = str(v)
    return a


def obs_attrs(kind, inp=None, out=None, metadata=None, model=None, usage=None, level=None, status=None):
    a = {
        "langfuse.observation.type": kind,
        "langfuse.observation.input": clip(inp) if inp is not None else None,
        "langfuse.observation.output": clip(out) if out is not None else None,
        "langfuse.observation.model.name": model,
        "langfuse.observation.usage_details": json.dumps(usage) if usage else None,
        "langfuse.observation.level": level,
        "langfuse.observation.status_message": status,
    }
    for k, v in (metadata or {}).items():
        if v is not None:
            a[f"langfuse.observation.metadata.{k}"] = str(v)
    return a


# ---------------------------------------------------------------- lock + state
class FileLock:
    def __init__(self, path: Path, timeout: float = 3.0):
        self.path, self.timeout, self.fd = path, timeout, None

    def __enter__(self):
        self.path.parent.mkdir(parents=True, exist_ok=True)
        deadline = time.time() + self.timeout
        while True:
            try:
                self.fd = os.open(self.path, os.O_CREAT | os.O_EXCL | os.O_WRONLY)
                return self
            except FileExistsError:
                try:  # remove an orphaned lock (dead process) after 60s
                    if time.time() - self.path.stat().st_mtime > 60:
                        self.path.unlink()
                        continue
                except FileNotFoundError:
                    continue
                if time.time() > deadline:
                    raise TimeoutError("could not acquire the state lock")
                time.sleep(0.05)

    def __exit__(self, *exc):
        if self.fd is not None:
            os.close(self.fd)
        try:
            self.path.unlink()
        except FileNotFoundError:
            pass


def load_state() -> dict:
    try:
        return json.loads(STATE_FILE.read_text(encoding="utf-8"))
    except Exception:
        return {}


def save_state(state: dict) -> None:
    # keep the 200 most recent sessions
    if len(state) > 200:
        state = dict(sorted(state.items(), key=lambda kv: kv[1].get("updated", 0))[-200:])
    tmp = STATE_FILE.with_suffix(".tmp")
    tmp.write_text(json.dumps(state), encoding="utf-8")
    os.replace(tmp, STATE_FILE)


# ---------------------------------------------------------------- transcript → turns
def read_new_lines(path: Path, offset: int):
    """Return (new JSON records, new offset). Drops a last line without a newline (still being written)."""
    with path.open("rb") as f:
        size = f.seek(0, os.SEEK_END)
        if offset > size:  # transcript was truncated/rewritten
            offset = 0
        f.seek(offset)
        data = f.read()
    end = data.rfind(b"\n")
    if end < 0:
        return [], offset
    records = []
    for raw in data[: end + 1].splitlines():
        try:
            records.append(json.loads(raw))
        except ValueError:
            continue
    return records, offset + end + 1


def blocks(msg) -> list:
    c = (msg or {}).get("content")
    if isinstance(c, str):
        return [{"type": "text", "text": c}]
    return c if isinstance(c, list) else []


def is_user_prompt(rec) -> bool:
    if rec.get("type") != "user" or rec.get("isMeta") or rec.get("isSidechain"):
        return False
    bl = blocks(rec.get("message"))
    return any(b.get("type") == "text" for b in bl) and not any(b.get("type") == "tool_result" for b in bl)


def text_of(bl) -> str:
    return "\n".join(b.get("text", "") for b in bl if b.get("type") == "text").strip()


def group_turns(records):
    turns, cur = [], None
    for r in records:
        if r.get("type") not in ("user", "assistant") or r.get("isSidechain"):
            continue
        if is_user_prompt(r):
            cur = {"prompt": r, "items": []}
            turns.append(cur)
        elif cur is not None:
            cur["items"].append(r)
    return turns


def emit_turn(tr: Tracer, turn, n, session_id, cwd):
    p = turn["prompt"]
    t0 = ts_ns(p.get("timestamp"))
    items = turn["items"]
    t_end = ts_ns(items[-1].get("timestamp"), t0) if items else t0

    # merge assistant lines with the same message.id (streaming splits one message into several lines)
    gens, by_id, results = [], {}, {}
    for r in items:
        m = r.get("message") or {}
        if r.get("type") == "assistant":
            mid = m.get("id") or r.get("uuid")
            g = by_id.get(mid)
            if g is None:
                g = by_id[mid] = {"model": m.get("model"), "start": ts_ns(r.get("timestamp"), t0),
                                  "end": ts_ns(r.get("timestamp"), t0), "blocks": [], "usage": None}
                gens.append(g)
            g["blocks"].extend(blocks(m))
            g["end"] = ts_ns(r.get("timestamp"), g["end"])
            if m.get("usage"):
                g["usage"] = m["usage"]
        else:
            for b in blocks(m):
                if b.get("type") == "tool_result":
                    results[b.get("tool_use_id")] = (b, ts_ns(r.get("timestamp"), t_end))

    prompt_text = text_of(blocks(p.get("message")))
    final = next((text_of(g["blocks"]) for g in reversed(gens) if text_of(g["blocks"])), "")
    root = tr.span(
        f"Claude Code - Turn {n}", t0,
        {**trace_attrs(f"Claude Code - Turn {n}", session_id, ["claude-code"], {"cwd": cwd},
                       prompt_text, final),
         **obs_attrs("agent", prompt_text, final)},
    )
    for i, g in enumerate(gens, 1):
        u = g["usage"] or {}
        usage = {k2: int(u[k1]) for k1, k2 in (
            ("input_tokens", "input"), ("output_tokens", "output"),
            ("cache_read_input_tokens", "cache_read_input_tokens"),
            ("cache_creation_input_tokens", "cache_creation_input_tokens")) if isinstance(u.get(k1), int)}
        tools = [b for b in g["blocks"] if b.get("type") == "tool_use"]
        out = text_of(g["blocks"]) or None
        if tools:
            out = {"text": out, "tool_calls": [{"name": b.get("name"), "input": b.get("input")} for b in tools]}
        gs = tr.span(f"Claude Generation {i}", g["start"],
                     obs_attrs("generation", None, out, model=g["model"], usage=usage), parent=root)
        for b in tools:
            res, t_res = results.get(b.get("id"), (None, g["end"]))
            content = res.get("content") if res else None
            if isinstance(content, list):
                content = text_of(content) or content
            ts = tr.span(f"Tool: {b.get('name')}", g["end"],
                         obs_attrs("tool", b.get("input"), content,
                                   level="ERROR" if res and res.get("is_error") else None),
                         parent=gs)
            ts.end(end_time=max(t_res, g["end"]))
        gs.end(end_time=g["end"])
    root.end(end_time=max(t_end, t0))


def cmd_stop_hook(_args) -> None:
    cfg = config()
    if not cfg:
        return
    payload = json.loads(sys.stdin.read() or "{}")
    session_id = payload.get("session_id") or payload.get("sessionId")
    tpath = payload.get("transcript_path") or payload.get("transcriptPath")
    cwd = payload.get("cwd") or os.getcwd()
    if not (session_id and tpath and Path(tpath).is_file()):
        log(f"skipped: payload is missing session_id/transcript_path ({list(payload)})")
        return
    with FileLock(LOCK_FILE):
        state = load_state()
        st = state.get(session_id, {"offset": 0, "turn": 0})
        records, new_offset = read_new_lines(Path(tpath), st["offset"])
        turns = group_turns(records)
        if turns:
            tr = Tracer(cfg, "claude-code")
            for t in turns:
                st["turn"] += 1
                emit_turn(tr, t, st["turn"], session_id, cwd)
            tr.close()
        st["offset"], st["updated"] = new_offset, time.time()
        state[session_id] = st
        save_state(state)
    if DEBUG:
        log(f"session={session_id} turns={len(turns)} offset={new_offset}")


# ---------------------------------------------------------------- agy
def read_text(path: str | None) -> str | None:
    if not path:
        return None
    try:
        return Path(path).read_text(encoding="utf-8", errors="replace")
    except OSError:
        return None


def cmd_agy(a) -> None:
    cfg = config()
    if not cfg:
        return
    start = int(float(a.start) * 1e9)
    end = int(float(a.end) * 1e9) if a.end else time.time_ns()
    meta = dict(kv.split("=", 1) for kv in a.meta if "=" in kv)
    meta.update({"cwd": a.cwd or os.getcwd(), "status": a.status})
    prompt, output = read_text(a.prompt_file), read_text(a.output_file)
    failed = a.status.upper() not in ("OK", "AGY_OK")
    tr = Tracer(cfg, "agy")
    name = f"agy - {a.skill}"
    root = tr.span(name, start, {
        **trace_attrs(name, a.session or f"agy-{a.skill}", ["agy", a.skill], meta, prompt, output),
        **obs_attrs("agent", prompt, output, meta, level="ERROR" if failed else None,
                    status=a.reason or None)})
    g = tr.span(f"agy {a.model}", start,
                obs_attrs("generation", prompt, output, model=a.model,
                          level="ERROR" if failed else None, status=a.reason or None), parent=root)
    g.end(end_time=end)
    root.end(end_time=end)
    tr.close()


# ---------------------------------------------------------------- check
def cmd_check(_args) -> int:
    os.environ.setdefault("TRACE_TO_LANGFUSE", "true")
    cfg = config()
    if not cfg:
        print("LANGFUSE_CHECK_FAIL: missing LANGFUSE_PUBLIC_KEY / LANGFUSE_SECRET_KEY / LANGFUSE_BASE_URL")
        return 1
    req = urllib.request.Request(f"{cfg['host']}/api/public/projects",
                                 headers={"Authorization": auth_header(cfg), "User-Agent": USER_AGENT})
    try:
        with urllib.request.urlopen(req, timeout=10) as r:
            data = json.loads(r.read() or b"{}")
        names = ", ".join(p.get("name", "?") for p in data.get("data", [])) or "?"
        print(f"LANGFUSE_CHECK_OK host={cfg['host']} project={names}")
        return 0
    except Exception as e:  # noqa: BLE001
        print(f"LANGFUSE_CHECK_FAIL host={cfg['host']}: {e}")
        return 1


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    sub = ap.add_subparsers(dest="cmd", required=True)
    sub.add_parser("stop-hook")
    sub.add_parser("check")
    p = sub.add_parser("agy")
    p.add_argument("--skill", required=True)
    p.add_argument("--model", default="?")
    p.add_argument("--status", required=True)
    p.add_argument("--reason", default="")
    p.add_argument("--start", required=True, help="epoch seconds")
    p.add_argument("--end", default="")
    p.add_argument("--prompt-file")
    p.add_argument("--output-file")
    p.add_argument("--session", default="")
    p.add_argument("--cwd", default="")
    p.add_argument("--meta", nargs="*", default=[], help="key=value")
    a = ap.parse_args()
    if a.cmd == "check":
        return cmd_check(a)
    try:
        (cmd_stop_hook if a.cmd == "stop-hook" else cmd_agy)(a)
    except Exception:  # noqa: BLE001 — never block Claude Code / agy
        log(f"error in {a.cmd}:\n{traceback.format_exc()}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
