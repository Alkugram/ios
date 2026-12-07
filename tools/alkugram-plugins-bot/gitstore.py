"""Every published plugin is a bare git repository: `repos/<slug>.git`.

* `main` holds the released versions: every publish (new plugin, update, admin's direct file) is one commit with
  the plugin file as the only file of the tree, tagged `v<version>`.
* Other branches are changes proposed by anyone (or the owner's own experiments). Merging one into `main` goes
  through the normal update moderation; when it is published, the commit on `main` gets the branch head as its
  second parent, so the history shows a real merge.
* A fork starts as a copy of the parent's `main` history; its own versions are committed on top.

Commits carry trailers the bot reads back: `Version`, `File-Id` (the Telegram file id, so a version can be sent
again without re-uploading). Authors are written as their public @username (or name) with a no-reply address:
a downloaded bundle exposes nothing a Telegram profile doesn't.

Only plumbing commands are used (hash-object, mktree, commit-tree, update-ref): there is no working tree, so no
checkout, merge conflicts or locks to clean up.
"""

import os
import re
import shutil
import subprocess
import tempfile
import time
from pathlib import Path

ROOT = Path(os.environ.get("REPOS_DIR") or Path(__file__).with_name("repos"))
MAIN = "main"
NOREPLY = "noreply@plugins.alkugram"
_SEP = "\x1f"


class GitError(RuntimeError):
    pass


def _git(slug_or_path, *args: str, data: bytes | None = None, env: dict | None = None) -> bytes:
    path = slug_or_path if isinstance(slug_or_path, Path) else repo_path(slug_or_path)
    full_env = dict(os.environ, GIT_TERMINAL_PROMPT="0", LC_ALL="C")
    if env:
        full_env.update(env)
    proc = subprocess.run(["git", f"--git-dir={path}", *args], input=data, capture_output=True, env=full_env)
    if proc.returncode != 0:
        raise GitError(f"git {' '.join(args)}: {proc.stderr.decode(errors='replace').strip()}")
    return proc.stdout


def repo_path(slug: str) -> Path:
    return ROOT / f"{slug}.git"


def exists(slug: str) -> bool:
    return (repo_path(slug) / "HEAD").exists()


def init(slug: str) -> None:
    """A fresh repository; one left from a deleted plugin with the same slug is moved aside."""
    path = repo_path(slug)
    if path.exists():
        attic = ROOT / "_deleted"
        attic.mkdir(parents=True, exist_ok=True)
        shutil.move(str(path), str(attic / f"{slug}-{int(time.time())}.git"))
    ROOT.mkdir(parents=True, exist_ok=True)
    subprocess.run(["git", "init", "--bare", "-q", "-b", MAIN, str(path)], check=True, capture_output=True)


def fork(parent: str, slug: str) -> None:
    """The fork gets the parent's `main` history (no other branches, no tags: its versions are its own)."""
    if not exists(parent):
        init(slug)
        return
    init(slug)
    head = head_of(parent, MAIN)
    if head:
        _git(slug, "fetch", "-q", "--no-tags", str(repo_path(parent)), f"refs/heads/{MAIN}:refs/heads/{MAIN}")


def valid_branch(name: str) -> bool:
    return bool(re.fullmatch(r"[a-z0-9][a-z0-9._-]{0,23}", name)) and name != MAIN and ".." not in name \
        and not name.endswith((".", ".lock"))


def branch_name(value: str) -> str:
    """Turns free text (an @username, a phrase) into a branch name, or '' if nothing is left."""
    name = re.sub(r"[^a-z0-9._-]+", "-", value.lower().lstrip("@")).strip("-._")[:24].strip("-._")
    return name if valid_branch(name) else ""


def head_of(slug: str, branch: str) -> str | None:
    try:
        return _git(slug, "rev-parse", "-q", "--verify", f"refs/heads/{branch}^{{commit}}").decode().strip() or None
    except GitError:
        return None


def commit(slug: str, branch: str, content: bytes, file_name: str, message: str, author: str,
           version: str = "", file_id: str = "", base: str = MAIN, merge_from: str | None = None,
           tag: bool = False) -> str:
    """Commits `content` as the branch's only file. A new branch starts from `base`'s head."""
    if not exists(slug):
        init(slug)
    blob = _git(slug, "hash-object", "-w", "--stdin", data=content).decode().strip()
    safe_name = os.path.basename(file_name) or "plugin.plugin"
    tree = _git(slug, "mktree", data=f"100644 blob {blob}\t{safe_name}\n".encode()).decode().strip()
    parent = head_of(slug, branch) or head_of(slug, base)
    trailers = []
    if version:
        trailers.append(f"Version: {version}")
    if file_id:
        trailers.append(f"File-Id: {file_id}")
    text = message.strip() or (f"v{version}" if version else "update")
    if trailers:
        text += "\n\n" + "\n".join(trailers)
    args = ["commit-tree", tree]
    if parent:
        args += ["-p", parent]
    if merge_from and merge_from != parent:
        args += ["-p", merge_from]
    who = (author or "unknown").replace("<", "").replace(">", "").strip() or "unknown"
    env = {"GIT_AUTHOR_NAME": who, "GIT_AUTHOR_EMAIL": NOREPLY,
           "GIT_COMMITTER_NAME": "AlkuGram Plugins", "GIT_COMMITTER_EMAIL": NOREPLY}
    sha = _git(slug, *args, data=text.encode(), env=env).decode().strip()
    _git(slug, "update-ref", f"refs/heads/{branch}", sha, *([parent] if parent and head_of(slug, branch) else []))
    if tag and version:
        tag_name = "v" + re.sub(r"[^0-9A-Za-z._-]+", "-", version).strip("-.")
        if tag_name != "v":
            _git(slug, "update-ref", f"refs/tags/{tag_name}", sha)
    return sha


def delete_branch(slug: str, branch: str) -> None:
    if branch != MAIN and head_of(slug, branch):
        _git(slug, "update-ref", "-d", f"refs/heads/{branch}")


def log(slug: str, branch: str, limit: int = 8) -> list[dict]:
    """Newest first: sha, subject, author, time, version and file id (from the trailers), parents count."""
    if not head_of(slug, branch):
        return []
    fmt = _SEP.join(["%H", "%s", "%an", "%at", "%P",
                     "%(trailers:key=Version,valueonly,separator=)", "%(trailers:key=File-Id,valueonly,separator=)"])
    out = _git(slug, "log", f"-{limit}", f"--format={fmt}%x1e", f"refs/heads/{branch}").decode(errors="replace")
    commits = []
    for record in out.split("\x1e"):
        record = record.strip("\n")
        if not record:
            continue
        sha, subject, author, at, parents, version, file_id = (record.split(_SEP) + [""] * 7)[:7]
        commits.append({"sha": sha, "subject": subject, "author": author, "at": float(at or 0),
                        "merge": len(parents.split()) > 1, "version": version.strip(), "file_id": file_id.strip()})
    return commits


def count(slug: str, branch: str, since: str | None = None) -> int:
    """Commits on `branch` (that are not on `since`)."""
    if not head_of(slug, branch):
        return 0
    spec = [f"refs/heads/{branch}"] + ([f"^refs/heads/{since}"] if since and head_of(slug, since) else [])
    return int(_git(slug, "rev-list", "--count", *spec).decode().strip() or 0)


def resolve(slug: str, short: str) -> str | None:
    if not re.fullmatch(r"[0-9a-f]{6,40}", short):
        return None
    try:
        return _git(slug, "rev-parse", "-q", "--verify", f"{short}^{{commit}}").decode().strip() or None
    except GitError:
        return None


def file_at(slug: str, sha: str) -> tuple[str, bytes] | None:
    """The plugin file of a commit: (file name, bytes)."""
    try:
        listing = _git(slug, "ls-tree", sha).decode(errors="replace").strip().splitlines()
    except GitError:
        return None
    for line in listing:
        meta, _, name = line.partition("\t")
        parts = meta.split()
        if len(parts) == 3 and parts[1] == "blob":
            return name, _git(slug, "cat-file", "blob", parts[2])
    return None


def bundle(slug: str) -> bytes:
    """`git bundle` of all branches and tags: `git clone <slug>.bundle` gives a normal repository."""
    with tempfile.TemporaryDirectory() as tmp:
        target = Path(tmp) / f"{slug}.bundle"
        _git(slug, "bundle", "create", "-q", str(target), "HEAD", "--branches", "--tags")
        return target.read_bytes()
