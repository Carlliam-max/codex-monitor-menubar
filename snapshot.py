import json
from collections import defaultdict
from contextlib import closing
from pathlib import Path
import sqlite3
import subprocess
import sys

from context_token_inspector import summarize_session_fast, usage_summary_from_token_info


codex = Path.home() / ".codex"
database = codex / "state_5.sqlite"
roots = [(codex / folder).resolve() for folder in ("sessions", "archived_sessions")]


def read_sidebar():
    try:
        data = json.loads((codex / ".codex-global-state.json").read_text())
        sidebar = data if isinstance(data, dict) else {}
    except (OSError, ValueError):
        sidebar = {}

    # Desktop stores current project assignments in SQLite. The legacy JSON
    # can lag behind, including when a chat is moved out of a project.
    settings_db = codex / ".codex-global-state.sqlite"
    try:
        with closing(sqlite3.connect(settings_db.as_uri() + "?mode=ro", uri=True, timeout=1)) as db:
            settings = db.execute(
                """SELECT scope, key, value FROM settings
                   WHERE (scope = 'global' AND key IN (
                       'app-server-project-id-by-legacy-project-id-by-host',
                       'local-projects', 'thread-project-assignments', 'projectless-thread-ids'
                   )) OR (scope LIKE 'electron-owner-atoms:%' AND key = 'chatgpt-sidebar-state-v2')"""
            ).fetchall()
    except sqlite3.Error:
        return sidebar

    for scope, key, value in settings:
        try:
            decoded = json.loads(value)
        except (TypeError, ValueError):
            continue
        expected_type = list if key == "projectless-thread-ids" else dict
        if not isinstance(decoded, expected_type):
            continue
        # Replace each whole value so deleted assignments cannot survive a merge.
        if scope == "global":
            sidebar[key] = decoded
        else:
            owner = sidebar.get(scope)
            sidebar[scope] = {**(owner if isinstance(owner, dict) else {}), key: decoded}
    return sidebar


def project_labels(db, sidebar):
    labels = {}
    by_root = defaultdict(set)
    aliases = sidebar.get("app-server-project-id-by-legacy-project-id-by-host", {}).get(
        f"local:{codex}", {}
    )
    try:
        registered = db.execute(
            """SELECT p.id, p.name, r.path FROM projects p
               LEFT JOIN project_roots r ON r.project_id = p.id"""
        ).fetchall()
    except sqlite3.OperationalError:
        registered = []
    for project_id, label, path in registered:
        project_id = aliases.get(project_id, project_id)
        labels[project_id] = label
        if path:
            by_root[Path(path).resolve()].add(project_id)

    cloud_labels = {}
    for key, owner in sidebar.items():
        if not key.startswith("electron-owner-atoms:") or not isinstance(owner, dict):
            continue
        for account, value in owner.get("chatgpt-sidebar-state-v2", {}).items():
            for project in value.get("projects", []):
                cloud_labels[account, project["id"]] = project["name"]
                labels[project["id"]] = project["name"]

    for project_id, project in sidebar.get("local-projects", {}).items():
        backing = project.get("chatGptBacking")
        label = (cloud_labels.get((backing.get("accountId"), backing.get("projectId")))
                 if backing else project.get("name"))
        canonical_id = aliases.get(project_id, project_id)
        labels[project_id] = labels[canonical_id] = label
        for path in project.get("rootPaths", []):
            by_root[Path(path).resolve()].add(canonical_id)
    return labels, by_root


sidebar = read_sidebar()
assignments = sidebar.get("thread-project-assignments", {})
projectless = set(sidebar.get("projectless-thread-ids", []))
with closing(sqlite3.connect(database.as_uri() + "?mode=ro", uri=True, timeout=1)) as db:
    columns = {row[1] for row in db.execute("PRAGMA table_info(threads)")}
    project_column = "project_id" if "project_id" in columns else "NULL"
    rows = db.execute(
        f"""SELECT id, rollout_path, COALESCE(NULLIF(name, ''), NULLIF(title, ''), id),
                    cwd, {project_column}
           FROM threads
           WHERE archived = 0 AND (thread_source = 'user' OR thread_source IS NULL)
           ORDER BY updated_at DESC LIMIT 35"""
    ).fetchall()
    try:
        labels, by_root = project_labels(db, sidebar)
    except (sqlite3.Error, AttributeError, KeyError, TypeError, ValueError, OSError):
        labels, by_root = {}, {}

# The menu bar process keeps these summaries in memory across refreshes.
previous = json.load(sys.stdin) if "--cache-stdin" in sys.argv else {}
compressed_cache = {}
pending = {}
compressed_by_session = {}


def load_compressed(paths):
    if not paths:
        return {}
    node = Path("/Applications/ChatGPT.app/Contents/Resources/node")
    reader = Path(__file__).with_name("read_compressed.cjs")
    try:
        output = subprocess.check_output(
            [str(node), str(reader), *paths], stderr=subprocess.DEVNULL, timeout=45
        )
        return json.loads(output)
    except (OSError, ValueError, subprocess.SubprocessError):
        return {}


def belongs_to_local_store(path):
    return any(path.is_relative_to(root) for root in roots)


for session_id, raw_path, *_ in rows:
    path = Path(raw_path).resolve()
    if path.suffix == ".jsonl" and path.is_file():
        continue
    if path.suffix == ".jsonl":
        path = Path(str(path) + ".zst").resolve()
    if not path.name.endswith(".jsonl.zst") or not belongs_to_local_store(path):
        continue
    try:
        stat = path.stat()
    except OSError:
        continue
    stamp = [str(path), stat.st_mtime_ns, stat.st_size, stat.st_ino]
    compressed_by_session[session_id] = str(path)
    cached = previous.get(str(path))
    if cached and cached["stamp"] == stamp:
        compressed_cache[str(path)] = cached
    else:
        pending[str(path)] = stamp

for path, info in load_compressed(pending).items():
    compressed_cache[path] = {
        "stamp": pending[path],
        "usage": usage_summary_from_token_info(info or {}),
    }


sessions = []
for session_id, raw_path, title, cwd, project_id in rows:
    path = Path(raw_path).resolve()
    compressed = compressed_cache.get(compressed_by_session.get(session_id))
    if compressed:
        usage = compressed["usage"]
    else:
        if path.suffix != ".jsonl" or not belongs_to_local_store(path):
            continue
        try:
            usage = summarize_session_fast(path)
        except (OSError, ValueError):
            continue
    if usage["session_total_tokens"] is None:
        continue
    project_name = None
    if session_id not in projectless:
        explicit_project = assignments.get(session_id, {}).get("projectId") or project_id
        if explicit_project:
            project_name = labels.get(explicit_project)
        elif cwd:
            matching_roots = by_root.get(Path(cwd).resolve(), set())
            if len(matching_roots) == 1:
                project_name = labels.get(next(iter(matching_roots)))
    sessions.append(
        {
            "id": session_id,
            "title": title,
            "project_name": project_name,
            **{key: value for key, value in usage.items()
               if key.startswith(("latest_", "session_")) or key == "context_window"},
        }
    )
print(json.dumps({"sessions": sessions, "cache": json.dumps(compressed_cache)}, ensure_ascii=False))
