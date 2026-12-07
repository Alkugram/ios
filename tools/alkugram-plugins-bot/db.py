"""SQLite storage: plugins, submissions, update subscriptions, users, settings."""

import json
import sqlite3
import time
from pathlib import Path

DB_PATH = Path(__file__).with_name("plugins.db")
_conn: sqlite3.Connection | None = None


def conn() -> sqlite3.Connection:
    global _conn
    if _conn is None:
        _conn = sqlite3.connect(DB_PATH)
        _conn.row_factory = sqlite3.Row
        _conn.executescript(
            """
            CREATE TABLE IF NOT EXISTS plugins (
                slug TEXT PRIMARY KEY,
                plugin_id TEXT,
                owner_id INTEGER,
                data TEXT NOT NULL,
                file_id TEXT NOT NULL,
                file_name TEXT NOT NULL,
                channel_msg_id INTEGER,
                hidden INTEGER NOT NULL DEFAULT 0,
                created REAL NOT NULL,
                updated REAL NOT NULL
            );
            CREATE TABLE IF NOT EXISTS submissions (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                user_id INTEGER NOT NULL,
                username TEXT,
                kind TEXT NOT NULL,            -- new | update
                slug TEXT,                     -- target plugin for updates
                data TEXT NOT NULL,
                file_id TEXT NOT NULL,
                file_name TEXT NOT NULL,
                status TEXT NOT NULL,          -- draft | pending | scheduled | approved | rejected | cancelled | abandoned
                admin_msgs TEXT NOT NULL DEFAULT '[]',
                reason TEXT,
                created REAL NOT NULL
            );
            CREATE TABLE IF NOT EXISTS subs (
                user_id INTEGER NOT NULL,
                slug TEXT NOT NULL,
                PRIMARY KEY (user_id, slug)
            );
            CREATE TABLE IF NOT EXISTS users (
                user_id INTEGER PRIMARY KEY,
                username TEXT,
                lang TEXT,
                quiz_passed INTEGER NOT NULL DEFAULT 0,
                first_seen REAL NOT NULL
            );
            CREATE TABLE IF NOT EXISTS branches (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                slug TEXT NOT NULL,
                name TEXT NOT NULL,
                owner_id INTEGER NOT NULL,
                status TEXT NOT NULL DEFAULT 'open',   -- open | merging | merged | deleted
                created REAL NOT NULL,
                UNIQUE(slug, name)
            );
            CREATE TABLE IF NOT EXISTS actions (     -- anti-spam: what a user did and when
                user_id INTEGER NOT NULL,
                kind TEXT NOT NULL,                  -- send | branch | commit | fork
                at REAL NOT NULL
            );
            CREATE INDEX IF NOT EXISTS actions_user ON actions(user_id, kind, at);
            CREATE TABLE IF NOT EXISTS bans (        -- admin: no submissions, branches or forks anywhere
                user_id INTEGER PRIMARY KEY,
                reason TEXT,
                at REAL NOT NULL
            );
            CREATE TABLE IF NOT EXISTS blocks (      -- a plugin's author: no branches from this user
                slug TEXT NOT NULL,
                user_id INTEGER NOT NULL,
                at REAL NOT NULL,
                PRIMARY KEY (slug, user_id)
            );
            CREATE TABLE IF NOT EXISTS settings (
                key TEXT PRIMARY KEY,
                value TEXT NOT NULL
            );
            """
        )
        _migrate(_conn)
    return _conn


# ---- settings ---------------------------------------------------------------

def get_setting(key: str, default: str = "") -> str:
    row = conn().execute("SELECT value FROM settings WHERE key=?", (key,)).fetchone()
    return row["value"] if row else default


def set_setting(key: str, value: str) -> None:
    conn().execute("INSERT OR REPLACE INTO settings(key, value) VALUES (?, ?)", (key, value))
    conn().commit()


# ---- users ------------------------------------------------------------------

_USER_COLUMNS = {
    "first_name": "TEXT", "last_name": "TEXT", "language_code": "TEXT", "is_premium": "INTEGER NOT NULL DEFAULT 0",
    "last_seen": "REAL", "blocked": "INTEGER NOT NULL DEFAULT 0",
}


def _migrate(c: sqlite3.Connection) -> None:
    have = {r[1] for r in c.execute("PRAGMA table_info(users)")}
    for name, decl in _USER_COLUMNS.items():
        if name not in have:
            c.execute(f"ALTER TABLE users ADD COLUMN {name} {decl}")
    c.commit()


def touch_user(user) -> None:
    """Every user who ever wrote to the bot or pressed its buttons, with their latest profile."""
    now = time.time()
    conn().execute(
        "INSERT INTO users(user_id, username, first_name, last_name, language_code, is_premium, first_seen, last_seen) "
        "VALUES (?, ?, ?, ?, ?, ?, ?, ?) "
        "ON CONFLICT(user_id) DO UPDATE SET username=excluded.username, first_name=excluded.first_name, "
        "last_name=excluded.last_name, language_code=excluded.language_code, is_premium=excluded.is_premium, "
        "last_seen=excluded.last_seen, blocked=0",
        (user.id, user.username, user.first_name, user.last_name, user.language_code, 1 if user.is_premium else 0,
         now, now),
    )
    conn().commit()


def set_blocked(user_id: int) -> None:
    conn().execute("UPDATE users SET blocked=1 WHERE user_id=?", (user_id,))
    conn().commit()


def users_report() -> list[dict]:
    """All users with their submission counts; submitters first."""
    rows = conn().execute(
        """
        SELECT u.*,
               COUNT(s.id) AS submissions,
               SUM(s.status='pending') AS pending,
               SUM(s.status IN ('approved','scheduled')) AS approved,
               SUM(s.status='rejected') AS rejected,
               MAX(s.created) AS last_submission,
               (SELECT COUNT(*) FROM plugins p WHERE p.owner_id=u.user_id) AS plugins
        FROM users u
        LEFT JOIN submissions s ON s.user_id=u.user_id AND s.status NOT IN ('draft','abandoned','cancelled')
        GROUP BY u.user_id
        ORDER BY submissions DESC, u.last_seen DESC
        """
    ).fetchall()
    return [dict(r) for r in rows]


def submitter_count() -> int:
    return conn().execute(
        "SELECT COUNT(DISTINCT user_id) FROM submissions WHERE status NOT IN ('draft','abandoned','cancelled')"
    ).fetchone()[0]


def active_users(days: int) -> int:
    return conn().execute("SELECT COUNT(*) FROM users WHERE last_seen>?", (time.time() - days * 86400,)).fetchone()[0]


def get_lang(user_id: int) -> str | None:
    row = conn().execute("SELECT lang FROM users WHERE user_id=?", (user_id,)).fetchone()
    return row["lang"] if row else None


def set_lang(user_id: int, lang: str) -> None:
    conn().execute("UPDATE users SET lang=? WHERE user_id=?", (lang, user_id))
    conn().commit()


def quiz_passed(user_id: int) -> bool:
    row = conn().execute("SELECT quiz_passed FROM users WHERE user_id=?", (user_id,)).fetchone()
    return bool(row and row["quiz_passed"])


def set_quiz_passed(user_id: int) -> None:
    conn().execute("UPDATE users SET quiz_passed=1 WHERE user_id=?", (user_id,))
    conn().commit()


def user_count() -> int:
    return conn().execute("SELECT COUNT(*) FROM users").fetchone()[0]


# ---- plugins ----------------------------------------------------------------

def _plugin(row: sqlite3.Row | None) -> dict | None:
    if row is None:
        return None
    p = dict(row)
    p["data"] = json.loads(p["data"])
    return p


def get_plugin(slug: str) -> dict | None:
    return _plugin(conn().execute("SELECT * FROM plugins WHERE slug=?", (slug,)).fetchone())


def plugin_by_plugin_id(plugin_id: str) -> dict | None:
    return _plugin(conn().execute("SELECT * FROM plugins WHERE plugin_id=?", (plugin_id,)).fetchone())


def list_plugins(category: str | None = None, include_hidden: bool = False) -> list[dict]:
    rows = conn().execute(
        "SELECT * FROM plugins" + ("" if include_hidden else " WHERE hidden=0") + " ORDER BY updated DESC"
    ).fetchall()
    out = [_plugin(r) for r in rows]
    if category:
        out = [p for p in out if category in p["data"].get("categories", [])]
    return out


def plugins_of(user_id: int) -> list[dict]:
    rows = conn().execute("SELECT * FROM plugins WHERE owner_id=? ORDER BY updated DESC", (user_id,)).fetchall()
    return [_plugin(r) for r in rows]


def search_plugins(query: str) -> list[dict]:
    q = query.casefold()
    found = []
    for p in list_plugins():
        d = p["data"]
        hay = " ".join(
            [d.get("name", ""), d.get("author", "")]
            + [d.get(f, {}).get(l, "") for f in ("description", "usage") for l in ("ru", "en")]
        ).casefold()
        if q in hay:
            found.append(p)
    return found


def unique_slug(base: str) -> str:
    slug, n = base, 2
    while get_plugin(slug) is not None:
        slug = f"{base[:60]}-{n}"
        n += 1
    return slug


def save_plugin(slug: str, plugin_id: str, owner_id: int, data: dict, file_id: str, file_name: str,
                channel_msg_id: int | None) -> None:
    now = time.time()
    conn().execute(
        "INSERT INTO plugins(slug, plugin_id, owner_id, data, file_id, file_name, channel_msg_id, created, updated) "
        "VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?) "
        "ON CONFLICT(slug) DO UPDATE SET plugin_id=excluded.plugin_id, data=excluded.data, file_id=excluded.file_id, "
        "file_name=excluded.file_name, channel_msg_id=COALESCE(excluded.channel_msg_id, channel_msg_id), "
        "updated=excluded.updated",
        (slug, plugin_id, owner_id, json.dumps(data, ensure_ascii=False), file_id, file_name, channel_msg_id, now, now),
    )
    conn().commit()


def update_plugin_data(slug: str, data: dict, touch: bool = False) -> None:
    if touch:
        conn().execute("UPDATE plugins SET data=?, updated=? WHERE slug=?",
                       (json.dumps(data, ensure_ascii=False), time.time(), slug))
    else:
        conn().execute("UPDATE plugins SET data=? WHERE slug=?", (json.dumps(data, ensure_ascii=False), slug))
    conn().commit()


def set_plugin_hidden(slug: str, hidden: bool) -> None:
    conn().execute("UPDATE plugins SET hidden=? WHERE slug=?", (1 if hidden else 0, slug))
    conn().commit()


def delete_plugin(slug: str) -> None:
    conn().execute("DELETE FROM plugins WHERE slug=?", (slug,))
    conn().execute("DELETE FROM subs WHERE slug=?", (slug,))
    conn().execute("DELETE FROM branches WHERE slug=?", (slug,))
    conn().commit()


def plugins_updated_since(ts: float) -> list[dict]:
    rows = conn().execute(
        "SELECT * FROM plugins WHERE hidden=0 AND updated>? AND updated>created+60 ORDER BY updated DESC", (ts,)
    ).fetchall()
    return [_plugin(r) for r in rows]


# ---- submissions ------------------------------------------------------------

def _sub(row: sqlite3.Row | None) -> dict | None:
    if row is None:
        return None
    s = dict(row)
    s["data"] = json.loads(s["data"])
    s["admin_msgs"] = json.loads(s["admin_msgs"])
    return s


def create_submission(user_id: int, username: str | None, kind: str, slug: str | None, data: dict,
                      file_id: str, file_name: str) -> int:
    # one draft per user: a new file replaces the unfinished one
    conn().execute("UPDATE submissions SET status='abandoned' WHERE user_id=? AND status='draft'", (user_id,))
    cur = conn().execute(
        "INSERT INTO submissions(user_id, username, kind, slug, data, file_id, file_name, status, created) "
        "VALUES (?, ?, ?, ?, ?, ?, ?, 'draft', ?)",
        (user_id, username, kind, slug, json.dumps(data, ensure_ascii=False), file_id, file_name, time.time()),
    )
    conn().commit()
    return cur.lastrowid


def get_submission(sub_id: int) -> dict | None:
    return _sub(conn().execute("SELECT * FROM submissions WHERE id=?", (sub_id,)).fetchone())


def draft_of(user_id: int) -> dict | None:
    return _sub(conn().execute(
        "SELECT * FROM submissions WHERE user_id=? AND status='draft' ORDER BY id DESC LIMIT 1", (user_id,)
    ).fetchone())


def update_submission(sub_id: int, **fields) -> None:
    if "data" in fields:
        fields["data"] = json.dumps(fields["data"], ensure_ascii=False)
    if "admin_msgs" in fields:
        fields["admin_msgs"] = json.dumps(fields["admin_msgs"])
    cols = ", ".join(f"{k}=?" for k in fields)
    conn().execute(f"UPDATE submissions SET {cols} WHERE id=?", (*fields.values(), sub_id))
    conn().commit()


def pending_submissions() -> list[dict]:
    rows = conn().execute("SELECT * FROM submissions WHERE status='pending' ORDER BY id").fetchall()
    return [_sub(r) for r in rows]


def submissions_with_status(status: str) -> list[dict]:
    rows = conn().execute("SELECT * FROM submissions WHERE status=? ORDER BY id", (status,)).fetchall()
    return [_sub(r) for r in rows]


def pending_of(user_id: int) -> list[dict]:
    rows = conn().execute(
        "SELECT * FROM submissions WHERE user_id=? AND status='pending' ORDER BY id", (user_id,)
    ).fetchall()
    return [_sub(r) for r in rows]


OPEN_STATUSES = ("draft", "pending", "scheduled")


def open_submissions_of(user_id: int) -> list[dict]:
    """The user's submissions that are not decided yet: drafts, in review, approved and waiting for their time."""
    rows = conn().execute(
        "SELECT * FROM submissions WHERE user_id=? AND status IN ('draft','pending','scheduled') ORDER BY id DESC",
        (user_id,),
    ).fetchall()
    return [_sub(r) for r in rows]


def open_submission(plugin_id: str, exclude_id: int | None = None) -> dict | None:
    """The newest undecided submission (from anyone) of the plugin with this id."""
    return _sub(conn().execute(
        "SELECT * FROM submissions WHERE status IN ('draft','pending','scheduled') "
        "AND json_extract(data, '$.plugin_id')=? AND id IS NOT ? ORDER BY id DESC LIMIT 1",
        (plugin_id, exclude_id),
    ).fetchone())


# ---- subscriptions ----------------------------------------------------------

def is_subscribed(user_id: int, slug: str) -> bool:
    return conn().execute("SELECT 1 FROM subs WHERE user_id=? AND slug=?", (user_id, slug)).fetchone() is not None


def set_subscribed(user_id: int, slug: str, on: bool) -> None:
    if on:
        conn().execute("INSERT OR IGNORE INTO subs(user_id, slug) VALUES (?, ?)", (user_id, slug))
    else:
        conn().execute("DELETE FROM subs WHERE user_id=? AND slug=?", (user_id, slug))
    conn().commit()


def subscribers(slug: str) -> list[int]:
    return [r[0] for r in conn().execute("SELECT user_id FROM subs WHERE slug=?", (slug,)).fetchall()]


def subscriptions_of(user_id: int) -> list[dict]:
    rows = conn().execute(
        "SELECT p.* FROM plugins p JOIN subs s ON s.slug=p.slug WHERE s.user_id=? ORDER BY p.updated DESC",
        (user_id,),
    ).fetchall()
    return [_plugin(r) for r in rows]


# ---- git branches (the refs live in repos/<slug>.git, see gitstore.py) --------

def get_branch(branch_id: int) -> dict | None:
    row = conn().execute("SELECT * FROM branches WHERE id=?", (branch_id,)).fetchone()
    return dict(row) if row else None


def branch_by_name(slug: str, name: str) -> dict | None:
    row = conn().execute("SELECT * FROM branches WHERE slug=? AND name=?", (slug, name)).fetchone()
    return dict(row) if row else None


def add_branch(slug: str, name: str, owner_id: int) -> dict:
    """Creates the record, or reopens a deleted / merged one with the same name for the new owner."""
    conn().execute(
        "INSERT INTO branches(slug, name, owner_id, status, created) VALUES (?, ?, ?, 'open', ?) "
        "ON CONFLICT(slug, name) DO UPDATE SET owner_id=excluded.owner_id, status='open', created=excluded.created "
        "WHERE branches.status IN ('deleted', 'merged')",
        (slug, name, owner_id, time.time()),
    )
    conn().commit()
    return branch_by_name(slug, name)


def branches_of(slug: str) -> list[dict]:
    """Open branches first (main on top), then merged ones; deleted ones are left out."""
    rows = conn().execute(
        "SELECT * FROM branches WHERE slug=? AND status!='deleted' "
        "ORDER BY name!='main', status NOT IN ('open','merging'), created DESC", (slug,)
    ).fetchall()
    return [dict(r) for r in rows]


def set_branch_status(branch_id: int, status: str) -> None:
    conn().execute("UPDATE branches SET status=? WHERE id=?", (status, branch_id))
    conn().commit()


def set_branch_owner(slug: str, name: str, owner_id: int) -> None:
    conn().execute("UPDATE branches SET owner_id=? WHERE slug=? AND name=?", (owner_id, slug, name))
    conn().commit()


def forks_of(slug: str) -> list[dict]:
    rows = conn().execute(
        "SELECT * FROM plugins WHERE hidden=0 AND json_extract(data, '$.fork_of')=? ORDER BY updated DESC", (slug,)
    ).fetchall()
    return [_plugin(r) for r in rows]


def username_of(user_id: int) -> str | None:
    row = conn().execute("SELECT username, first_name FROM users WHERE user_id=?", (user_id,)).fetchone()
    if not row:
        return None
    return f"@{row['username']}" if row["username"] else row["first_name"]


# ---- anti-spam ----------------------------------------------------------------

def record_action(user_id: int, kind: str) -> None:
    now = time.time()
    conn().execute("INSERT INTO actions(user_id, kind, at) VALUES (?, ?, ?)", (user_id, kind, now))
    conn().execute("DELETE FROM actions WHERE at<?", (now - 7 * 86400,))
    conn().commit()


def actions_since(user_id: int, kind: str, seconds: float) -> int:
    return conn().execute("SELECT COUNT(*) FROM actions WHERE user_id=? AND kind=? AND at>?",
                          (user_id, kind, time.time() - seconds)).fetchone()[0]


def ban(user_id: int, reason: str) -> None:
    conn().execute("INSERT OR REPLACE INTO bans(user_id, reason, at) VALUES (?, ?, ?)", (user_id, reason, time.time()))
    conn().commit()


def unban(user_id: int) -> bool:
    cur = conn().execute("DELETE FROM bans WHERE user_id=?", (user_id,))
    conn().commit()
    return cur.rowcount > 0


def ban_of(user_id: int) -> dict | None:
    row = conn().execute("SELECT * FROM bans WHERE user_id=?", (user_id,)).fetchone()
    return dict(row) if row else None


def bans() -> list[dict]:
    return [dict(r) for r in conn().execute("SELECT * FROM bans ORDER BY at DESC").fetchall()]


def block(slug: str, user_id: int, on: bool) -> None:
    if on:
        conn().execute("INSERT OR IGNORE INTO blocks(slug, user_id, at) VALUES (?, ?, ?)", (slug, user_id, time.time()))
    else:
        conn().execute("DELETE FROM blocks WHERE slug=? AND user_id=?", (slug, user_id))
    conn().commit()


def is_blocked(slug: str, user_id: int) -> bool:
    return conn().execute("SELECT 1 FROM blocks WHERE slug=? AND user_id=?", (slug, user_id)).fetchone() is not None


def user_id_by_username(username: str) -> int | None:
    row = conn().execute("SELECT user_id FROM users WHERE lower(username)=lower(?)", (username.lstrip("@"),)).fetchone()
    return row[0] if row else None
