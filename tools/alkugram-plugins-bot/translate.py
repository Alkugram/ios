"""RU <-> EN translation of plugin card fields through the local FreeDeepseekAPI (OpenAI-compatible)."""

import json
import logging
import os
import re

import aiohttp

DEEPSEEK_BASE_URL = os.environ.get("DEEPSEEK_BASE_URL", "http://127.0.0.1:9655").rstrip("/")
DEEPSEEK_MODEL = os.environ.get("DEEPSEEK_MODEL", "deepseek-chat")

_SYSTEM = """You translate the text fields of a Telegram client plugin card between Russian and English.

You get a JSON object {"target": "ru" | "en", "fields": {name: text}}. Return ONLY a JSON object with the same keys,
each value translated into the target language. No code fences, nothing else.

- Keep commands, code, prefixes like ".v", file names, URLs, @usernames, numbers and product names (AlkuGram,
  Telegram, exteraGram, OpenRouter, ...) exactly as they are.
- Keep line breaks. Write short, natural text, the way a plugin catalog describes a plugin.
- If a value is already in the target language, return it unchanged."""

_FENCE = re.compile(r"^```(?:json)?\s*|\s*```$", re.I)


def detect_lang(text: str) -> str:
    cyr = len(re.findall(r"[а-яёА-ЯЁ]", text))
    lat = len(re.findall(r"[a-zA-Z]", text))
    return "ru" if cyr >= lat * 0.5 and cyr > 0 else "en"


async def translate_fields(fields: dict[str, str], target: str) -> dict[str, str] | None:
    """Translated copy of `fields`, or None when the translator is unavailable."""
    fields = {k: v for k, v in fields.items() if v}
    if not fields:
        return {}
    payload = {
        "model": DEEPSEEK_MODEL,
        "temperature": 0.2,
        "stream": False,
        "messages": [
            {"role": "system", "content": _SYSTEM},
            {"role": "user", "content": json.dumps({"target": target, "fields": fields}, ensure_ascii=False)},
        ],
    }
    try:
        async with aiohttp.ClientSession(timeout=aiohttp.ClientTimeout(total=120)) as session:
            async with session.post(
                f"{DEEPSEEK_BASE_URL}/v1/chat/completions",
                json=payload,
                headers={"x-agent-session": "plugins-bot-translate"},
            ) as response:
                body = await response.json(content_type=None)
        content = body["choices"][0]["message"]["content"]
        if isinstance(content, list):
            content = "".join(p.get("text", "") for p in content if isinstance(p, dict))
        result = json.loads(_FENCE.sub("", content.strip()))
        return {k: str(result.get(k) or fields[k]).strip() for k in fields}
    except Exception:  # noqa: BLE001 — translator is best effort, moderators can fix by hand
        logging.exception("translation failed")
        return None
