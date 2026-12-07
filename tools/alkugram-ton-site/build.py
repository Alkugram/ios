#!/usr/bin/env python3
"""Builds index.html for 7222.ton from src.html and the bot's feature list.

The feature catalog is the one @AlkuHelperbot shows (~/channel-nav-bot/features.py),
so the site and the bot never disagree. Run: python3 tools/alkugram-ton-site/build.py  →  dist/ton (7222.ton) and dist/web (alkugram.lol).
The web build drops everything between <!--TON--> and <!--/TON--> (the "site runs in TON" banner).
Deploy TON: scp -r dist/ton/* finland:/var/www/7222ton/
Deploy web: npx wrangler deploy  (Worker "alkugram-site", static assets from dist/web)
"""
import json
import os
import re
import shutil
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
BOT = os.path.expanduser(os.environ.get("ALKUGRAM_BOT_DIR", "~/channel-nav-bot"))

sys.path.insert(0, BOT)
import features as f  # noqa: E402

cats = []
for c in f.CATEGORIES:
    items = []
    for it in c["items"]:
        items.append({
            "n": it.name,
            "d": it.description("ios") if it.ios else it.description("android"),
            "dA": it.description("android") if (it.android and it.android_desc) else None,
            "ios": it.ios,
            "and": it.android,
        })
    cats.append({"key": c["key"], "kind": c["kind"], "title": c["title"], "items": items})

count = sum(len(c["items"]) for c in cats)
data = json.dumps(cats, ensure_ascii=False, separators=(",", ":")).replace("</", "<\\/")
src = open(os.path.join(HERE, "src.html"), encoding="utf-8").read()
page = src.replace("__FEATURES__", data).replace("__COUNT__", str(count))
variants = {
    "ton": page.replace("<!--TON-->\n", "").replace("<!--/TON-->\n", ""),
    "web": re.sub(r"[ \t]*<!--TON-->.*?<!--/TON-->\n", "", page, flags=re.S),
}
for name, html in variants.items():
    out = os.path.join(HERE, "dist", name)
    shutil.rmtree(out, ignore_errors=True)
    shutil.copytree(os.path.join(HERE, "assets"), os.path.join(out, "assets"))
    open(os.path.join(out, "index.html"), "w", encoding="utf-8").write(html)
    if name == "web":  # Cloudflare Workers static assets: HTML always fresh, assets cached a day
        open(os.path.join(out, "_headers"), "w").write(
            "/\n  Cache-Control: no-cache\n/index.html\n  Cache-Control: no-cache\n"
            "/assets/*\n  Cache-Control: public, max-age=86400\n")
    print(f"dist/{name}/index.html: {count} features, {len(html) // 1024} KB")
