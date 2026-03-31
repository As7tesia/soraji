# X Spaces Japanese Subtitle Translator — Project Spec

## Overview

A tool that takes audio from X (Twitter) Spaces — particularly Japanese-language Spaces — and produces a web-based player with synced subtitles showing the original Japanese (with furigana) and a Chinese translation. The goal is to help the user listen to Japanese Spaces while reading along with subtitles for language learning.

## Target User

Single-user personal tool. The developer (Yichen) is trilingual (English, Mandarin, Japanese) and wants this to support Japanese listening comprehension by providing synchronized Japanese + Chinese subtitles.

## Architecture

The system has two main pieces:

1. **Python CLI processing script** — takes an audio file, runs transcription and furigana generation, outputs a structured JSON file
2. **Web-based player (single HTML file)** — loads the JSON + audio file, plays audio with synced subtitle display

There is **no backend server**. The CLI produces files, the HTML file consumes them locally.

### Translation Step (Manual for MVP)

Translation is handled **manually** for the MVP. The workflow is:

1. Run the CLI script → get a JSON with Japanese segments + timestamps
2. The user copies/pastes the Japanese transcript into a Claude chat session and asks for a Chinese translation, preserving segment structure
3. The user pastes the translated segments back into the JSON (or the CLI provides a way to merge them)
4. Open the HTML player with the completed JSON + audio

The architecture should make this easy:
- The CLI should output an intermediate file (e.g. `transcript_ja.json`) that is easy to copy-paste from
- There should be a simple way to merge the Chinese translations back in (e.g. a second CLI command, or the player accepts a separate translation file)
- The translation step should be **pluggable** — if an API key is provided (DeepL, Claude, etc.), the CLI could optionally automate this step in the future

### Recommended Translation Prompt (for manual use)

The spec should include or generate a reusable prompt template for the user to paste into Claude chat, something like:

> "Translate each of the following Japanese subtitle segments into Simplified Chinese. Return ONLY a JSON array of strings in the exact same order. Do not merge, split, or reorder segments. Preserve the meaning of conversational/informal speech naturally."

## Processing Pipeline Detail

### Step 1: Audio Acquisition

For the MVP, the user will **manually provide audio files** (e.g. `.mp3`, `.m4a`, `.wav`).

Future enhancement: accept an X/Twitter URL and use `yt-dlp` to download recorded Space audio automatically. Recorded Spaces are available for 30 days after they end.

### Step 2: Transcription (Japanese ASR)

**Model**: OpenAI Whisper `large-v3`
- **Priority is quality over speed.** The user is fine waiting longer for better transcription.
- Do NOT use `large-v3-turbo` — it trades accuracy for speed, which is not needed here.
- Use `mlx-whisper` for Apple Silicon optimization on the target machine (M1 Max MacBook Pro, 64GB RAM)
- Output: list of segments, each with `start` time, `end` time, and Japanese `text`
- Whisper should be configured to transcribe in Japanese specifically (set `language="ja"`)

**Alternative to consider later**: Qwen3-ASR-1.7B (state-of-the-art open-source ASR, supports Japanese with timestamps). Only explore this if Whisper's Japanese quality is found lacking.

### Step 3: Furigana Generation

Use **MeCab** via the `fugashi` Python library with `unidic-lite` dictionary to perform morphological analysis on each Japanese segment.

For each token:
- Get the `surface` form (the original text)
- Get the `reading` in katakana, then convert to hiragana for furigana display
- Only generate furigana for kanji tokens — skip hiragana-only and katakana-only tokens

Output: each segment gets a `tokens` array with `surface` and `reading` fields.

### Step 4: Translation (Manual / Pluggable)

See "Translation Step" section above. For the MVP, this is done manually via Claude chat.

The JSON structure should support the Chinese translation as an optional `zh` field on each segment, so the player can function with or without translations present.

## Output Data Format

The processing pipeline should produce a JSON file like this:

```json
{
  "metadata": {
    "title": "Space Title Here",
    "source_file": "space_audio.mp3",
    "duration": 3600.0,
    "processed_at": "2026-03-31T12:00:00Z"
  },
  "segments": [
    {
      "id": 0,
      "start": 0.0,
      "end": 2.5,
      "text": "今日はありがとうございます",
      "tokens": [
        { "surface": "今日", "reading": "きょう" },
        { "surface": "は", "reading": null },
        { "surface": "ありがとうございます", "reading": null }
      ],
      "zh": "今天谢谢大家"
    },
    {
      "id": 1,
      "start": 2.5,
      "end": 5.1,
      "text": "早速始めましょう",
      "tokens": [
        { "surface": "早速", "reading": "さっそく" },
        { "surface": "始め", "reading": "はじめ" },
        { "surface": "ましょう", "reading": null }
      ],
      "zh": "那我们马上开始吧"
    }
  ]
}
```

Key rules:
- `reading` is `null` for tokens that don't need furigana (pure hiragana, pure katakana, punctuation, etc.)
- `reading` should be in **hiragana**, not katakana
- `zh` field is optional — the player should handle segments where `zh` is missing or null
- Segment `id` is a sequential integer matching array index, used for alignment

## Web Player Frontend

A **single HTML file** that provides:

### Audio Playback
- Standard HTML5 `<audio>` element with play/pause, seek, and progress bar
- Support common audio formats (mp3, m4a, wav)

### Subtitle Display
- As audio plays, highlight/scroll to the current segment based on timestamps
- Each segment shows two lines:
  - **Line 1**: Japanese text with furigana using HTML `<ruby>` / `<rt>` tags
  - **Line 2**: Chinese translation (if available) in a slightly different style/color
- Clicking on a segment should seek the audio to that segment's start time
- Auto-scroll to keep the current segment visible

### File Loading
- The player should accept the JSON file and audio file via file input / drag-and-drop
- No server needed — everything runs client-side

### Styling
- Clean, readable typography optimized for Japanese text with furigana
- Dark mode preferred (easier on the eyes for long listening sessions)
- The furigana should be clearly readable but not overwhelming
- Current segment should be visually distinct (highlighted background or similar)
- Past segments slightly dimmed, upcoming segments at normal opacity

## Development Environment

- **Machine**: MacBook Pro M1 Max, 64GB RAM
- **Python version**: 3.11+ (whatever is current on the machine)
- **Key Python dependencies**:
  - `mlx-whisper` — Whisper inference optimized for Apple Silicon
  - `fugashi` — Python wrapper for MeCab morphological analyzer
  - `unidic-lite` — lightweight dictionary for MeCab/fugashi
- **Frontend**: vanilla HTML/CSS/JS, single file, no build tools or frameworks needed

## CLI Interface

The script should be invoked like:

```bash
# Step 1: Transcribe and generate furigana
python process.py transcribe input_audio.mp3 -o transcript.json

# Step 2 (manual): user translates via Claude chat, saves translations

# Step 3: Merge translations back in
python process.py merge transcript.json translations.json -o final.json
```

Where `translations.json` is simply a JSON array of Chinese strings in segment order:

```json
["今天谢谢大家", "那我们马上开始吧", ...]
```

This keeps the manual translation step as frictionless as possible — the user just needs Claude to output a JSON array of strings.

### Optional future flag:

```bash
# Auto-translate via API (future enhancement)
python process.py transcribe input_audio.mp3 -o final.json --translate --api deepl
```

## Project Structure

```
space-subtitler/
├── process.py          # Main CLI script
├── player.html         # Web player (single file)
├── requirements.txt    # Python dependencies
├── README.md           # Setup and usage instructions
└── examples/           # Example JSON output for testing the player
    └── sample.json
```

## Summary of Key Decisions

| Decision | Choice | Rationale |
|---|---|---|
| ASR model | Whisper `large-v3` via `mlx-whisper` | Highest quality, user prefers accuracy over speed |
| Furigana | MeCab via `fugashi` + `unidic-lite` | Battle-tested Japanese morphological analysis |
| Translation (MVP) | Manual via Claude chat | No API key needed, user has Claude subscription |
| Translation (future) | Pluggable — DeepL Free, Qwen-MT, Claude Haiku, or DeepSeek | Architecture supports easy swap-in |
| Frontend | Single HTML file, vanilla JS | Simplest possible, no build tools |
| Backend | None — CLI produces files, player consumes them | No server needed for personal use |
| Platform | macOS, M1 Max 64GB | `mlx-whisper` optimized for Apple Silicon |
| Output format | JSON with timestamps, tokens, readings, translations | Structured for easy player consumption |
| Subtitle display | Japanese with `<ruby>` furigana + Chinese below | Native HTML furigana support |
| Audio input (MVP) | Manual file upload | Future: `yt-dlp` for X Space URLs |
