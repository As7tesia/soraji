# Soraji — TODO

## In Progress
- [ ] Show elapsed time on processing view (e.g. "Transcribing... 3m 42s") — track `started_at` in job state, return it in `/api/spaces/{id}/status`, display a live counter in the frontend processing view

## Bugs / Polish
- [ ] Error messages on processing view overflow the window — needs text wrapping or truncation
- [ ] yt-dlp needs to be in the venv (was missing, now installed — add to requirements.txt)

## Planned
- [ ] Segment loop / A-B repeat for listening practice
- [ ] Export (SRT, plain text, Anki cards)
- [ ] Tauri or py2app wrapper for a proper .app bundle
- [ ] Accept X Space URL without the full https:// prefix gracefully
- [ ] Delete confirmation should not use browser `confirm()` — use in-app modal
