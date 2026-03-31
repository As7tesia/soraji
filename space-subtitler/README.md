# Space Subtitler

A tool for adding synced Japanese subtitles (with furigana) and Chinese translations to X (Twitter) Spaces audio.

## Setup

```bash
pip install -r requirements.txt
```

Requires macOS with Apple Silicon (uses `mlx-whisper` for optimized inference).

## Usage

### 1. Transcribe audio

```bash
python process.py transcribe input_audio.mp3 -o transcript.json -t "Space Title"
```

This outputs:
- `transcript.json` — structured JSON with timestamps, Japanese text, and furigana tokens
- `transcript_for_translation.txt` — formatted prompt to paste into Claude for Chinese translation

### 2. Translate (manual step)

Copy the contents of `*_for_translation.txt` and paste into a Claude chat. Claude will return a JSON array of Chinese strings. Save that array to a file:

```bash
# Save Claude's output to translations.json, e.g.:
# ["早上好", "今天谢谢大家", "那我们马上开始吧", ...]
```

### 3. Merge translations

```bash
python process.py merge transcript.json translations.json -o final.json
```

### 4. Open the player

Open `player.html` in a browser, then load the JSON and audio file.

**Keyboard shortcuts:**
- `Space` — play / pause
- `←` / `→` — seek 5 seconds
- `↑` / `↓` — previous / next segment

## Project Structure

```
space-subtitler/
├── process.py          # CLI: transcribe + merge
├── player.html         # Web player (single file)
├── requirements.txt    # Python dependencies
├── README.md           # This file
└── examples/
    └── sample.json     # Sample JSON for testing the player
```
