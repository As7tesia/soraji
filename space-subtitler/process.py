#!/usr/bin/env python3
"""Soraji — Japanese X Spaces with synced subtitles."""

import argparse
import http.server
import json
import re
import shutil
import subprocess
import sys
import threading
import webbrowser
from datetime import datetime, timezone
from pathlib import Path

DATA_DIR = Path(__file__).parent / "data"
AUDIO_MIME = {".mp3": "audio/mpeg", ".m4a": "audio/mp4", ".wav": "audio/wav", ".ogg": "audio/ogg"}


# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

def has_kanji(text):
    for char in text:
        cp = ord(char)
        if 0x4E00 <= cp <= 0x9FFF or 0x3400 <= cp <= 0x4DBF or 0xF900 <= cp <= 0xFAFF:
            return True
    return False


def katakana_to_hiragana(text):
    return "".join(
        chr(ord(c) - 0x60) if 0x30A1 <= ord(c) <= 0x30F6 else c for c in text
    )


def generate_furigana(tagger, text):
    tokens = []
    for word in tagger(text):
        reading = None
        if hasattr(word, "feature") and hasattr(word.feature, "kana") and word.feature.kana:
            if has_kanji(word.surface):
                reading = katakana_to_hiragana(word.feature.kana)
        tokens.append({"surface": word.surface, "reading": reading})
    return tokens


def is_url(s):
    return s.startswith(("http://", "https://", "x.com", "twitter.com"))


def _find_ytdlp():
    """Find yt-dlp binary: prefer the one in our venv, fall back to PATH."""
    venv_ytdlp = Path(__file__).parent / ".venv" / "bin" / "yt-dlp"
    if venv_ytdlp.exists():
        return str(venv_ytdlp)
    if shutil.which("yt-dlp"):
        return "yt-dlp"
    return None


def download_space_to_dir(url, space_dir):
    """Download X Space audio into space_dir. Returns (audio_path, title). Raises on error."""
    ytdlp = _find_ytdlp()
    if not ytdlp:
        raise RuntimeError("yt-dlp not found. Install with: pip install yt-dlp")

    if not url.startswith("http"):
        url = "https://" + url

    try:
        r = subprocess.run([ytdlp, "--print", "title", "--no-download", url],
                           capture_output=True, text=True, timeout=30)
        title = r.stdout.strip() or "Untitled Space"
    except Exception:
        title = "Untitled Space"

    space_dir.mkdir(parents=True, exist_ok=True)
    out_template = str(space_dir / "audio.%(ext)s")

    r = subprocess.run([ytdlp, "-x", "--audio-format", "mp3", "-o", out_template, url],
                       capture_output=True, text=True, timeout=3600)
    if r.returncode != 0:
        raise RuntimeError(f"yt-dlp failed: {r.stderr[:200]}")

    audio_files = list(space_dir.glob("audio.*"))
    if not audio_files:
        raise RuntimeError("No audio file found after download")

    return audio_files[0], title


def do_transcribe(audio_path, title=None, output_path=None):
    """Transcribe audio and generate furigana. Returns (json_path, data). Raises on error."""
    import mlx_whisper
    import fugashi

    audio_path = Path(audio_path)
    if not audio_path.exists():
        raise FileNotFoundError(f"Audio file not found: {audio_path}")

    result = mlx_whisper.transcribe(
        str(audio_path),
        path_or_hf_repo="mlx-community/whisper-large-v3-mlx",
        language="ja",
        word_timestamps=False,
    )

    tagger = fugashi.Tagger()
    segments = []
    next_id = 0
    for seg in result["segments"]:
        text = seg["text"].strip()
        if not text:
            continue  # drop empty/silence segments
        segments.append({
            "id": next_id,
            "start": round(seg["start"], 2),
            "end": round(seg["end"], 2),
            "text": text,
            "tokens": generate_furigana(tagger, text),
            "zh": None,
        })
        next_id += 1

    duration = result["segments"][-1]["end"] if result["segments"] else 0.0
    data = {
        "metadata": {
            "title": title or audio_path.stem,
            "source_file": audio_path.name,
            "duration": round(duration, 2),
            "processed_at": datetime.now(timezone.utc).isoformat(),
        },
        "segments": segments,
    }

    json_path = Path(output_path) if output_path else audio_path.with_suffix(".json")
    with open(json_path, "w", encoding="utf-8") as f:
        json.dump(data, f, ensure_ascii=False, indent=2)

    return json_path, data


# ---------------------------------------------------------------------------
# App state
# ---------------------------------------------------------------------------

class AppState:
    def __init__(self):
        self.data_dir = DATA_DIR
        self.data_dir.mkdir(exist_ok=True)
        self.jobs = {}
        self.lock = threading.Lock()

    def list_spaces(self):
        spaces = []
        for d in sorted(self.data_dir.iterdir(), key=lambda p: p.stat().st_mtime, reverse=True):
            t = d / "transcript.json"
            if not t.exists():
                continue
            try:
                data = json.loads(t.read_text(encoding="utf-8"))
                meta = data.get("metadata", {})
                has_zh = any(seg.get("zh") for seg in data.get("segments", []))
                spaces.append({
                    "id": d.name,
                    "title": meta.get("title", "Untitled"),
                    "duration": meta.get("duration", 0),
                    "has_zh": has_zh,
                    "processed_at": meta.get("processed_at", ""),
                    "segment_count": len(data.get("segments", [])),
                })
            except (json.JSONDecodeError, OSError):
                continue

        # Also include in-progress jobs
        with self.lock:
            for sid, job in self.jobs.items():
                if job["status"] not in ("done", "error") and not any(s["id"] == sid for s in spaces):
                    spaces.insert(0, {
                        "id": sid,
                        "title": job.get("title", sid),
                        "duration": 0,
                        "has_zh": False,
                        "processed_at": "",
                        "segment_count": 0,
                        "status": job["status"],
                    })
        return spaces

    def space_dir(self, space_id):
        return self.data_dir / space_id

    def start_job(self, source, title=None):
        if is_url(source):
            m = re.search(r"spaces/([A-Za-z0-9_]+)", source)
            space_id = m.group(1) if m else datetime.now().strftime("%Y%m%d_%H%M%S")
        else:
            space_id = re.sub(r"[^\w\-.]", "_", Path(source).stem)

        with self.lock:
            self.jobs[space_id] = {"status": "starting", "message": "Starting...", "title": title or space_id}

        threading.Thread(target=self._run_job, args=(space_id, source, title), daemon=True).start()
        return space_id

    def _run_job(self, space_id, source, title):
        sdir = self.space_dir(space_id)
        sdir.mkdir(parents=True, exist_ok=True)
        try:
            if is_url(source):
                with self.lock:
                    self.jobs[space_id].update(status="downloading", message="Downloading audio...")
                audio_path, dl_title = download_space_to_dir(source, sdir)
                title = title or dl_title
                with self.lock:
                    self.jobs[space_id]["title"] = title
            else:
                src = Path(source)
                audio_path = sdir / ("audio" + src.suffix)
                if not audio_path.exists():
                    shutil.copy2(src, audio_path)
                title = title or src.stem

            with self.lock:
                self.jobs[space_id].update(status="transcribing", message="Transcribing with Whisper large-v3...")
            do_transcribe(audio_path, title=title, output_path=sdir / "transcript.json")

            with self.lock:
                self.jobs[space_id].update(status="done", message="Done")
        except Exception as e:
            with self.lock:
                self.jobs[space_id].update(status="error", message=str(e))

    def get_status(self, space_id):
        with self.lock:
            if space_id in self.jobs:
                return dict(self.jobs[space_id])
        if (self.space_dir(space_id) / "transcript.json").exists():
            return {"status": "done", "message": "Done"}
        return {"status": "unknown", "message": "Not found"}

    def find_audio(self, space_id):
        sdir = self.space_dir(space_id)
        for ext in (".mp3", ".m4a", ".wav", ".ogg"):
            p = sdir / ("audio" + ext)
            if p.exists():
                return p
        audio_files = list(sdir.glob("*.mp3")) + list(sdir.glob("*.m4a"))
        return audio_files[0] if audio_files else None

    def get_translation_prompt(self, space_id):
        t = self.space_dir(space_id) / "transcript.json"
        if not t.exists():
            return None
        data = json.loads(t.read_text(encoding="utf-8"))
        lines = [
            "Translate each of the following Japanese subtitle segments into Simplified Chinese.\n",
            "Rules:",
            '- Return ONLY a valid JSON object: {"translations": {"<id>": "<chinese>", ...}}',
            "- Use the EXACT segment IDs shown in brackets",
            "- Do not merge, split, or reorder segments",
            "- Preserve the meaning of conversational/informal speech naturally\n",
            "Segments:\n",
        ]
        for seg in data.get("segments", []):
            if seg["text"].strip():
                lines.append(f"[{seg['id']}] {seg['text']}")
        return "\n".join(lines)

    def merge_translations(self, space_id, translations):
        t = self.space_dir(space_id) / "transcript.json"
        if not t.exists():
            raise FileNotFoundError("Transcript not found")
        data = json.loads(t.read_text(encoding="utf-8"))
        count = 0
        for seg in data["segments"]:
            key = str(seg["id"])
            if key in translations:
                seg["zh"] = translations[key]
                count += 1
        with open(t, "w", encoding="utf-8") as f:
            json.dump(data, f, ensure_ascii=False, indent=2)
        return count

    def delete_space(self, space_id):
        sdir = self.space_dir(space_id)
        if sdir.exists():
            shutil.rmtree(sdir)
        with self.lock:
            self.jobs.pop(space_id, None)


# ---------------------------------------------------------------------------
# HTTP API
# ---------------------------------------------------------------------------

def make_handler(state, html_bytes):
    class Handler(http.server.BaseHTTPRequestHandler):
        def _json_response(self, data, status=200):
            body = json.dumps(data, ensure_ascii=False).encode("utf-8")
            self.send_response(status)
            self.send_header("Content-Type", "application/json; charset=utf-8")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)

        def _read_body(self):
            length = int(self.headers.get("Content-Length", 0))
            return json.loads(self.rfile.read(length)) if length else {}

        def do_GET(self):
            path = self.path.split("?")[0]

            if path == "/":
                self.send_response(200)
                self.send_header("Content-Type", "text/html; charset=utf-8")
                self.end_headers()
                self.wfile.write(html_bytes)

            elif path == "/api/spaces":
                self._json_response(state.list_spaces())

            elif path.startswith("/api/spaces/"):
                parts = path.strip("/").split("/")
                space_id = parts[2] if len(parts) > 2 else None
                endpoint = parts[3] if len(parts) > 3 else None

                if not space_id:
                    self.send_error(400)
                elif endpoint == "status":
                    self._json_response(state.get_status(space_id))
                elif endpoint == "transcript":
                    tf = state.space_dir(space_id) / "transcript.json"
                    if tf.exists():
                        body = tf.read_bytes()
                        self.send_response(200)
                        self.send_header("Content-Type", "application/json; charset=utf-8")
                        self.send_header("Content-Length", str(len(body)))
                        self.end_headers()
                        self.wfile.write(body)
                    else:
                        self.send_error(404)
                elif endpoint == "audio":
                    audio_path = state.find_audio(space_id)
                    if not audio_path:
                        self.send_error(404)
                        return
                    self._serve_audio(audio_path)
                elif endpoint == "translation-prompt":
                    prompt = state.get_translation_prompt(space_id)
                    if prompt:
                        body = prompt.encode("utf-8")
                        self.send_response(200)
                        self.send_header("Content-Type", "text/plain; charset=utf-8")
                        self.send_header("Content-Length", str(len(body)))
                        self.end_headers()
                        self.wfile.write(body)
                    else:
                        self.send_error(404)
                else:
                    self.send_error(404)
            else:
                self.send_error(404)

        def do_POST(self):
            path = self.path.split("?")[0]
            body = self._read_body()

            if path == "/api/spaces":
                source = body.get("source", "")
                if not source:
                    self._json_response({"error": "source required"}, 400)
                    return
                space_id = state.start_job(source, body.get("title"))
                self._json_response({"id": space_id, "status": "starting"})

            elif path.startswith("/api/spaces/") and path.endswith("/translations"):
                space_id = path.strip("/").split("/")[2]
                translations = body.get("translations", {})
                try:
                    count = state.merge_translations(space_id, translations)
                    self._json_response({"merged": count})
                except FileNotFoundError:
                    self.send_error(404)
            else:
                self.send_error(404)

        def do_DELETE(self):
            path = self.path.split("?")[0]
            parts = path.strip("/").split("/")
            if len(parts) == 3 and parts[0] == "api" and parts[1] == "spaces":
                state.delete_space(parts[2])
                self._json_response({"ok": True})
            else:
                self.send_error(404)

        def _serve_audio(self, audio_path):
            file_size = audio_path.stat().st_size
            mime = AUDIO_MIME.get(audio_path.suffix, "audio/mpeg")
            range_header = self.headers.get("Range")

            if range_header:
                range_str = range_header.replace("bytes=", "")
                start, end = range_str.split("-")
                start = int(start)
                end = int(end) if end else file_size - 1
                length = end - start + 1

                self.send_response(206)
                self.send_header("Content-Type", mime)
                self.send_header("Content-Range", f"bytes {start}-{end}/{file_size}")
                self.send_header("Content-Length", str(length))
                self.send_header("Accept-Ranges", "bytes")
                self.end_headers()
                with open(audio_path, "rb") as f:
                    f.seek(start)
                    remaining = length
                    while remaining > 0:
                        chunk = f.read(min(65536, remaining))
                        if not chunk:
                            break
                        self.wfile.write(chunk)
                        remaining -= len(chunk)
            else:
                self.send_response(200)
                self.send_header("Content-Type", mime)
                self.send_header("Content-Length", str(file_size))
                self.send_header("Accept-Ranges", "bytes")
                self.end_headers()
                with open(audio_path, "rb") as f:
                    shutil.copyfileobj(f, self.wfile)

        def log_message(self, format, *args):
            pass

    return Handler


# ---------------------------------------------------------------------------
# App launcher
# ---------------------------------------------------------------------------

def start_app(port=8473):
    state = AppState()
    player_html = Path(__file__).parent / "player.html"
    html_bytes = player_html.read_bytes()

    Handler = make_handler(state, html_bytes)

    server = None
    for p in range(port, port + 20):
        try:
            server = http.server.HTTPServer(("127.0.0.1", p), Handler)
            port = p
            break
        except OSError:
            continue
    if server is None:
        print(f"Error: no available port in {port}-{port+19}")
        sys.exit(1)

    url = f"http://127.0.0.1:{port}"
    threading.Thread(target=server.serve_forever, daemon=True).start()

    try:
        import webview
        print("Opening Soraji...")
        webview.create_window("Soraji", url, width=1000, height=750, min_size=(700, 500))
        webview.start()
    except ImportError:
        print(f"\n  Soraji at: {url}")
        print(f"  Press Ctrl+C to stop\n")
        webbrowser.open(url)
        try:
            threading.Event().wait()
        except KeyboardInterrupt:
            pass

    server.server_close()


# ---------------------------------------------------------------------------
# CLI commands (kept for power users)
# ---------------------------------------------------------------------------

def cmd_transcribe(args):
    source = args.source
    if is_url(source):
        output_dir = Path(args.output).parent if args.output else Path(".")
        audio_path, title = download_space_to_dir(source, output_dir)
        title = args.title or title
    else:
        audio_path = Path(source)
        title = args.title
    do_transcribe(audio_path, title=title, output_path=args.output)


def cmd_merge(args):
    with open(args.transcript, "r", encoding="utf-8") as f:
        transcript = json.load(f)
    with open(args.translations, "r", encoding="utf-8") as f:
        translations = json.load(f)
    if isinstance(translations, list):
        for seg, zh in zip(transcript["segments"], translations):
            seg["zh"] = zh
    elif isinstance(translations, dict) and "translations" in translations:
        for seg in transcript["segments"]:
            zh = translations["translations"].get(str(seg["id"]))
            if zh:
                seg["zh"] = zh
    output = Path(args.output) if args.output else Path(args.transcript)
    with open(output, "w", encoding="utf-8") as f:
        json.dump(transcript, f, ensure_ascii=False, indent=2)
    print(f"Merged translations into {output}")


def cmd_process(args):
    """Process command: download (if URL) + transcribe. Used by the native app."""
    source = args.source
    space_id = args.space_id

    if not space_id:
        if is_url(source):
            m = re.search(r"spaces/([A-Za-z0-9_]+)", source)
            space_id = m.group(1) if m else datetime.now().strftime("%Y%m%d_%H%M%S")
        else:
            space_id = re.sub(r"[^\w\-.]", "_", Path(source).stem)

    space_dir = DATA_DIR / space_id
    space_dir.mkdir(parents=True, exist_ok=True)

    print(f"SPACE_ID:{space_id}", flush=True)

    if is_url(source):
        print("STATUS:downloading", flush=True)
        audio_path, title = download_space_to_dir(source, space_dir)
        title = args.title or title
    else:
        src = Path(source)
        audio_path = space_dir / ("audio" + src.suffix)
        if not audio_path.exists():
            shutil.copy2(src, audio_path)
        title = args.title or src.stem

    print(f"TITLE:{title}", flush=True)
    print("STATUS:transcribing", flush=True)
    do_transcribe(audio_path, title=title, output_path=space_dir / "transcript.json")
    print("STATUS:done", flush=True)


def main():
    parser = argparse.ArgumentParser(description="Soraji")
    subparsers = parser.add_subparsers(dest="command")

    subparsers.add_parser("app", help="Launch the web app (default)")

    t = subparsers.add_parser("transcribe", help="Transcribe audio → JSON")
    t.add_argument("source")
    t.add_argument("-o", "--output")
    t.add_argument("-t", "--title")

    m = subparsers.add_parser("merge", help="Merge translations into JSON")
    m.add_argument("transcript")
    m.add_argument("translations")
    m.add_argument("-o", "--output")

    p = subparsers.add_parser("process", help="Download + transcribe (used by native app)")
    p.add_argument("source", help="X Space URL or local audio file")
    p.add_argument("-t", "--title", help="Override title")
    p.add_argument("--space-id", help="Override space ID")

    args = parser.parse_args()

    if args.command == "transcribe":
        cmd_transcribe(args)
    elif args.command == "merge":
        cmd_merge(args)
    elif args.command == "process":
        cmd_process(args)
    else:
        start_app()


if __name__ == "__main__":
    main()
