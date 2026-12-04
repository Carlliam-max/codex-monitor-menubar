import json
from contextlib import closing
from pathlib import Path
import sqlite3

from context_token_inspector import summarize_session_fast


codex = Path.home() / ".codex"
database = codex / "state_5.sqlite"
roots = [(codex / folder).resolve() for folder in ("sessions", "archived_sessions")]

with closing(sqlite3.connect(database.as_uri() + "?mode=ro", uri=True, timeout=1)) as db:
    rows = db.execute(
        """SELECT id, rollout_path, COALESCE(NULLIF(name, ''), NULLIF(title, ''), id)
           FROM threads
           WHERE archived = 0 AND (thread_source = 'user' OR thread_source IS NULL)
           ORDER BY updated_at DESC LIMIT 35"""
    ).fetchall()

sessions = []
for session_id, raw_path, title in rows:
    path = Path(raw_path).resolve()
    if path.suffix != ".jsonl" or not any(path.is_relative_to(root) for root in roots):
        continue
    try:
        usage = summarize_session_fast(path)
    except (OSError, ValueError):
        continue
    if usage["session_total_tokens"] is None:
        continue
    sessions.append(
        {
            "id": session_id,
            "title": " ".join(title.strip("「」").split())[:90],
            **{key: value for key, value in usage.items()
               if key.startswith(("latest_", "session_")) or key == "context_window"},
        }
    )
print(json.dumps(sessions, ensure_ascii=False))
