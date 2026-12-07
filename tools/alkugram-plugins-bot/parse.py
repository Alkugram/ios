"""Plugin file metadata and a heuristic risk scan.

Two formats (see alkugram-plugin-skill/PLUGIN_API.md):
* `.plugin` (exteraGram-style Python): module-level `__id__ = "..."`, `__name__`, `__description__`, `__author__`,
  `__version__`, `__min_version__`; settings come from `def create_settings`.
* `.js`: `// @name ...` header comments in the first 40 lines; settings come from `AlkuGram.settings(`.
"""

import re

EXTENSIONS = (".plugin", ".js")

_PY_META = re.compile(
    r"""^__(id|name|description|author|version|min_version)__\s*=\s*(?:"{3}(.*?)"{3}|'{3}(.*?)'{3}|"((?:[^"\\]|\\.)*)"|'((?:[^'\\]|\\.)*)')""",
    re.M | re.S,
)
_JS_META = re.compile(r"^\s*//\s*@(id|name|description|author|version|min_version|minVersion)\s+(.+?)\s*$")

# (pattern, label) — shown to moderators only; a hit is a reason to read the code, not a verdict.
_RISKS_PY = [
    (r"\bsubprocess\b|\bos\.system\b|\bos\.popen\b", "запуск процессов (subprocess/os.system)"),
    (r"\bsocket\b", "сырые сокеты (socket)"),
    (r"\beval\s*\(|\bexec\s*\(|\bcompile\s*\(", "выполнение кода (eval/exec)"),
    (r"\bmarshal\b|\bzlib\.decompress\b|base64\.b64decode\s*\(", "упакованный/закодированный код"),
    (r"__import__\s*\(|importlib", "динамический импорт"),
]
_RISKS_JS = [
    (r"\beval\s*\(|\bnew\s+Function\s*\(", "выполнение кода (eval/Function)"),
    (r"atob\s*\(", "закодированный код (atob)"),
]
_RISKS_COMMON = [
    (r"api\.telegram\.org/bot", "отправка данных боту (Bot API)"),
    (r"discord(?:app)?\.com/api/webhooks|webhook", "отправка на вебхук"),
    (r"deleteAccount|DeleteAccount|account\.delete", "удаление аккаунта"),
    (r"resetAuthorization|ResetAuthorization|auth\.|getPassword|GetPassword|session", "сессии / пароль"),
    (r"payments\.|sendStars|StarGift|transfer", "платежи / подарки"),
    (r"joinChannel|JoinChannel|channels\.join", "вступление в каналы"),
]


def is_plugin_file(name: str) -> bool:
    return name.lower().endswith(EXTENSIONS)


def ext_of(name: str) -> str:
    return "js" if name.lower().endswith(".js") else "plugin"


def parse_meta(text: str, file_name: str) -> dict:
    meta: dict[str, str] = {}
    if ext_of(file_name) == "js":
        for line in text.splitlines()[:40]:
            m = _JS_META.match(line)
            if m:
                key = "min_version" if m.group(1) == "minVersion" else m.group(1)
                meta.setdefault(key, m.group(2).strip())
        meta["settings"] = "AlkuGram.settings(" in text
    else:
        for m in _PY_META.finditer(text):
            value = next(g for g in m.groups()[1:] if g is not None)
            meta.setdefault(m.group(1), value.strip())
        meta["settings"] = re.search(r"def\s+create_settings\s*\(", text) is not None
    if not meta.get("id") and meta.get("name"):
        meta["id"] = re.sub(r"[^a-z0-9]+", "-", meta["name"].lower()).strip("-")
    return meta


def risk_flags(text: str, file_name: str) -> list[str]:
    rules = (_RISKS_JS if ext_of(file_name) == "js" else _RISKS_PY) + _RISKS_COMMON
    return [label for pattern, label in rules if re.search(pattern, text)]


def slugify(value: str) -> str:
    slug = re.sub(r"[^a-z0-9]+", "-", value.lower()).strip("-")
    return (slug or "plugin")[:40].strip("-") or "plugin"


def version_tuple(v: str) -> tuple[int, ...]:
    return tuple(int(x) for x in re.findall(r"\d+", v)[:4]) or (0,)


def version_ok(v: str, minimum: str) -> bool:
    return version_tuple(v) >= version_tuple(minimum)
