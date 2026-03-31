#!/usr/bin/env python3
"""CLI tool for processing X Space audio into subtitled JSON."""

import argparse
import http.server
import json
import shutil
import subprocess
import sys
import webbrowser
from datetime import datetime, timezone
from pathlib import Path


# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

def has_kanji(text):
    """Check if text contains any kanji characters."""
    for char in text:
        cp = ord(char)
        if (0x4E00 <= cp <= 0x9FFF or
            0x3400 <= cp <= 0x4DBF or
            0xF900 <= cp <= 0xFAFF):
            return True
    return False


def katakana_to_hiragana(text):
    """Convert katakana to hiragana."""
    result = []
    for char in text:
        code = ord(char)
        if 0x30A1 <= code <= 0x30F6:
            result.append(chr(code - 0x60))
        else:
            result.append(char)
    return "".join(result)


def generate_furigana(tagger, text):
    """Generate furigana tokens for Japanese text using MeCab."""
    tokens = []
    for word in tagger(text):
        surface = word.surface
        reading = None
        if hasattr(word, "feature") and hasattr(word.feature, "kana") and word.feature.kana:
            if has_kanji(surface):
                reading = katakana_to_hiragana(word.feature.kana)
        tokens.append({"surface": surface, "reading": reading})
    return tokens


AUDIO_MIME = {".mp3": "audio/mpeg", ".m4a": "audio/mp4", ".wav": "audio/wav", ".ogg": "audio/ogg"}


def is_url(s):
    """Check if input looks like a URL."""
    return s.startswith(("http://", "https://", "x.com", "twitter.com"))


def download_space(url, output_dir):
    """Download X Space audio via yt-dlp. Returns (audio_path, title)."""
    if not shutil.which("yt-dlp"):
        print("Error: yt-dlp not found. Install it: pip install yt-dlp")
        sys.exit(1)

    if not url.startswith("http"):
        url = "https://" + url

    # Get title first
    print(f"Fetching Space info...")
    try:
        title_result = subprocess.run(
            ["yt-dlp", "--print", "title", "--no-download", url],
            capture_output=True, text=True, timeout=30
        )
        title = title_result.stdout.strip() or "Untitled Space"
    except Exception:
        title = "Untitled Space"

    output_dir = Path(output_dir)
    output_dir.mkdir(parents=True, exist_ok=True)
    output_template = str(output_dir / "%(id)s.%(ext)s")

    print(f"Downloading: {title}")
    result = subprocess.run(
        ["yt-dlp", "-x", "--audio-format", "mp3", "-o", output_template, url],
        capture_output=False, timeout=600
    )
    if result.returncode != 0:
        print("Error: yt-dlp download failed")
        sys.exit(1)

    # Find the downloaded file
    mp3_files = sorted(output_dir.glob("*.mp3"), key=lambda p: p.stat().st_mtime, reverse=True)
    if not mp3_files:
        print("Error: no mp3 file found after download")
        sys.exit(1)

    audio_path = mp3_files[0]
    print(f"Downloaded: {audio_path.name}")
    return audio_path, title


# ---------------------------------------------------------------------------
# Core pipeline
# ---------------------------------------------------------------------------

def do_transcribe(audio_path, title=None, output_path=None):
    """Transcribe audio and generate furigana. Returns (json_path, data)."""
    import mlx_whisper
    import fugashi

    audio_path = Path(audio_path)
    if not audio_path.exists():
        print(f"Error: audio file not found: {audio_path}")
        sys.exit(1)

    print(f"Transcribing {audio_path.name} with Whisper large-v3...")
    result = mlx_whisper.transcribe(
        str(audio_path),
        path_or_hf_repo="mlx-community/whisper-large-v3-mlx",
        language="ja",
        word_timestamps=False,
    )

    print("Generating furigana...")
    tagger = fugashi.Tagger()

    segments = []
    for i, seg in enumerate(result["segments"]):
        text = seg["text"].strip()
        segments.append({
            "id": i,
            "start": round(seg["start"], 2),
            "end": round(seg["end"], 2),
            "text": text,
            "tokens": generate_furigana(tagger, text),
            "zh": None,
        })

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

    print(f"Wrote {len(segments)} segments to {json_path}")

    # Translation helper
    txt_path = json_path.with_name(json_path.stem + "_for_translation.txt")
    with open(txt_path, "w", encoding="utf-8") as f:
        f.write(
            "Translate each of the following Japanese subtitle segments into Simplified Chinese.\n"
            "Return ONLY a JSON array of strings in the exact same order.\n"
            "Do not merge, split, or reorder segments.\n"
            "Preserve the meaning of conversational/informal speech naturally.\n\n---\n\n"
        )
        for seg in segments:
            f.write(f"[{seg['id']}] {seg['text']}\n")

    print(f"Translation helper: {txt_path}")
    return json_path, data


# ---------------------------------------------------------------------------
# Player server
# ---------------------------------------------------------------------------

def serve_player(json_path, audio_path, port=8473):
    """Serve the player + files on a local HTTP server and open browser."""
    json_path = Path(json_path).resolve()
    audio_path = Path(audio_path).resolve()
    player_html = Path(__file__).parent / "player.html"

    if not json_path.exists():
        print(f"Error: JSON not found: {json_path}")
        sys.exit(1)
    if not audio_path.exists():
        print(f"Error: audio not found: {audio_path}")
        sys.exit(1)
    if not player_html.exists():
        print(f"Error: player.html not found: {player_html}")
        sys.exit(1)

    # Read files once at startup
    with open(json_path, "r", encoding="utf-8") as f:
        transcript_json = f.read()

    html_raw = player_html.read_text(encoding="utf-8")
    autoload_script = (
        '<script>'
        'window.__AUTOLOAD=true;'
        'window.__TRANSCRIPT_URL="/transcript.json";'
        'window.__AUDIO_URL="/audio";'
        '</script>'
    )
    player_html_bytes = html_raw.replace('<script>', autoload_script + '\n<script>', 1).encode("utf-8")

    audio_mime = AUDIO_MIME.get(audio_path.suffix, "audio/mpeg")

    class PlayerHandler(http.server.BaseHTTPRequestHandler):
        def do_GET(self):
            if self.path == "/" or self.path == "/index.html":
                self.send_response(200)
                self.send_header("Content-Type", "text/html; charset=utf-8")
                self.end_headers()
                self.wfile.write(player_html_bytes)

            elif self.path == "/transcript.json":
                self.send_response(200)
                self.send_header("Content-Type", "application/json; charset=utf-8")
                self.end_headers()
                self.wfile.write(transcript_json.encode("utf-8"))

            elif self.path == "/audio":
                # Stream audio file with range support
                file_size = audio_path.stat().st_size
                range_header = self.headers.get("Range")

                if range_header:
                    # Parse range
                    range_str = range_header.replace("bytes=", "")
                    start, end = range_str.split("-")
                    start = int(start)
                    end = int(end) if end else file_size - 1
                    length = end - start + 1

                    self.send_response(206)
                    self.send_header("Content-Type", audio_mime)
                    self.send_header("Content-Range", f"bytes {start}-{end}/{file_size}")
                    self.send_header("Content-Length", str(length))
                    self.send_header("Accept-Ranges", "bytes")
                    self.end_headers()

                    with open(audio_path, "rb") as f:
                        f.seek(start)
                        self.wfile.write(f.read(length))
                else:
                    self.send_response(200)
                    self.send_header("Content-Type", audio_mime)
                    self.send_header("Content-Length", str(file_size))
                    self.send_header("Accept-Ranges", "bytes")
                    self.end_headers()

                    with open(audio_path, "rb") as f:
                        shutil.copyfileobj(f, self.wfile)
            else:
                self.send_error(404)

        def log_message(self, format, *args):
            pass  # Suppress request logs

    # Find available port
    server = None
    for p in range(port, port + 20):
        try:
            server = http.server.HTTPServer(("127.0.0.1", p), PlayerHandler)
            port = p
            break
        except OSError:
            continue

    if server is None:
        print(f"Error: no available port in range {port}-{port+19}")
        sys.exit(1)
    url = f"http://127.0.0.1:{port}"

    print(f"\n  Player ready at: {url}")
    print(f"  Press Ctrl+C to stop\n")

    # Open browser
    webbrowser.open(url)

    try:
        server.serve_forever()
    except KeyboardInterrupt:
        print("\nStopped.")
        server.server_close()


# ---------------------------------------------------------------------------
# CLI commands
# ---------------------------------------------------------------------------

def cmd_transcribe(args):
    """Transcribe command: audio file or URL → JSON."""
    source = args.source

    if is_url(source):
        output_dir = Path(args.output).parent if args.output else Path(".")
        audio_path, title = download_space(source, output_dir)
        title = args.title or title
    else:
        audio_path = Path(source)
        title = args.title

    do_transcribe(audio_path, title=title, output_path=args.output)


def cmd_merge(args):
    """Merge Chinese translations into transcript JSON."""
    transcript_path = Path(args.transcript)
    translations_path = Path(args.translations)

    if not transcript_path.exists():
        print(f"Error: transcript not found: {transcript_path}")
        sys.exit(1)
    if not translations_path.exists():
        print(f"Error: translations not found: {translations_path}")
        sys.exit(1)

    with open(transcript_path, "r", encoding="utf-8") as f:
        transcript = json.load(f)
    with open(translations_path, "r", encoding="utf-8") as f:
        translations = json.load(f)

    if len(translations) != len(transcript["segments"]):
        print(f"Error: {len(translations)} translations but {len(transcript['segments'])} segments")
        sys.exit(1)

    for seg, zh in zip(transcript["segments"], translations):
        seg["zh"] = zh

    output_path = Path(args.output) if args.output else transcript_path
    with open(output_path, "w", encoding="utf-8") as f:
        json.dump(transcript, f, ensure_ascii=False, indent=2)

    print(f"Merged {len(translations)} translations into {output_path}")


def cmd_play(args):
    """Play command: serve transcript + audio in browser."""
    json_path = Path(args.transcript)
    audio_path = Path(args.audio) if args.audio else None

    if not json_path.exists():
        print(f"Error: JSON not found: {json_path}")
        sys.exit(1)

    # If no audio path given, try to find it from the JSON metadata
    if not audio_path:
        with open(json_path, "r", encoding="utf-8") as f:
            data = json.load(f)
        source_file = data.get("metadata", {}).get("source_file", "")
        candidate = json_path.parent / source_file
        if candidate.exists():
            audio_path = candidate
        else:
            print(f"Error: provide audio path, or put {source_file} next to the JSON")
            sys.exit(1)

    serve_player(json_path, audio_path)


def cmd_run(args):
    """Run command: download (if URL) → transcribe → open player."""
    source = args.source
    output_dir = Path(args.output_dir)
    output_dir.mkdir(parents=True, exist_ok=True)

    # Step 1: Get audio
    if is_url(source):
        audio_path, title = download_space(source, output_dir)
    else:
        audio_path = Path(source)
        if not audio_path.exists():
            print(f"Error: file not found: {audio_path}")
            sys.exit(1)
        title = args.title

    # Step 2: Transcribe
    json_path = output_dir / (audio_path.stem + ".json")
    if json_path.exists() and not args.retranscribe:
        print(f"Transcript already exists: {json_path} (use --retranscribe to redo)")
        with open(json_path, "r", encoding="utf-8") as f:
            data = json.load(f)
    else:
        json_path, data = do_transcribe(audio_path, title=title, output_path=json_path)

    # Step 3: Serve player
    serve_player(json_path, audio_path)


# ---------------------------------------------------------------------------
# Main
# ---------------------------------------------------------------------------

def main():
    parser = argparse.ArgumentParser(
        description="Space Subtitler — Japanese X Spaces with synced subtitles",
        formatter_class=argparse.RawDescriptionHelpFormatter,
        epilog="""
examples:
  %(prog)s run https://x.com/i/spaces/1RJZzjy...    # full pipeline
  %(prog)s run recording.mp3                          # local file
  %(prog)s transcribe recording.mp3 -o out.json       # transcribe only
  %(prog)s merge out.json translations.json            # add Chinese
  %(prog)s play out.json                               # open player
"""
    )
    subparsers = parser.add_subparsers(dest="command", required=True)

    # run — full pipeline
    r = subparsers.add_parser("run", help="Download → transcribe → play (all-in-one)")
    r.add_argument("source", help="X Space URL or local audio file")
    r.add_argument("-d", "--output-dir", default=".", help="Output directory (default: current)")
    r.add_argument("-t", "--title", help="Override Space title")
    r.add_argument("--retranscribe", action="store_true", help="Redo transcription even if JSON exists")
    r.set_defaults(func=cmd_run)

    # transcribe
    t = subparsers.add_parser("transcribe", help="Transcribe audio → JSON with furigana")
    t.add_argument("source", help="Audio file path or X Space URL")
    t.add_argument("-o", "--output", help="Output JSON path")
    t.add_argument("-t", "--title", help="Space title")
    t.set_defaults(func=cmd_transcribe)

    # merge
    m = subparsers.add_parser("merge", help="Merge Chinese translations into JSON")
    m.add_argument("transcript", help="Transcript JSON from transcribe step")
    m.add_argument("translations", help="JSON array of Chinese strings")
    m.add_argument("-o", "--output", help="Output path (default: overwrite transcript)")
    m.set_defaults(func=cmd_merge)

    # play
    p = subparsers.add_parser("play", help="Open player with transcript + audio")
    p.add_argument("transcript", help="Transcript JSON file")
    p.add_argument("audio", nargs="?", help="Audio file (auto-detected from JSON if omitted)")
    p.set_defaults(func=cmd_play)

    args = parser.parse_args()
    args.func(args)


if __name__ == "__main__":
    main()
