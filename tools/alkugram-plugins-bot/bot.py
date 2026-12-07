"""AlkuGram plugins bot and channel.

Users: catalog by category, search (also inline), plugin cards with the file, update notifications, profile.
Authors: a rules quiz once, then send a .plugin / .js file → the bot reads its metadata, asks for the description
(if the file has none), the usage and the categories, translates RU <-> EN itself and shows the channel post preview
with buttons to fix any field. The same file id from the same author is an update ("what's new" instead).
Moderators (MOD_CHAT_ID: groups and/or admins' DMs) vote for / against with a reason; admins (ADMIN_IDS) edit any
field, re-translate, approve (publish now or at the author's "not before" time) or decline with a reason.
Admins also edit / hide / repost / delete published plugins, set "Checked on" and the minimum version, post a
digest of updated plugins and export the users (everyone who used the bot, with their submissions).

One screen per chat: buttons edit the bot's current message; after the user types or sends a file, the bot deletes
its previous screen (and the user's message) and sends the next one below. /start always sends a fresh menu and
forgets the old one. Moderation cards and notifications are records and stay.

The bot must be an admin of the channel with the right to post and edit messages.
"""

import asyncio
import csv
import datetime
import html
import io
import logging
import os
import re
import time

from aiogram import BaseMiddleware, Bot, Dispatcher, F, Router
from aiogram.client.default import DefaultBotProperties
from aiogram.enums import ChatType, ParseMode
from aiogram.exceptions import TelegramBadRequest, TelegramForbiddenError, TelegramRetryAfter
from aiogram.filters import Command, CommandObject, CommandStart, StateFilter, or_f
from aiogram.fsm.context import FSMContext
from aiogram.fsm.state import State, StatesGroup
from aiogram.types import (
    BufferedInputFile,
    CallbackQuery,
    ForceReply,
    InlineKeyboardButton,
    InlineKeyboardMarkup,
    InlineQuery,
    InlineQueryResultCachedDocument,
    InputMediaDocument,
    LinkPreviewOptions,
    Message,
)
from dotenv import load_dotenv

load_dotenv()

import db  # noqa: E402
import gitstore  # noqa: E402
import parse  # noqa: E402
import post  # noqa: E402
from post import esc, t  # noqa: E402
from translate import detect_lang, translate_fields  # noqa: E402

BOT_TOKEN = os.environ["BOT_TOKEN"]
CHANNEL = post.CHANNEL
CHANNEL_ID: int | str = os.environ.get("CHANNEL_ID") or f"@{CHANNEL}"
if isinstance(CHANNEL_ID, str) and CHANNEL_ID.lstrip("-").isdigit():
    CHANNEL_ID = int(CHANNEL_ID)
ADMIN_IDS = {int(x) for x in os.environ.get("ADMIN_IDS", "").replace(" ", "").split(",") if x}
MOD_CHAT_IDS = [int(x) for x in (os.environ.get("MOD_CHAT_ID") or ",".join(map(str, ADMIN_IDS))).replace(" ", "").split(",") if x]
MAX_FILE_MB = int(os.environ.get("MAX_FILE_MB", "8"))
DEFAULT_MIN_VERSION = os.environ.get("MIN_APP_VERSION", "13.0")
DEFAULT_CHECKED_VERSION = os.environ.get("CHECKED_VERSION", "13.2")
MSK = datetime.timezone(datetime.timedelta(hours=3))
PAGE = 8
CAPTION_LIMIT = 1024
TEXT_LIMIT = 4096

router = Router()
BOT_USERNAME = ""
NO_PREVIEW = LinkPreviewOptions(is_disabled=True)


# ---- small helpers ----------------------------------------------------------

def min_version() -> str:
    return db.get_setting("min_version", DEFAULT_MIN_VERSION)


def checked_version() -> str:
    return db.get_setting("checked_version", DEFAULT_CHECKED_VERSION)


def is_admin(user_id: int) -> bool:
    return user_id in ADMIN_IDS


def lang_of(user) -> str:
    saved = db.get_lang(user.id)
    if saved in ("ru", "en"):
        return saved
    code = (user.language_code or "").lower()
    return "ru" if code[:2] in ("ru", "uk", "be", "kk") else "en"


def tg_len(text: str) -> int:
    """Visible length of Telegram HTML in UTF-16 units, as Telegram counts it."""
    visible = html.unescape(re.sub(r"<[^>]+>", "", text))
    return len(visible.encode("utf-16-le")) // 2


def fit(variants, limit: int) -> str:
    last = ""
    for text in variants:
        last = text
        if tg_len(text) <= limit:
            return text
    return last


def channel_caption(data: dict, slug: str | None) -> str:
    return fit(post.post_variants(data, BOT_USERNAME, slug), CAPTION_LIMIT)


def channel_link(msg_id: int | None) -> str:
    return f"https://t.me/{CHANNEL}/{msg_id}" if msg_id else ""


def user_link(user_id: int, name: str) -> str:
    return f'<a href="tg://user?id={user_id}">{esc(name)}</a>'


def fmt_time(ts: float) -> str:
    return datetime.datetime.fromtimestamp(ts, MSK).strftime("%d.%m.%Y %H:%M МСК")


def parse_when(text: str) -> float | None:
    m = re.fullmatch(r"\s*(\d{1,2})\.(\d{1,2})(?:\.(\d{2,4}))?\s+(\d{1,2}):(\d{2})\s*", text)
    if not m:
        return None
    day, month, year, hour, minute = m.groups()
    now = datetime.datetime.now(MSK)
    year = int(year) + (2000 if year and len(year) == 2 else 0) if year else now.year
    try:
        when = datetime.datetime(year, int(month), int(day), int(hour), int(minute), tzinfo=MSK)
    except ValueError:
        return None
    if when < now and not m.group(3):
        when = when.replace(year=year + 1)
    return when.timestamp() if when > now else None


def kb(rows: list[list[tuple[str, str]]]) -> InlineKeyboardMarkup:
    return InlineKeyboardMarkup(inline_keyboard=[
        [InlineKeyboardButton(text=txt, url=data[4:]) if data.startswith("url:")
         else InlineKeyboardButton(text=txt, callback_data=data) for txt, data in row]
        for row in rows if row
    ])


async def delete_quietly(chat_id, message_id: int | None) -> None:
    if message_id:
        try:
            await bot.delete_message(chat_id, message_id)
        except (TelegramBadRequest, TelegramForbiddenError):
            pass


# ---- one screen per chat ------------------------------------------------------

async def show(state: FSMContext, chat_id: int, text: str, markup=None, edit: Message | None = None,
               doc: str | None = None, fresh: bool = False, user_msg: Message | None = None) -> Message:
    """Shows the bot's current screen.

    With `edit` (the message whose button was pressed) a text screen is edited in place. Otherwise — and when the
    old screen can't become the new one (a file card <-> text) — the previous screen is deleted and a new message
    is sent at the bottom. `user_msg` (what the user just typed) is deleted too. `fresh` (/start, /admin) sends a
    new screen and leaves the old one alone.
    """
    old = (await state.get_data()).get("screen")
    if user_msg is not None:
        await delete_quietly(chat_id, user_msg.message_id)
    if edit is not None and doc is None and edit.text is not None:
        try:
            await edit.edit_text(text, reply_markup=markup, link_preview_options=NO_PREVIEW)
            if old and old != edit.message_id:
                await delete_quietly(chat_id, old)
            await state.update_data(screen=edit.message_id)
            return edit
        except TelegramBadRequest as e:
            if "not modified" in str(e):
                await state.update_data(screen=edit.message_id)
                return edit
    if not fresh:
        await delete_quietly(chat_id, old)
        if edit is not None and edit.message_id != old:
            await delete_quietly(chat_id, edit.message_id)
    if doc:
        msg = await bot.send_document(chat_id, doc, caption=text, reply_markup=markup)
    else:
        msg = await bot.send_message(chat_id, text, reply_markup=markup, link_preview_options=NO_PREVIEW)
    await state.update_data(screen=msg.message_id)
    return msg


async def reset(state: FSMContext) -> None:
    """Leaves the current flow but remembers the screen message."""
    screen = (await state.get_data()).get("screen")
    await state.clear()
    if screen:
        await state.update_data(screen=screen)


class Users(BaseMiddleware):
    async def __call__(self, handler, event, data):
        user = data.get("event_from_user")
        if user and not user.is_bot:
            try:
                db.touch_user(user)
            except Exception:  # noqa: BLE001
                logging.exception("touch_user")
        return await handler(event, data)


class Flood(BaseMiddleware):
    """More than FLOOD_EVENTS updates in FLOOD_WINDOW seconds → the user is ignored for FLOOD_MUTE seconds."""
    def __init__(self) -> None:
        self.hits: dict[int, list[float]] = {}
        self.muted: dict[int, float] = {}

    async def __call__(self, handler, event, data):
        user = data.get("event_from_user")
        if not user or is_admin(user.id):
            return await handler(event, data)
        now = time.time()
        if self.muted.get(user.id, 0) > now:
            if isinstance(event, CallbackQuery):
                try:
                    await event.answer(t("flood", lang_of(user)))
                except TelegramBadRequest:
                    pass
            return None
        hits = [x for x in self.hits.get(user.id, []) if x > now - FLOOD_WINDOW] + [now]
        self.hits[user.id] = hits
        if len(hits) > FLOOD_EVENTS:
            self.muted[user.id] = now + FLOOD_MUTE
            self.hits[user.id] = []
            logging.warning("flood: user %s muted for %ss", user.id, FLOOD_MUTE)
            if isinstance(event, CallbackQuery):
                await event.answer(t("flood", lang_of(user)), show_alert=True)
            elif isinstance(event, Message) and event.chat.type == ChatType.PRIVATE:
                await bot.send_message(event.chat.id, t("flood", lang_of(user)))
            return None
        if len(self.hits) > 5000:  # forget quiet users
            self.hits = {k: v for k, v in self.hits.items() if v and v[-1] > now - FLOOD_WINDOW}
            self.muted = {k: v for k, v in self.muted.items() if v > now}
        return await handler(event, data)


FLOOD_EVENTS, FLOOD_WINDOW, FLOOD_MUTE = 25, 10, 60
# kind → (how many, per seconds, period word): non-admins only
LIMITS = {"send": (5, 86400, "p_day"), "branch": (5, 86400, "p_day"), "commit": (10, 3600, "p_hour"),
          "fork": (3, 86400, "p_day")}
MAX_OPEN_BRANCHES = 3  # per user in one plugin


def guard(user_id: int, lang: str, kind: str | None = None) -> str | None:
    """Why this user can't do `kind` now (ban or rate limit), or None."""
    if is_admin(user_id):
        return None
    banned = db.ban_of(user_id)
    if banned:
        return t("banned", lang, reason=f" ({esc(banned['reason'])})" if banned.get("reason") else "")
    if kind:
        n, period, word = LIMITS[kind]
        if db.actions_since(user_id, kind, period) >= n:
            return t("limit", lang, n=n, what=t("w_" + kind, lang), period=t(word, lang))
    return None


def proposal_block(plugin: dict, user_id: int, lang: str) -> str | None:
    """Whether a non-owner may push branches to this plugin."""
    if plugin["owner_id"] == user_id or is_admin(user_id):
        return None
    if plugin["data"].get("proposals") == "closed":
        return t("proposals_closed", lang)
    if db.is_blocked(plugin["slug"], user_id):
        return t("blocked_here", lang)
    return None


class Flow(StatesGroup):
    quiz = State()
    file = State()
    desc = State()
    usage = State()
    changelog = State()
    value = State()      # editing one field: data tgt, field, origin, prompt
    vote_reason = State()
    reject_reason = State()
    checked = State()
    minver = State()
    branch_name = State()  # git: naming a new branch (gslug in the state)
    branch_msg = State()   # git: the commit message for the file in `bfile`


# ---- targets: "s<id>" = submission, "p<slug>" = published plugin --------------

def load(tgt: str) -> tuple[dict, dict] | None:
    if tgt.startswith("s"):
        sub = db.get_submission(int(tgt[1:]))
        return (sub["data"], sub) if sub else None
    plugin = db.get_plugin(tgt[1:])
    return (plugin["data"], plugin) if plugin else None


def store(tgt: str, data: dict) -> None:
    if tgt.startswith("s"):
        db.update_submission(int(tgt[1:]), data=data)
    else:
        db.update_plugin_data(tgt[1:], data)


def user_context(tgt: str, obj: dict) -> bool:
    """The author fills their own draft; everything else is moderation."""
    return tgt.startswith("s") and obj["status"] == "draft"


def may_edit(user_id: int, tgt: str, obj: dict) -> bool:
    if user_context(tgt, obj):
        return obj["user_id"] == user_id
    return is_admin(user_id)


async def set_text_field(data: dict, field: str, value: str) -> bool:
    """Writes a two-language field from text in either language; translates the other. False if translation failed."""
    src = detect_lang(value)
    other = "en" if src == "ru" else "ru"
    data.setdefault(field, {})[src] = value
    result = await translate_fields({field: value}, other)
    if result is None:
        data[field][other] = value
        data["_translate_failed"] = True
        return False
    data[field][other] = result.get(field, value)
    return True


async def retranslate(data: dict, src: str) -> bool:
    other = "en" if src == "ru" else "ru"
    fields = {f: data.get(f, {}).get(src, "") for f in ("description", "usage", "changelog")}
    result = await translate_fields(fields, other)
    if result is None:
        return False
    for f, v in result.items():
        data.setdefault(f, {})[other] = v
    data.pop("_translate_failed", None)
    return True


# ---- start, menu, language --------------------------------------------------

def main_menu(lang: str) -> InlineKeyboardMarkup:
    return kb([
        [(t("catalog", lang), "m:cat"), (t("profile", lang), "m:prof")],
        [(t("suggest", lang), "m:sub")],
    ])


def welcome(lang: str) -> str:
    return t("welcome", lang, bot=BOT_USERNAME, channel=CHANNEL)


@router.message(CommandStart(), F.chat.type == ChatType.PRIVATE)
async def on_start(message: Message, command: CommandObject, state: FSMContext) -> None:
    await state.clear()
    lang = lang_of(message.from_user)
    payload = (command.args or "").strip()
    if payload == "submit":
        await show(state, message.chat.id, submit_text(lang), submit_kb(lang), fresh=True)
        return
    if payload and (plugin := db.get_plugin(payload)) and not plugin["hidden"]:
        await show(state, message.chat.id, card_caption(plugin, lang),
                   card_kb(plugin, lang, message.from_user.id, "m:home"), doc=plugin["file_id"], fresh=True)
        return
    await show(state, message.chat.id, welcome(lang), main_menu(lang), fresh=True)


@router.callback_query(F.data == "m:home")
async def cb_home(call: CallbackQuery, state: FSMContext) -> None:
    await reset(state)
    lang = lang_of(call.from_user)
    await show(state, call.message.chat.id, welcome(lang), main_menu(lang), edit=call.message)
    await call.answer()


@router.callback_query(F.data == "m:lang")
async def cb_lang(call: CallbackQuery, state: FSMContext) -> None:
    lang = "en" if lang_of(call.from_user) == "ru" else "ru"
    db.set_lang(call.from_user.id, lang)
    await show(state, call.message.chat.id, *profile_screen(call.from_user.id, lang), edit=call.message)
    await call.answer()


# ---- catalog ----------------------------------------------------------------

def cat_menu(lang: str) -> tuple[str, InlineKeyboardMarkup]:
    plugins = db.list_plugins()
    rows, row = [], []
    for key, emoji, _, _ in post.CATEGORIES:
        count = sum(1 for p in plugins if key in p["data"].get("categories", []))
        row.append((f"{emoji} {post.cat_name(key, lang)} ({count})", f"c:{key}:0"))
        if len(row) == 2:
            rows.append(row)
            row = []
    rows.append(row)
    rows.append([(f"🧩 {t('all', lang)} ({len(plugins)})", "c:all:0")])
    rows.append([(t("back", lang), "m:home")])
    return t("choose_cat", lang), kb(rows)


@router.callback_query(F.data == "m:cat")
async def cb_catalog(call: CallbackQuery, state: FSMContext) -> None:
    await show(state, call.message.chat.id, *cat_menu(lang_of(call.from_user)), edit=call.message)
    await call.answer()


def plugin_list_kb(plugins: list[dict], page: int, nav_prefix: str, back: str, lang: str) -> InlineKeyboardMarkup:
    chunk = plugins[page * PAGE:(page + 1) * PAGE]
    rows = [[(f"🧩 {p['data']['name']}", f"p:{p['slug']}")] for p in chunk]
    nav = []
    if page > 0:
        nav.append(("◀️", f"{nav_prefix}:{page - 1}"))
    if (page + 1) * PAGE < len(plugins):
        nav.append(("▶️", f"{nav_prefix}:{page + 1}"))
    rows.append(nav)
    rows.append([(t("back", lang), back)])
    return kb(rows)


@router.callback_query(F.data.startswith("c:"))
async def cb_category(call: CallbackQuery, state: FSMContext) -> None:
    lang = lang_of(call.from_user)
    _, key, page = call.data.split(":")
    plugins = db.list_plugins(None if key == "all" else key)
    title = t("all", lang) if key == "all" else f"{post.CAT[key][0]} {post.cat_name(key, lang)}"
    text = f"<b>{esc(title)}</b>" + ("" if plugins else "\n\n" + t("empty", lang))
    await show(state, call.message.chat.id, text, plugin_list_kb(plugins, int(page), f"c:{key}", "m:cat", lang),
               edit=call.message)
    await call.answer()


def card_caption(plugin: dict, lang: str) -> str:
    d = plugin["data"]

    def build(limit: int | None) -> str:
        def cut(s: str) -> str:
            return s if not limit or len(s) <= limit else s[: limit - 1].rstrip() + "…"
        cats = ", ".join(post.cat_name(c, lang) for c in d.get("categories", []))
        lines = [f"🧩 <b>{esc(d['name'])}</b>" + (f" · v{esc(d['version'])}" if d.get("version") else ""),
                 f"👤 {esc(d.get('author'))}"]
        if d.get("fork_name"):
            lines.append(t("git_fork_of", lang, parent=esc(d["fork_name"])))
        lines += ["", esc(cut(d.get("description", {}).get(lang, "")))]
        usage = d.get("usage", {}).get(lang, "")
        if usage:
            lines += ["", f"📖 {esc(cut(usage))}"]
        lines += ["", f"🗂 {esc(cats)}",
                  f"⚙️ {'✔️' if d.get('settings') else '✖️'} · AlkuGram {esc(d.get('min_version', ''))}+"]
        return "\n".join(lines)

    return fit((build(x) for x in (None, 400, 250, 150, 80)), CAPTION_LIMIT)


def card_kb(plugin: dict, lang: str, user_id: int, back: str = "m:cat") -> InlineKeyboardMarkup:
    slug = plugin["slug"]
    subbed = db.is_subscribed(user_id, slug)
    rows = [[(t("sub_off" if subbed else "sub_on", lang), f"ps:{slug}")]]
    if plugin.get("channel_msg_id"):
        rows.append([(t("in_channel", lang), "url:" + channel_link(plugin["channel_msg_id"]))])
    rows.append([(t("git_btn", lang), f"g:{slug}"), (t("fork_btn", lang), f"fk:{slug}")])
    if plugin["owner_id"] == user_id or is_admin(user_id):
        rows.append([(t("upd_btn", lang), f"up:p{slug}")])
    if is_admin(user_id):
        rows.append([("🛠 Админ", f"ap:{slug}")])
    rows.append([(t("back", lang), back)])
    return kb(rows)


@router.callback_query(F.data.startswith("p:"))
async def cb_plugin(call: CallbackQuery, state: FSMContext) -> None:
    plugin = db.get_plugin(call.data[2:])
    if not plugin or (plugin["hidden"] and not is_admin(call.from_user.id)):
        await call.answer("—", show_alert=True)
        return
    lang = lang_of(call.from_user)
    await reset(state)
    await show(state, call.message.chat.id, card_caption(plugin, lang), card_kb(plugin, lang, call.from_user.id),
               edit=call.message, doc=plugin["file_id"])
    await call.answer()


@router.callback_query(F.data.startswith("ps:"))
async def cb_subscribe(call: CallbackQuery) -> None:
    slug = call.data[3:]
    plugin = db.get_plugin(slug)
    if not plugin:
        await call.answer()
        return
    on = not db.is_subscribed(call.from_user.id, slug)
    db.set_subscribed(call.from_user.id, slug, on)
    lang = lang_of(call.from_user)
    markup = call.message.reply_markup
    back = markup.inline_keyboard[-1][0].callback_data if markup and markup.inline_keyboard else None
    if back and back.startswith(("m:", "c:", "pr:", "ms")):
        try:
            await call.message.edit_reply_markup(reply_markup=card_kb(plugin, lang, call.from_user.id, back))
        except TelegramBadRequest:
            pass
    else:  # an update notification: just flip its one button
        try:
            await call.message.edit_reply_markup(reply_markup=kb([[(t("sub_off" if on else "sub_on", lang),
                                                                     f"ps:{slug}")]]))
        except TelegramBadRequest:
            pass
    await call.answer("🔔" if on else "🔕")


@router.inline_query()
async def on_inline(query: InlineQuery) -> None:
    q = query.query.strip()
    plugins = db.search_plugins(q) if q else db.list_plugins()
    results = []
    for p in plugins[:30]:
        d = p["data"]
        results.append(InlineQueryResultCachedDocument(
            id=p["slug"][:64], title=d["name"], document_file_id=p["file_id"],
            description=(d.get("description", {}).get("ru") or "")[:100],
            caption=channel_caption(d, p["slug"]), parse_mode=ParseMode.HTML,
        ))
    await query.answer(results, cache_time=30, is_personal=False)


# ---- profile ----------------------------------------------------------------

def profile_screen(user_id: int, lang: str) -> tuple[str, InlineKeyboardMarkup]:
    text = t("profile_text", lang, mine=len(db.plugins_of(user_id)),
             subs=len(db.subscriptions_of(user_id)), pending=len(db.open_submissions_of(user_id)))
    return text, kb([
        [(t("my_plugins", lang), "pr:mine:0"), (t("my_subs", lang), "pr:subs:0")],
        [(t("my_reqs", lang), "ms")],
        [(t("language", lang), "m:lang")],
        [(t("back", lang), "m:home")],
    ])


@router.callback_query(F.data == "m:prof")
async def cb_profile(call: CallbackQuery, state: FSMContext) -> None:
    await show(state, call.message.chat.id, *profile_screen(call.from_user.id, lang_of(call.from_user)),
               edit=call.message)
    await call.answer()


@router.callback_query(F.data.startswith("pr:"))
async def cb_profile_list(call: CallbackQuery, state: FSMContext) -> None:
    lang = lang_of(call.from_user)
    _, what, page = call.data.split(":")
    plugins = db.plugins_of(call.from_user.id) if what == "mine" else db.subscriptions_of(call.from_user.id)
    title = t("my_plugins" if what == "mine" else "my_subs", lang)
    text = f"<b>{title}</b>" + ("" if plugins else "\n\n" + t("empty", lang))
    await show(state, call.message.chat.id, text, plugin_list_kb(plugins, int(page), f"pr:{what}", "m:prof", lang),
               edit=call.message)
    await call.answer()


# ---- submit: menu, rules, quiz ----------------------------------------------

def submit_text(lang: str) -> str:
    rules = f'\n<a href="{post.RULES_URL}">{t("rules", lang)}</a>' if post.RULES_URL else ""
    return t("submit_menu", lang, rules=rules)


def submit_kb(lang: str) -> InlineKeyboardMarkup:
    return kb([
        [(t("new_plugin", lang), "sb:new")],
        [(t("rules", lang), "sb:rules")],
        [(t("back", lang), "m:home")],
    ])


@router.callback_query(F.data == "m:sub")
async def cb_submit_menu(call: CallbackQuery, state: FSMContext) -> None:
    await reset(state)
    lang = lang_of(call.from_user)
    await show(state, call.message.chat.id, submit_text(lang), submit_kb(lang), edit=call.message)
    await call.answer()


@router.callback_query(F.data == "sb:rules")
async def cb_rules(call: CallbackQuery, state: FSMContext) -> None:
    lang = lang_of(call.from_user)
    await show(state, call.message.chat.id, post.RULES[lang].format(min=min_version()),
               kb([[(t("new_plugin", lang), "sb:new")], [(t("back", lang), "m:sub")]]), edit=call.message)
    await call.answer()


def file_prompt(lang: str, error: str = "") -> str:
    return (f"{error}\n\n" if error else "") + t("send_file", lang, mb=MAX_FILE_MB)


def cancel_kb(lang: str) -> InlineKeyboardMarkup:
    return kb([[(t("cancel", lang), "m:sub")]])


@router.callback_query(F.data == "sb:new")
async def cb_new(call: CallbackQuery, state: FSMContext) -> None:
    lang = lang_of(call.from_user)
    await call.answer()
    if db.quiz_passed(call.from_user.id) or is_admin(call.from_user.id):
        await state.set_state(Flow.file)
        await state.update_data(branch=None, fork_of=None, pending=None, replace=None, in_mod=None)
        await show(state, call.message.chat.id, file_prompt(lang), cancel_kb(lang), edit=call.message)
        return
    await state.set_state(Flow.quiz)
    await state.update_data(quiz=post.new_quiz(lang), step=0)
    await show(state, call.message.chat.id, t("quiz_intro", lang, n=post.QUIZ_LEN),
               kb([[(t("quiz_start", lang), "q:go")], [(t("cancel", lang), "m:sub")]]), edit=call.message)


def quiz_kb(lang: str) -> InlineKeyboardMarkup:
    return kb([[(str(n + 1), f"q:{n}") for n in range(4)], [(t("cancel", lang), "m:sub")]])


@router.callback_query(Flow.quiz, F.data.startswith("q:"))
async def cb_quiz(call: CallbackQuery, state: FSMContext) -> None:
    lang = lang_of(call.from_user)
    st = await state.get_data()
    quiz, step = st["quiz"], st["step"]
    answer = call.data[2:]
    if answer != "go":
        if not post.quiz_right(quiz[step], int(answer)):
            quiz, step = post.new_quiz(lang), 0
            await state.update_data(quiz=quiz, step=0)
            await call.answer(t("quiz_wrong", lang), show_alert=True)
            await show(state, call.message.chat.id, post.quiz_text(lang, 0, quiz[0], min_version()), quiz_kb(lang),
                       edit=call.message)
            return
        step += 1
        if step >= post.QUIZ_LEN:
            db.set_quiz_passed(call.from_user.id)
            await call.answer("✅")
            await state.set_state(Flow.file)
            await state.update_data(branch=None, fork_of=None, pending=None)
            await show(state, call.message.chat.id, file_prompt(lang), cancel_kb(lang), edit=call.message)
            return
        await state.update_data(step=step)
    await show(state, call.message.chat.id, post.quiz_text(lang, step, quiz[step], min_version()), quiz_kb(lang),
               edit=call.message)
    await call.answer()


@router.callback_query(F.data.startswith("q:"))
async def cb_quiz_stale(call: CallbackQuery, state: FSMContext) -> None:
    lang = lang_of(call.from_user)
    await call.answer()
    await show(state, call.message.chat.id, submit_text(lang), submit_kb(lang), edit=call.message)


# ---- submit: file and the first questions --------------------------------------
#
# A file is one of three things:
# - a new file for a submission that is not decided yet (draft, in review, approved and waiting): the author's
#   submission goes back to them as a draft with the new file and everything else kept; a moderator's replacement
#   keeps it in review and swaps the file on the moderation cards;
# - an update of a published plugin (same id): a new "update" submission, or, for an admin's "publish at once",
#   straight into the channel after "what's new";
# - a new plugin.
# The target is either named by a button (state "replace": s<id> / p<slug>) or found by the file's id.

def may_replace(user_id: int, tgt: str, obj: dict) -> bool:
    if tgt.startswith("s"):
        return obj["status"] in db.OPEN_STATUSES and (obj["user_id"] == user_id or is_admin(user_id))
    return obj["owner_id"] == user_id or is_admin(user_id)


def replace_prompt(tgt: str, lang: str, error: str = "") -> str:
    loaded = load(tgt)
    d = loaded[0] if loaded else {}
    return (f"❗️ {error}\n\n" if error else "") + t(
        "send_new_file", lang, name=esc(d.get("name", "?")), mb=MAX_FILE_MB, id=esc(d.get("plugin_id", "?")))


@router.message(F.document, or_f(F.chat.type == ChatType.PRIVATE, StateFilter(Flow.file)), StateFilter(None, Flow.file))
async def on_file(message: Message, state: FSMContext) -> None:
    user = message.from_user
    chat = message.chat.id
    doc = message.document
    name = doc.file_name or ""
    st = await state.get_data() if await state.get_state() == Flow.file.state else {}
    target, in_mod = st.get("replace"), bool(st.get("in_mod"))
    lang = "ru" if in_mod or st.get("direct") else lang_of(user)

    async def fail(error: str) -> None:
        await state.set_state(Flow.file)
        if st.get("branch"):
            br = st["branch"]
            parent = db.get_plugin(br["slug"]) or {"plugin_id": "?"}
            await show(state, chat, f"❗️ {error}\n\n" + t("git_ask_file", lang, b=esc(br["name"]), mb=MAX_FILE_MB,
                                                              id=esc(parent["plugin_id"])),
                       kb([[(t("cancel", lang), f"g:{br['slug']}")]]), user_msg=message)
        elif in_mod:
            await delete_quietly(chat, message.message_id)
            await delete_quietly(chat, st.get("prompt"))
            asked = await message.answer(replace_prompt(target, lang, error), reply_markup=kb([[("✖️ Отмена", "upx")]]))
            await state.update_data(prompt=asked.message_id)
        elif target:
            await show(state, chat, replace_prompt(target, lang, error), kb([[(t("cancel", lang), st.get("back") or "m:sub")]]),
                       user_msg=message)
        else:
            await show(state, chat, file_prompt(lang, "❗️ " + error), cancel_kb(lang), user_msg=message)

    if not parse.is_plugin_file(name):
        await fail(t("bad_ext", lang))
        return
    if not (db.quiz_passed(user.id) or is_admin(user.id)):
        await show(state, chat, submit_text(lang), submit_kb(lang), user_msg=message)
        return
    if (doc.file_size or 0) > MAX_FILE_MB * 1024 * 1024:
        await fail(t("too_big", lang, mb=MAX_FILE_MB))
        return
    if denied := guard(user.id, lang):
        await reset(state)
        await show(state, chat, denied, main_menu(lang), user_msg=message)
        return
    buf = io.BytesIO()
    await bot.download(doc, destination=buf)
    text = buf.getvalue().decode("utf-8", errors="replace")
    meta = parse.parse_meta(text, name)
    if not meta.get("name"):
        await fail(t("no_name", lang))
        return
    field = "// @min_version" if parse.ext_of(name) == "js" else "__min_version__"
    if meta.get("min_version") and not parse.version_ok(meta["min_version"], min_version()):
        await fail(t("old_min", lang, v=esc(meta["min_version"]), min=min_version(), field=field))
        return
    risks = parse.risk_flags(text, name)
    pid = meta["id"]

    if st.get("branch"):  # a commit to a git branch, not a submission
        br = st["branch"]
        plugin = db.get_plugin(br["slug"])
        if not plugin:
            await reset(state)
            return
        if pid != plugin["plugin_id"]:
            await fail(t("id_mismatch", lang, got=esc(pid), want=esc(plugin["plugin_id"])))
            return
        await state.update_data(bfile={"file_id": doc.file_id, "name": name, "version": meta.get("version", "")})
        await ask_commit_message(state, chat, lang, br["slug"], user_msg=message)
        return
    fork = None
    if st.get("fork_of"):
        parent = db.get_plugin(st["fork_of"])
        if parent and pid == parent["plugin_id"]:
            await fail(t("fork_same_id", lang, id=esc(pid)))
            return
        if parent:
            fork = {"slug": parent["slug"], "name": parent["data"]["name"]}

    existing = None
    if target:
        loaded = load(target)
        if not loaded or not may_replace(user.id, target, loaded[1]):
            await reset(state)
            if in_mod:
                await delete_quietly(chat, st.get("prompt"))
                await message.answer("Заявка уже рассмотрена.")
            else:
                await show(state, chat, f"{t('req_closed', lang)}\n\n{welcome(lang)}", main_menu(lang))
            return
        want = loaded[0].get("plugin_id")
        if want and pid != want:
            await fail(t("id_mismatch", lang, got=esc(pid), want=esc(want)))
            return
        if target.startswith("s"):
            await replace_submission_file(message, state, loaded[1], meta, doc, name, risks, lang, in_mod)
            return
        existing = loaded[1]
    # an undecided submission of this plugin takes the file, whoever pressed what
    open_sub = db.open_submission(pid)
    if open_sub:
        if open_sub["user_id"] != user.id and not is_admin(user.id):
            await fail(t("foreign_id", lang, id=esc(pid)))
            return
        await replace_submission_file(message, state, open_sub, meta, doc, name, risks, lang, in_mod)
        return
    existing = existing or db.plugin_by_plugin_id(pid)
    if existing and existing["owner_id"] != user.id and not is_admin(user.id):
        if in_mod or target:
            await fail(t("foreign_id", lang, id=esc(pid)))
            return
        # someone else's plugin: offer a branch (a suggestion to its author) or a fork
        slug = existing["slug"]
        await state.set_state(None)
        await state.update_data(pending={"file_id": doc.file_id, "name": name, "slug": slug,
                                         "version": meta.get("version", "")}, fork_of=None)
        await show(state, chat, t("git_foreign", lang, id=esc(pid)),
                   kb([[(t("git_new_branch", lang), f"gnp:{slug}")], [(t("fork_btn", lang), f"fkp:{slug}")],
                       [(t("cancel", lang), "m:sub")]]), user_msg=message)
        return
    await state.update_data(replace=None, in_mod=None, back=None)

    # the file itself stays in the chat as what the user sent; the bot's screens are replaced below it
    if existing:
        await start_update(state, chat, user, lang, existing, meta, risks, doc.file_id, name,
                           direct=bool(st.get("direct")))
        return
    await start_new(state, chat, user, lang, meta, risks, doc.file_id, name, fork=fork)


async def start_update(state: FSMContext, chat: int, user, lang: str, existing: dict, meta: dict, risks: list,
                       file_id: str, name: str, direct: bool = False, merge: dict | None = None,
                       edit: Message | None = None) -> None:
    """An update submission of a published plugin; asks "what's new" next."""
    data = dict(existing["data"])
    old_version = data.get("version", "?")
    data.update(version=meta.get("version", ""), min_version=meta.get("min_version") or data.get("min_version"),
                settings=bool(meta.get("settings")), ext=parse.ext_of(name), changelog={},
                _old_version=old_version, _risks=risks)
    data.pop("checked_on", None)
    if direct and is_admin(user.id):
        data["_direct"] = True
    if merge:
        data["_merge"] = merge
    sub_id = db.create_submission(user.id, user.username, "update", existing["slug"], data, file_id, name)
    await state.set_state(Flow.changelog)
    await state.update_data(sub=sub_id, direct=None)
    await show(state, chat, t("ask_changelog", lang, name=esc(data["name"]), old=esc(old_version),
                              new=esc(data["version"] or "?")), cancel_kb(lang), edit=edit)


async def start_new(state: FSMContext, chat: int, user, lang: str, meta: dict, risks: list, file_id: str,
                    name: str, fork: dict | None = None, edit: Message | None = None) -> None:
    """A new-plugin submission (or a fork of `fork`); asks the description / usage next."""
    pid = meta["id"]
    author = meta.get("author") or (f"@{user.username}" if user.username else user.full_name)
    data = {
        "name": meta["name"], "author": author, "version": meta.get("version", ""), "plugin_id": pid,
        "ext": parse.ext_of(name), "min_version": meta.get("min_version") or min_version(),
        "settings": bool(meta.get("settings")), "description": {}, "usage": {}, "categories": [],
        "_risks": risks,
    }
    if fork:
        data["fork_of"], data["fork_name"] = fork["slug"], fork["name"]
    sub_id = db.create_submission(user.id, user.username, "new", None, data, file_id, name)
    await state.update_data(sub=sub_id, direct=None, fork_of=None, pending=None)
    if meta.get("description"):
        note = await show(state, chat, t("translating", lang), edit=edit)
        await set_text_field(data, "description", meta["description"])
        db.update_submission(sub_id, data=data)
        await state.set_state(Flow.usage)
        await show(state, chat, t("ask_usage", lang), cancel_kb(lang), edit=note)
    else:
        await state.set_state(Flow.desc)
        await show(state, chat, t("ask_desc", lang), cancel_kb(lang), edit=edit)


async def replace_submission_file(message: Message, state: FSMContext, sub: dict, meta: dict, doc, name: str,
                                  risks: list, lang: str, in_mod: bool) -> None:
    """Puts a new file into an undecided submission; the description, usage, categories etc. are kept."""
    user = message.from_user
    chat = message.chat.id
    data = sub["data"]
    old_v = data.get("version") or "?"
    data.setdefault("_file_history", []).append(
        {"v": old_v, "file": sub["file_name"], "at": time.time(), "by": user.id})
    data.update(version=meta.get("version", ""), settings=bool(meta.get("settings")), ext=parse.ext_of(name),
                _risks=risks)
    if meta.get("min_version"):
        data["min_version"] = meta["min_version"]
    data.pop("_votes", None)  # the votes were for the old file
    new_v = data["version"] or "?"

    if user.id == sub["user_id"] and not in_mod:
        # the author: back to their draft, edit anything, send again
        was = sub["status"]
        db.update_submission(sub["id"], data=data, file_id=doc.file_id, file_name=name, status="draft")
        if was != "draft":
            await refresh_mod_cards(sub["id"])
        await state.set_state(None)
        await state.update_data(sub=sub["id"], replace=None, in_mod=None, direct=None, back=None)
        sub = db.get_submission(sub["id"])
        await show(state, chat, preview_text(sub, lang, t("file_replaced", lang, old=esc(old_v), new=esc(new_v))),
                   author_kb(sub, lang))
        return

    # a moderator fixes it: stays where it is, the cards get the new file
    db.update_submission(sub["id"], data=data, file_id=doc.file_id, file_name=name)
    await resend_mod_files(sub["id"])
    await refresh_mod_cards(sub["id"])
    if user.id != sub["user_id"]:
        await notify(sub["user_id"], "admin_replaced", id=sub["id"], name=esc(data["name"]), v=esc(new_v))
    st = await state.get_data()
    await reset(state)
    if in_mod:
        await delete_quietly(chat, st.get("prompt"))
        await delete_quietly(chat, message.message_id)
        return
    await show(state, chat, f"✅ Файл заявки №{sub['id']} заменён: v{esc(old_v)} → v{esc(new_v)}. "
                            "Карточки модерации обновлены, голоса сброшены.",
               kb([[("📥 Очередь", "aq")], [("◀️ В админку", "adm")]]))


async def finish_update(state: FSMContext, chat: int, sub: dict, lang: str, edit: Message | None = None,
                        user_msg: Message | None = None) -> None:
    """After "what's new": the author sees the preview; an admin's "publish at once" goes to the channel."""
    if sub["data"].get("_direct"):
        data = sub["data"]
        data.pop("_direct", None)
        data["checked_on"] = f"{checked_version()} ({post.today()})"
        db.update_submission(sub["id"], data=data, status="pending")
        await publish(db.get_submission(sub["id"]))
        await reset(state)
        plugin = db.get_plugin(sub["slug"])
        await show(state, chat, "✅ Обновление опубликовано, подписчики уведомлены.\n\n" + admin_plugin_text(plugin),
                   admin_plugin_kb(plugin), edit=edit, user_msg=user_msg)
        return
    await show(state, chat, preview_text(sub, lang), author_kb(sub, lang), edit=edit, user_msg=user_msg)


@router.message(F.chat.type == ChatType.PRIVATE, F.document)
async def on_file_elsewhere(message: Message) -> None:
    """A file while the bot waits for text: drop it, the screen already says what is expected."""
    await delete_quietly(message.chat.id, message.message_id)


async def flow_sub(state: FSMContext, user_id: int) -> dict | None:
    st = await state.get_data()
    sub = db.get_submission(st.get("sub", 0))
    return sub if sub and sub["user_id"] == user_id and sub["status"] == "draft" else None


async def translated_step(message: Message, state: FSMContext, field: str) -> tuple[dict, Message, str] | None:
    """Saves one two-language field of the draft from the user's text, showing "translating…" meanwhile."""
    lang = lang_of(message.from_user)
    sub = await flow_sub(state, message.from_user.id)
    if not sub:
        await reset(state)
        await show(state, message.chat.id, welcome(lang), main_menu(lang), user_msg=message)
        return None
    note = await show(state, message.chat.id, t("translating", lang), user_msg=message)
    await set_text_field(sub["data"], field, message.text.strip())
    db.update_submission(sub["id"], data=sub["data"])
    return sub, note, lang


@router.message(Flow.desc, F.text)
async def on_desc(message: Message, state: FSMContext) -> None:
    step = await translated_step(message, state, "description")
    if step:
        sub, note, lang = step
        await state.set_state(Flow.usage)
        await show(state, message.chat.id, t("ask_usage", lang), cancel_kb(lang), edit=note)


@router.message(Flow.usage, F.text)
async def on_usage(message: Message, state: FSMContext) -> None:
    step = await translated_step(message, state, "usage")
    if step:
        sub, note, lang = step
        await state.set_state(None)
        await show(state, message.chat.id, t("ask_cats", lang, n=post.MAX_CATEGORIES),
                   cats_kb(f"s{sub['id']}", sub["data"], lang), edit=note)


@router.message(Flow.changelog, F.text)
async def on_changelog(message: Message, state: FSMContext) -> None:
    lang = lang_of(message.from_user)
    if message.text.strip() in ("-", "—"):
        sub = await flow_sub(state, message.from_user.id)
        await state.set_state(None)
        if not sub:
            await reset(state)
            await show(state, message.chat.id, welcome(lang), main_menu(lang), user_msg=message)
            return
        await finish_update(state, message.chat.id, sub, lang, user_msg=message)
        return
    step = await translated_step(message, state, "changelog")
    if step:
        sub, note, lang = step
        await state.set_state(None)
        await finish_update(state, message.chat.id, db.get_submission(sub["id"]), lang, edit=note)


# ---- my submissions, replacing a file, releasing an update ------------------------

def req_status(sub: dict, lang: str) -> str:
    return t("st_" + sub["status"], lang) if sub["status"] in db.OPEN_STATUSES else sub["status"]


@router.callback_query(F.data == "ms")
async def cb_my_requests(call: CallbackQuery, state: FSMContext) -> None:
    lang = lang_of(call.from_user)
    await reset(state)
    subs = db.open_submissions_of(call.from_user.id)
    rows = [[(f"№{s['id']} · {s['data'].get('name', '?')} · {req_status(s, lang).split(' ', 1)[0]}", f"msb:{s['id']}")]
            for s in subs[:30]]
    rows.append([(t("back", lang), "m:prof")])
    text = f"<b>{t('my_reqs', lang)}</b>\n\n" + (t("req_hint", lang) if subs else t("empty", lang))
    await show(state, call.message.chat.id, text, kb(rows), edit=call.message)
    await call.answer()


def request_screen(sub: dict, lang: str) -> tuple[str, InlineKeyboardMarkup]:
    d = sub["data"]
    kind = t("kind_update" if sub["kind"] == "update" else "kind_new", lang)
    head = t("req_head", lang, id=sub["id"], kind=kind, status=req_status(sub, lang))
    head += f"\n🧩 <b>{esc(d.get('name', '?'))}</b> v{esc(d.get('version') or '?')} · <code>{esc(sub['file_name'])}</code>"
    if d.get("not_before"):
        head += f"\n🕓 {fmt_time(d['not_before'])}"
    rows = []
    if sub["status"] == "draft":
        rows.append([(t("continue", lang), f"pv:{sub['id']}")])
    rows.append([(t("replace_file", lang), f"up:s{sub['id']}")])
    if sub["status"] in ("pending", "scheduled"):
        rows.append([(t("withdraw", lang), f"wd:{sub['id']}")])
    rows.append([(t("back", lang), "ms")])
    return head + "\n\n" + t("req_hint", lang), kb(rows)


@router.callback_query(F.data.startswith("msb:"))
async def cb_my_request(call: CallbackQuery, state: FSMContext) -> None:
    lang = lang_of(call.from_user)
    sub = db.get_submission(int(call.data[4:]))
    if not sub or sub["user_id"] != call.from_user.id or sub["status"] not in db.OPEN_STATUSES:
        await call.answer(t("req_closed", lang), show_alert=True)
        return
    await reset(state)
    await show(state, call.message.chat.id, *request_screen(sub, lang), edit=call.message)
    await call.answer()


@router.callback_query(F.data.startswith("wd:"))
async def cb_withdraw(call: CallbackQuery) -> None:
    lang = lang_of(call.from_user)
    sid = call.data[3:]
    await call.message.edit_reply_markup(reply_markup=kb([
        [(t("cancel_yes", lang), f"wdy:{sid}"), (t("cancel_no", lang), f"msb:{sid}")]]))
    await call.answer()


@router.callback_query(F.data.startswith("wdy:"))
async def cb_withdraw_yes(call: CallbackQuery, state: FSMContext) -> None:
    lang = lang_of(call.from_user)
    sub = db.get_submission(int(call.data[4:]))
    if not sub or sub["user_id"] != call.from_user.id or sub["status"] not in ("pending", "scheduled"):
        await call.answer(t("req_closed", lang), show_alert=True)
        return
    db.update_submission(sub["id"], status="cancelled")
    await refresh_mod_cards(sub["id"])
    await reset(state)
    await show(state, call.message.chat.id, f"{t('withdrawn', lang, id=sub['id'])}\n\n{welcome(lang)}",
               main_menu(lang), edit=call.message)
    await call.answer()


@router.callback_query(F.data.startswith("up:"))
async def cb_upload(call: CallbackQuery, state: FSMContext) -> None:
    """up:s<id> — a new file for a submission; up:p<slug> — an update of a published plugin.
    Suffix :m — asked from a moderation card (the question goes under it); :d — an admin publishes at once."""
    parts = call.data.split(":")
    tgt, mode = parts[1], (parts[2] if len(parts) > 2 else "")
    loaded = load(tgt)
    lang = "ru" if mode else lang_of(call.from_user)
    if (not loaded or not may_replace(call.from_user.id, tgt, loaded[1])
            or (mode and not is_admin(call.from_user.id))):
        await call.answer(t("req_closed", lang) if loaded else "—", show_alert=True)
        return
    await call.answer()
    await state.set_state(Flow.file)
    await state.update_data(branch=None, fork_of=None, pending=None)
    if mode == "m":
        st = await state.get_data()
        await delete_quietly(call.message.chat.id, st.get("prompt"))
        asked = await call.message.reply(replace_prompt(tgt, lang), reply_markup=kb([[("✖️ Отмена", "upx")]]))
        await state.update_data(replace=tgt, in_mod=True, direct=None, prompt=asked.message_id)
        return
    if tgt.startswith("s"):
        back = f"msb:{tgt[1:]}"
    else:
        back = f"ap:{tgt[1:]}" if mode == "d" else f"p:{tgt[1:]}"
    await state.update_data(replace=tgt, in_mod=None, direct=mode == "d", back=back)
    await show(state, call.message.chat.id, replace_prompt(tgt, lang), kb([[(t("cancel", lang), back)]]),
               edit=call.message)


@router.callback_query(F.data == "upx")
async def cb_upload_cancel(call: CallbackQuery, state: FSMContext) -> None:
    await reset(state)
    await delete_quietly(call.message.chat.id, call.message.message_id)
    await call.answer()


# ---- categories picker (author flow and moderation) ---------------------------

def cats_kb(tgt: str, data: dict, lang: str) -> InlineKeyboardMarkup:
    chosen = data.get("categories", [])
    rows, row = [], []
    for key, emoji, _, _ in post.CATEGORIES:
        mark = "✅ " if key in chosen else ""
        row.append((f"{mark}{emoji} {post.cat_name(key, lang)}", f"k:{tgt}:{key}"))
        if len(row) == 2:
            rows.append(row)
            row = []
    rows.append(row)
    rows.append([(t("done", lang), f"kd:{tgt}")])
    return kb(rows)


@router.callback_query(F.data.startswith("k:"))
async def cb_cat_toggle(call: CallbackQuery) -> None:
    _, tgt, key = call.data.split(":", 2)
    loaded = load(tgt)
    if not loaded or not may_edit(call.from_user.id, tgt, loaded[1]):
        await call.answer("—")
        return
    lang = lang_of(call.from_user) if user_context(tgt, loaded[1]) else "ru"
    data = loaded[0]
    cats = data.setdefault("categories", [])
    if key in cats:
        cats.remove(key)
    elif len(cats) >= post.MAX_CATEGORIES:
        await call.answer(t("max_cat", lang, n=post.MAX_CATEGORIES), show_alert=True)
        return
    else:
        cats.append(key)
    store(tgt, data)
    await call.message.edit_reply_markup(reply_markup=cats_kb(tgt, data, lang))
    await call.answer()


@router.callback_query(F.data.startswith("kd:"))
async def cb_cat_done(call: CallbackQuery, state: FSMContext) -> None:
    tgt = call.data[3:]
    loaded = load(tgt)
    if not loaded or not may_edit(call.from_user.id, tgt, loaded[1]):
        await call.answer("—")
        return
    data, obj = loaded
    if user_context(tgt, obj):
        lang = lang_of(call.from_user)
        if not data.get("categories"):
            await call.answer(t("need_cat", lang), show_alert=True)
            return
        await call.answer()
        sub = db.get_submission(obj["id"])
        await show(state, call.message.chat.id, preview_text(sub, lang), author_kb(sub, lang), edit=call.message)
        return
    await call.answer("✅")
    await after_admin_edit(tgt, call.message)


# ---- preview and the author's field editor --------------------------------------

def preview_text(sub: dict, lang: str, note: str = "") -> str:
    d = sub["data"]
    head = note + t("preview_head", lang)
    if d.get("not_before"):
        head += f"🕓 {fmt_time(d['not_before'])}\n\n"
    body = fit((post.post_html(d, BOT_USERNAME, None, lim, sub["kind"] == "update")
                for lim in (None, 800, 500, 300)), TEXT_LIMIT - tg_len(head) - 10)
    return head + body


def author_kb(sub: dict, lang: str) -> InlineKeyboardMarkup:
    tgt = f"s{sub['id']}"
    d = sub["data"]
    rows = [
        [(t("f_name", lang), f"e:{tgt}:name"), (t("f_author", lang), f"e:{tgt}:author")],
        [(t("f_desc", lang), f"e:{tgt}:description"), (t("f_usage", lang), f"e:{tgt}:usage")],
        [(t("f_settings", lang, v="✔️" if d.get("settings") else "✖️"), f"e:{tgt}:settings"),
         (t("f_min", lang), f"e:{tgt}:min_version")],
        [(t("f_cats", lang), f"e:{tgt}:categories"), (t("f_notbefore", lang), f"e:{tgt}:not_before")],
    ]
    if sub["kind"] == "update":
        rows.append([(t("f_changelog", lang), f"e:{tgt}:changelog")])
    rows.append([(t("send_to_admin", lang), f"send:{sub['id']}")])
    rows.append([(t("cancel", lang), f"cx:{sub['id']}")])
    return kb(rows)


AUTHOR_FIELDS = {
    "name": ("название", "title"), "author": ("автор", "author"), "description": ("описание", "description"),
    "usage": ("использование", "usage"), "min_version": ("минимальная версия", "minimum version"),
    "changelog": ("что нового", "what's new"),
}

FIELD_TITLES = {
    "name": "Название", "author": "Автор", "description": "Описание", "usage": "Использование",
    "min_version": "Минимальная версия", "not_before": "Не раньше", "changelog": "Что нового",
    "description.ru": "Описание RU", "description.en": "Описание EN", "usage.ru": "Использование RU",
    "usage.en": "Использование EN", "changelog.ru": "Что нового RU", "changelog.en": "Что нового EN",
    "checked_on": "Проверено на",
}


def field_value(data: dict, field: str) -> str:
    current = data
    for part in field.split("."):
        current = current.get(part, "") if isinstance(current, dict) else ""
    if isinstance(current, dict):
        current = current.get("ru") or current.get("en") or ""
    if field == "not_before" and current:
        current = fmt_time(current)
    return str(current or "")


def author_prompt(field: str, lang: str, current: str, error: str = "") -> str:
    names = AUTHOR_FIELDS.get(field, (field, field))
    prompt = t("ask_notbefore", lang) if field == "not_before" else t(
        "ask_field", lang, f=names[0] if lang == "ru" else names[1])
    if current:
        prompt += f"\n\n<code>{esc(current[:1500])}</code>"
    return (f"❗️ {error}\n\n" if error else "") + prompt


@router.callback_query(F.data.startswith("e:"))
async def cb_edit(call: CallbackQuery, state: FSMContext) -> None:
    _, tgt, field = call.data.split(":", 2)
    loaded = load(tgt)
    if not loaded or not may_edit(call.from_user.id, tgt, loaded[1]):
        await call.answer("—", show_alert=True)
        return
    data, obj = loaded
    author = user_context(tgt, obj)
    lang = lang_of(call.from_user) if author else "ru"
    if field == "settings":
        data["settings"] = not data.get("settings")
        store(tgt, data)
        await call.answer("✔️" if data["settings"] else "✖️")
        if author:
            sub = db.get_submission(obj["id"])
            await show(state, call.message.chat.id, preview_text(sub, lang), author_kb(sub, lang), edit=call.message)
        else:
            await after_admin_edit(tgt, call.message, editor=True)
        return
    if field == "categories":
        await call.answer()
        await call.message.edit_reply_markup(reply_markup=cats_kb(tgt, data, lang))
        return
    await call.answer()
    current = field_value(data, field)
    if author:
        # the preview turns into the question; "back" brings the preview back
        await state.set_state(Flow.value)
        await state.update_data(tgt=tgt, field=field)
        await show(state, call.message.chat.id, author_prompt(field, lang, current),
                   kb([[(t("back", lang), f"pv:{obj['id']}")]]), edit=call.message)
        return
    # moderation: a reply prompt under the card, deleted with the answer
    st = await state.get_data()
    await delete_quietly(call.message.chat.id, st.get("prompt"))
    prompt = (f"✏️ <b>{FIELD_TITLES.get(field, field)}</b>\nСейчас: <code>{esc(current[:1500]) or '—'}</code>\n\n"
              + ("Формат <code>ДД.ММ ЧЧ:ММ</code> МСК или «-»." if field == "not_before" else "Новое значение:"))
    asked = await call.message.answer(prompt, reply_markup=ForceReply(selective=True))
    await state.set_state(Flow.value)
    await state.update_data(tgt=tgt, field=field, origin=[call.message.chat.id, call.message.message_id],
                            prompt=asked.message_id)


@router.callback_query(F.data.startswith("pv:"))
async def cb_back_to_preview(call: CallbackQuery, state: FSMContext) -> None:
    sub = db.get_submission(int(call.data[3:]))
    await call.answer()
    if not sub or sub["user_id"] != call.from_user.id or sub["status"] != "draft":
        return
    await state.set_state(None)
    lang = lang_of(call.from_user)
    await show(state, call.message.chat.id, preview_text(sub, lang), author_kb(sub, lang), edit=call.message)


@router.message(Flow.value, F.text)
async def on_value(message: Message, state: FSMContext) -> None:
    st = await state.get_data()
    tgt, field = st["tgt"], st["field"]
    loaded = load(tgt)
    chat = message.chat.id
    if not loaded or not may_edit(message.from_user.id, tgt, loaded[1]):
        await reset(state)
        await delete_quietly(chat, message.message_id)
        return
    data, obj = loaded
    author = user_context(tgt, obj)
    lang = lang_of(message.from_user) if author else "ru"
    value = message.text.strip()

    async def retry(error: str) -> None:
        if author:
            await show(state, chat, author_prompt(field, lang, field_value(data, field), error),
                       kb([[(t("back", lang), f"pv:{obj['id']}")]]), user_msg=message)
        else:
            await delete_quietly(chat, message.message_id)
            await delete_quietly(chat, st.get("prompt"))
            asked = await message.answer(f"❗️ {error}\n\n✏️ <b>{FIELD_TITLES.get(field, field)}</b>, новое значение:",
                                         reply_markup=ForceReply(selective=True))
            await state.update_data(prompt=asked.message_id)

    note = None
    if field == "not_before":
        if value in ("-", "—"):
            data.pop("not_before", None)
        else:
            when = parse_when(value)
            if when is None:
                await retry(t("bad_date", lang))
                return
            data["not_before"] = when
    elif field == "min_version":
        if not parse.version_ok(value, min_version()):
            await retry(f"Минимум — {min_version()}. / The minimum is {min_version()}.")
            return
        data["min_version"] = value
    elif field in ("description", "usage", "changelog"):
        if author:
            note = await show(state, chat, t("translating", lang), user_msg=message)
        await set_text_field(data, field, value)
    elif "." in field:
        group, lng = field.split(".")
        data.setdefault(group, {})[lng] = value
    else:
        data[field] = value
    store(tgt, data)
    await state.set_state(None)
    if author:
        sub = db.get_submission(obj["id"])
        await show(state, chat, preview_text(sub, lang), author_kb(sub, lang), edit=note,
                   user_msg=None if note else message)
        return
    # moderation: drop the question and the answer, refresh the card
    await delete_quietly(chat, st.get("prompt"))
    await delete_quietly(chat, message.message_id)
    await state.update_data(prompt=None)
    await after_admin_edit(tgt, None, origin=st.get("origin"), editor=True)


@router.callback_query(F.data.startswith("cx:"))
async def cb_cancel(call: CallbackQuery) -> None:
    lang = lang_of(call.from_user)
    sub_id = call.data[3:]
    await call.message.edit_reply_markup(reply_markup=kb([
        [(t("cancel_yes", lang), f"cxy:{sub_id}"), (t("cancel_no", lang), f"cxn:{sub_id}")]]))
    await call.answer(t("cancel_q", lang), show_alert=True)


@router.callback_query(F.data.startswith("cxy:") | F.data.startswith("cxn:"))
async def cb_cancel_answer(call: CallbackQuery, state: FSMContext) -> None:
    lang = lang_of(call.from_user)
    sub = db.get_submission(int(call.data[4:]))
    if not sub or sub["user_id"] != call.from_user.id or sub["status"] != "draft":
        await call.answer("—")
        return
    if call.data.startswith("cxy:"):
        db.update_submission(sub["id"], status="cancelled")
        await refresh_mod_cards(sub["id"])  # it may have been in review before its file was replaced
        await reset(state)
        await show(state, call.message.chat.id, f"{t('cancelled', lang)}\n\n{welcome(lang)}", main_menu(lang),
                   edit=call.message)
    else:
        await call.message.edit_reply_markup(reply_markup=author_kb(sub, lang))
    await call.answer()


@router.callback_query(F.data.startswith("send:"))
async def cb_send(call: CallbackQuery, state: FSMContext) -> None:
    lang = lang_of(call.from_user)
    sub = db.get_submission(int(call.data[5:]))
    if not sub or sub["user_id"] != call.from_user.id or sub["status"] != "draft":
        await call.answer("—")
        return
    d = sub["data"]
    missing = [t(k, lang).split(" ", 1)[-1] for k, ok in (
        ("f_desc", d.get("description", {}).get("ru") and d.get("description", {}).get("en")),
        ("f_usage", sub["kind"] == "update" or (d.get("usage", {}).get("ru") and d.get("usage", {}).get("en"))),
        ("f_cats", d.get("categories")),
    ) if not ok]
    if missing:
        await call.answer("✏️ " + ", ".join(missing), show_alert=True)
        return
    if denied := guard(call.from_user.id, lang, "send"):
        await call.answer(re.sub(r"<[^>]+>", "", denied), show_alert=True)
        return
    db.record_action(call.from_user.id, "send")
    db.update_submission(sub["id"], status="pending")
    await withdraw_mod_cards(sub["id"])  # sent again after a file change: fresh cards replace the old ones
    await reset(state)
    await show(state, call.message.chat.id, f"{t('sent', lang, id=sub['id'])}\n\n{welcome(lang)}", main_menu(lang),
               edit=call.message)
    await call.answer()
    await post_to_mods(db.get_submission(sub["id"]))


# ---- moderation ---------------------------------------------------------------

def mod_text(sub: dict) -> str:
    d = sub["data"]
    who = user_link(sub["user_id"], "@" + sub["username"] if sub["username"] else str(sub["user_id"]))
    if sub["kind"] == "update":
        kind = (f"🔄 обновление <code>{esc(sub['slug'])}</code> "
                f"{esc(d.get('_old_version', '?'))} → {esc(d.get('version') or '?')}")
    else:
        kind = "🆕 новый плагин"
    lines = [f"📥 <b>Заявка №{sub['id']}</b> · {kind}", f"От: {who} (<code>{sub['user_id']}</code>)",
             f"Файл: <code>{esc(sub['file_name'])}</code> · id <code>{esc(d.get('plugin_id'))}</code>"
             + (f" · v{esc(d['version'])}" if d.get("version") else "")]
    if d.get("_merge"):
        lines.append(f"🌿 Вливает ветку <b>{esc(d['_merge'].get('branch'))}</b> "
                     f"(<code>{esc((d['_merge'].get('sha') or '')[:10])}</code>)")
    if d.get("fork_of") and sub["kind"] == "new":
        lines.append(f"🍴 Форк <b>{esc(d.get('fork_name'))}</b> (<code>{esc(d['fork_of'])}</code>)")
    if d.get("_risks"):
        lines.append("⚠️ <b>Проверьте код:</b> " + esc("; ".join(d["_risks"])))
    if d.get("_translate_failed"):
        lines.append("⚠️ Автоперевод не удался — второй язык скопирован как есть")
    if d.get("not_before"):
        lines.append(f"🕓 Не раньше: {fmt_time(d['not_before'])}")
    if d.get("_file_history"):
        was = ", ".join("v" + esc(h.get("v") or "?") for h in d["_file_history"])
        lines.append(f"🔁 Файл заменён {len(d['_file_history'])} раз(а), было: {was}")
    votes = d.get("_votes", {})
    yes = [v for v in votes.values() if v["v"] == "y"]
    no = [v for v in votes.values() if v["v"] == "n"]
    lines.append(f"Голоса: 👍 {len(yes)} · 👎 {len(no)}")
    for v in yes:
        lines.append(f"  👍 {esc(v['name'])}")
    for v in no:
        lines.append(f"  👎 {esc(v['name'])}: {esc(v.get('reason') or '—')}")
    status = {"approved": "✅ Опубликовано", "rejected": "❌ Отклонено", "scheduled": "🕓 Одобрено, ждёт времени",
              "cancelled": "Отозвано автором",
              "draft": "✏️ Вернулась к автору: он меняет файл, после правки придёт новой карточкой"}.get(sub["status"])
    if status:
        lines.append(f"\n<b>{status}</b>" + (f": {esc(sub['reason'])}" if sub.get("reason") else ""))
    head = "\n".join(lines) + "\n\n"
    body = fit((post.post_html(d, BOT_USERNAME, None, lim, sub["kind"] == "update")
                for lim in (None, 700, 400, 250, 120)), TEXT_LIMIT - tg_len(head) - 10)
    return head + body


def mod_kb(sub: dict) -> InlineKeyboardMarkup | None:
    if sub["status"] != "pending":
        return None
    votes = sub["data"].get("_votes", {})
    yes = sum(1 for v in votes.values() if v["v"] == "y")
    no = sum(1 for v in votes.values() if v["v"] == "n")
    sid = sub["id"]
    return kb([
        [(f"👍 За ({yes})", f"v:{sid}:y"), (f"👎 Против ({no})", f"v:{sid}:n")],
        [("✏️ Править", f"ed:s{sid}"), ("🌐 RU→EN", f"tr:s{sid}:ru"), ("🌐 EN→RU", f"tr:s{sid}:en")],
        [("📎 Новый файл", f"up:s{sid}:m"), ("✅ Опубликовать", f"ok:{sid}"), ("❌ Отклонить", f"no:{sid}")],
    ])


def editor_kb(tgt: str, data: dict, back: str) -> InlineKeyboardMarkup:
    rows = [
        [("Название", f"e:{tgt}:name"), ("Автор", f"e:{tgt}:author")],
        [("Описание RU", f"e:{tgt}:description.ru"), ("Описание EN", f"e:{tgt}:description.en")],
        [("Использование RU", f"e:{tgt}:usage.ru"), ("Использование EN", f"e:{tgt}:usage.en")],
        [(f"Настройки {'✔️' if data.get('settings') else '✖️'}", f"e:{tgt}:settings"),
         ("Мин. версия", f"e:{tgt}:min_version")],
        [("Категории", f"e:{tgt}:categories"), ("Проверено на", f"e:{tgt}:checked_on")],
    ]
    if data.get("changelog") or tgt.startswith("s"):
        rows.append([("Что нового RU", f"e:{tgt}:changelog.ru"), ("Что нового EN", f"e:{tgt}:changelog.en")])
    if tgt.startswith("s"):
        rows.append([("🕓 Не раньше", f"e:{tgt}:not_before")])
    rows.append([("◀️ Готово", back)])
    return kb(rows)


async def post_to_mods(sub: dict, chat_id: int | None = None) -> None:
    for chat in ([chat_id] if chat_id else MOD_CHAT_IDS):
        try:
            file_msg = await bot.send_document(chat, sub["file_id"], caption=mod_file_caption(sub))
            msg = await bot.send_message(chat, mod_text(sub), reply_markup=mod_kb(sub),
                                         link_preview_options=NO_PREVIEW)
        except (TelegramBadRequest, TelegramForbiddenError):
            logging.warning("cannot post submission %s to %s (has that chat started the bot?)", sub["id"], chat)
            continue
        # [chat, card, file message]; cards posted before files were tracked are [chat, card]
        msgs = db.get_submission(sub["id"])["admin_msgs"] + [[chat, msg.message_id, file_msg.message_id]]
        db.update_submission(sub["id"], admin_msgs=msgs)


def mod_file_caption(sub: dict) -> str:
    v = sub["data"].get("version")
    replaced = " · 🔁 файл обновлён" if sub["data"].get("_file_history") else ""
    return f"📎 Заявка №{sub['id']}" + (f" · v{esc(v)}" if v else "") + replaced


async def resend_mod_files(sub_id: int) -> None:
    """Swaps the file above each moderation card for the submission's current one."""
    sub = db.get_submission(sub_id)
    msgs = []
    for entry in sub["admin_msgs"]:
        chat_id, card_id = entry[0], entry[1]
        file_msg = entry[2] if len(entry) > 2 else None
        if file_msg:
            try:
                await bot.edit_message_media(
                    InputMediaDocument(media=sub["file_id"], caption=mod_file_caption(sub), parse_mode=ParseMode.HTML),
                    chat_id=chat_id, message_id=file_msg)
            except TelegramBadRequest as e:
                if "not modified" not in str(e):
                    file_msg = None
        if not file_msg:
            try:
                file_msg = (await bot.send_document(chat_id, sub["file_id"], caption=mod_file_caption(sub),
                                                    reply_to_message_id=card_id)).message_id
            except (TelegramBadRequest, TelegramForbiddenError):
                file_msg = None
        msgs.append([chat_id, card_id] + ([file_msg] if file_msg else []))
    db.update_submission(sub_id, admin_msgs=msgs)


async def withdraw_mod_cards(sub_id: int) -> None:
    """Deletes a submission's old moderation cards and files before it is posted again."""
    sub = db.get_submission(sub_id)
    for entry in sub["admin_msgs"]:
        for msg_id in entry[1:]:
            await delete_quietly(entry[0], msg_id)
    db.update_submission(sub_id, admin_msgs=[])


async def refresh_mod_cards(sub_id: int, editor_for: tuple[int, int] | None = None) -> None:
    sub = db.get_submission(sub_id)
    for entry in sub["admin_msgs"]:
        chat_id, msg_id = entry[0], entry[1]
        markup = mod_kb(sub)
        if editor_for == (chat_id, msg_id) and sub["status"] == "pending":
            markup = editor_kb(f"s{sub_id}", sub["data"], f"eb:s{sub_id}")
        try:
            await bot.edit_message_text(mod_text(sub), chat_id=chat_id, message_id=msg_id, reply_markup=markup,
                                        link_preview_options=NO_PREVIEW)
        except TelegramBadRequest as e:
            if "not modified" not in str(e):
                logging.warning("card %s/%s: %s", chat_id, msg_id, e)


async def after_admin_edit(tgt: str, message: Message | None, origin: list | None = None,
                           editor: bool = False) -> None:
    """Re-render whatever an admin just edited: moderation cards, or the channel post + admin plugin card."""
    where = (message.chat.id, message.message_id) if message else (tuple(origin) if origin else None)
    if tgt.startswith("s"):
        await refresh_mod_cards(int(tgt[1:]), editor_for=where if editor else None)
        return
    plugin = db.get_plugin(tgt[1:])
    await sync_channel(plugin)
    if where:
        markup = editor_kb(tgt, plugin["data"], f"ap:{plugin['slug']}") if editor else admin_plugin_kb(plugin)
        try:
            await bot.edit_message_text(admin_plugin_text(plugin), chat_id=where[0], message_id=where[1],
                                        reply_markup=markup, link_preview_options=NO_PREVIEW)
        except TelegramBadRequest:
            pass


@router.callback_query(F.data.startswith("ed:"))
async def cb_open_editor(call: CallbackQuery) -> None:
    tgt = call.data[3:]
    loaded = load(tgt)
    if not is_admin(call.from_user.id) or not loaded:
        await call.answer("Только для админов", show_alert=True)
        return
    back = f"eb:{tgt}" if tgt.startswith("s") else f"ap:{tgt[1:]}"
    await call.message.edit_reply_markup(reply_markup=editor_kb(tgt, loaded[0], back))
    await call.answer()


@router.callback_query(F.data.startswith("eb:"))
async def cb_close_editor(call: CallbackQuery) -> None:
    sub = db.get_submission(int(call.data[4:]))
    if sub:
        await call.message.edit_reply_markup(reply_markup=mod_kb(sub))
    await call.answer()


@router.callback_query(F.data.startswith("tr:"))
async def cb_retranslate(call: CallbackQuery) -> None:
    _, tgt, src = call.data.split(":")
    loaded = load(tgt)
    if not is_admin(call.from_user.id) or not loaded:
        await call.answer("Только для админов", show_alert=True)
        return
    await call.answer("⏳ Перевожу…")
    data = loaded[0]
    if not await retranslate(data, src):
        await call.message.answer("⚠️ Переводчик не ответил, попробуйте позже.")
        return
    store(tgt, data)
    await after_admin_edit(tgt, call.message)


@router.callback_query(F.data.startswith("v:"))
async def cb_vote(call: CallbackQuery, state: FSMContext) -> None:
    _, sid, vote = call.data.split(":")
    sub = db.get_submission(int(sid))
    if not sub or sub["status"] != "pending":
        await call.answer("Заявка уже закрыта")
        return
    if call.message.chat.id not in MOD_CHAT_IDS and not is_admin(call.from_user.id):
        await call.answer("—")
        return
    if vote == "n":
        st = await state.get_data()
        await delete_quietly(call.message.chat.id, st.get("prompt"))
        asked = await call.message.answer(f"👎 {esc(call.from_user.full_name)}, причина отказа по заявке №{sid}:",
                                          reply_markup=ForceReply(selective=True))
        await state.set_state(Flow.vote_reason)
        await state.update_data(sub=sub["id"], prompt=asked.message_id)
        await call.answer()
        return
    record_vote(sub, call.from_user, "y", None)
    await refresh_mod_cards(sub["id"])
    await call.answer("👍")


def record_vote(sub: dict, user, vote: str, reason: str | None) -> None:
    data = sub["data"]
    data.setdefault("_votes", {})[str(user.id)] = {"v": vote, "name": user.full_name, "reason": reason}
    db.update_submission(sub["id"], data=data)


@router.message(Flow.vote_reason, F.text)
async def on_vote_reason(message: Message, state: FSMContext) -> None:
    st = await state.get_data()
    sub = db.get_submission(st["sub"])
    await state.set_state(None)
    await state.update_data(prompt=None)
    await delete_quietly(message.chat.id, st.get("prompt"))
    await delete_quietly(message.chat.id, message.message_id)
    if sub and sub["status"] == "pending":
        record_vote(sub, message.from_user, "n", message.text.strip())
        await refresh_mod_cards(sub["id"])


@router.callback_query(F.data.startswith("ok:"))
async def cb_approve(call: CallbackQuery) -> None:
    if not is_admin(call.from_user.id):
        await call.answer("Только для админов", show_alert=True)
        return
    sub = db.get_submission(int(call.data[3:]))
    if not sub or sub["status"] != "pending":
        await call.answer("Заявка уже закрыта")
        return
    data = sub["data"]
    data.setdefault("checked_on", f"{checked_version()} ({post.today()})")
    db.update_submission(sub["id"], data=data)
    await call.answer("⏳")
    if data.get("not_before") and data["not_before"] > time.time():
        db.update_submission(sub["id"], status="scheduled")
        await notify(sub["user_id"], "scheduled", name=esc(data["name"]), when=fmt_time(data["not_before"]))
        await refresh_mod_cards(sub["id"])
        return
    await publish(db.get_submission(sub["id"]))


@router.callback_query(F.data.startswith("no:"))
async def cb_reject(call: CallbackQuery, state: FSMContext) -> None:
    if not is_admin(call.from_user.id):
        await call.answer("Только для админов", show_alert=True)
        return
    sub = db.get_submission(int(call.data[3:]))
    if not sub or sub["status"] != "pending":
        await call.answer("Заявка уже закрыта")
        return
    reasons = [v["reason"] for v in sub["data"].get("_votes", {}).values() if v["v"] == "n" and v.get("reason")]
    hint = ("\n\nИли «+», чтобы отправить причины голосов против:\n• " + "\n• ".join(esc(r) for r in reasons)
            if reasons else "")
    st = await state.get_data()
    await delete_quietly(call.message.chat.id, st.get("prompt"))
    asked = await call.message.answer(f"❌ Причина отказа по заявке №{sub['id']} (её увидит автор):{hint}",
                                      reply_markup=ForceReply(selective=True))
    await state.set_state(Flow.reject_reason)
    await state.update_data(sub=sub["id"], prompt=asked.message_id)
    await call.answer()


@router.message(Flow.reject_reason, F.text)
async def on_reject_reason(message: Message, state: FSMContext) -> None:
    st = await state.get_data()
    await state.set_state(None)
    await state.update_data(prompt=None)
    await delete_quietly(message.chat.id, st.get("prompt"))
    await delete_quietly(message.chat.id, message.message_id)
    sub = db.get_submission(st["sub"])
    if not sub or sub["status"] != "pending":
        return
    reason = message.text.strip()
    if reason == "+":
        reason = "; ".join(v["reason"] for v in sub["data"].get("_votes", {}).values()
                           if v["v"] == "n" and v.get("reason")) or "—"
    db.update_submission(sub["id"], status="rejected", reason=reason)
    await notify(sub["user_id"], "rejected", name=esc(sub["data"]["name"]), reason=esc(reason))
    await refresh_mod_cards(sub["id"])


async def notify(user_id: int, key: str, **kw) -> None:
    lang = db.get_lang(user_id) or "ru"
    try:
        await bot.send_message(user_id, t(key, lang, **kw), link_preview_options=NO_PREVIEW)
    except TelegramForbiddenError:
        db.set_blocked(user_id)
    except TelegramBadRequest:
        pass


# ---- publishing -----------------------------------------------------------------

async def send_to_channel(file_id: str, data: dict, slug: str) -> Message:
    last_error = None
    for caption in post.post_variants(data, BOT_USERNAME, slug):
        if tg_len(caption) > CAPTION_LIMIT * 4:
            continue
        try:
            return await bot.send_document(CHANNEL_ID, file_id, caption=caption)
        except TelegramBadRequest as e:
            if "too long" not in str(e).lower():
                raise
            last_error = e
    raise last_error or RuntimeError("caption does not fit")


async def sync_channel(plugin: dict, new_file: bool = False) -> None:
    """Puts the plugin's current data (and file) into its channel post."""
    if not plugin or not plugin.get("channel_msg_id"):
        return
    for caption in post.post_variants(plugin["data"], BOT_USERNAME, plugin["slug"]):
        try:
            if new_file:
                await bot.edit_message_media(
                    InputMediaDocument(media=plugin["file_id"], caption=caption, parse_mode=ParseMode.HTML),
                    chat_id=CHANNEL_ID, message_id=plugin["channel_msg_id"])
            else:
                await bot.edit_message_caption(chat_id=CHANNEL_ID, message_id=plugin["channel_msg_id"],
                                               caption=caption)
            return
        except TelegramBadRequest as e:
            text = str(e).lower()
            if "not modified" in text:
                return
            if "too long" not in text:
                logging.warning("sync %s: %s", plugin["slug"], e)
                return


async def publish(sub: dict) -> None:
    data = {k: v for k, v in sub["data"].items() if not k.startswith("_") and k != "not_before"}
    if sub["kind"] == "update" and (plugin := db.get_plugin(sub["slug"])):
        data.pop("changelog", None)
        changelog = sub["data"].get("changelog", {})
        db.save_plugin(plugin["slug"], data.get("plugin_id", plugin["plugin_id"]), plugin["owner_id"], data,
                       sub["file_id"], sub["file_name"], None)
        db.update_plugin_data(plugin["slug"], data, touch=True)
        plugin = db.get_plugin(plugin["slug"])
        await sync_channel(plugin, new_file=True)
        db.update_submission(sub["id"], status="approved")
        link = f"\n{channel_link(plugin['channel_msg_id'])}" if plugin["channel_msg_id"] else ""
        await notify(sub["user_id"], "approved_update", name=esc(data["name"]), v=esc(data.get("version", "")),
                     link=link)
        if plugin["owner_id"] != sub["user_id"]:  # a moderator released it for the author
            await notify(plugin["owner_id"], "approved_update", name=esc(data["name"]),
                         v=esc(data.get("version", "")), link=link)
        await notify_subscribers(plugin, changelog, exclude=sub["user_id"])
        await git_release(plugin, sub)
    else:
        slug = db.unique_slug(parse.slugify(data.get("plugin_id") or data["name"]))
        msg = await send_to_channel(sub["file_id"], data, slug)
        db.save_plugin(slug, data.get("plugin_id", slug), sub["user_id"], data, sub["file_id"], sub["file_name"],
                       msg.message_id)
        db.set_subscribed(sub["user_id"], slug, True)
        db.update_submission(sub["id"], status="approved")
        await notify(sub["user_id"], "approved", name=esc(data["name"]), link=f"\n{channel_link(msg.message_id)}")
        await git_release(db.get_plugin(slug), sub, new=True)
    await refresh_mod_cards(sub["id"])


async def notify_subscribers(plugin: dict, changelog: dict, exclude: int) -> None:
    for user_id in db.subscribers(plugin["slug"]):
        if user_id == exclude:
            continue
        lang = db.get_lang(user_id) or "ru"
        new = changelog.get(lang, "")
        caption = t("update_note", lang, name=esc(plugin["data"]["name"]), v=esc(plugin["data"].get("version", "")),
                    new=f"\n\n{esc(new[:800])}" if new else "")
        sub_kb = kb([[(t("sub_off", lang), f"ps:{plugin['slug']}")]])
        try:
            await bot.send_document(user_id, plugin["file_id"], caption=caption, reply_markup=sub_kb)
        except TelegramRetryAfter as e:
            await asyncio.sleep(e.retry_after)
        except TelegramForbiddenError:
            db.set_blocked(user_id)
        except TelegramBadRequest:
            pass
        await asyncio.sleep(0.05)


async def scheduler() -> None:
    while True:
        try:
            for sub in db.submissions_with_status("scheduled"):
                if sub["data"].get("not_before", 0) <= time.time():
                    await publish(sub)
        except Exception:  # noqa: BLE001
            logging.exception("scheduler")
        await asyncio.sleep(60)


# ---- git: a repository per plugin, branches, forks (see gitstore.py) ---------------

def git_author(user) -> str:
    return f"@{user.username}" if user.username else (user.full_name or f"user {user.id}")


async def file_bytes(file_id: str) -> bytes:
    buf = io.BytesIO()
    await bot.download(file_id, destination=buf)
    return buf.getvalue()


async def ensure_repo(plugin: dict) -> None:
    """A plugin published before git existed gets a repository with its current file as the first commit."""
    slug = plugin["slug"]
    if not gitstore.exists(slug) or not gitstore.head_of(slug, gitstore.MAIN):
        d = plugin["data"]
        content = await file_bytes(plugin["file_id"])
        await asyncio.to_thread(gitstore.init, slug)
        await asyncio.to_thread(gitstore.commit, slug, gitstore.MAIN, content, plugin["file_name"],
                                f"v{d.get('version') or '?'}: импорт из каталога", d.get("author", ""),
                                d.get("version", ""), plugin["file_id"], tag=True)
    if not db.branch_by_name(slug, gitstore.MAIN):
        db.add_branch(slug, gitstore.MAIN, plugin["owner_id"])


async def backfill_repos() -> None:
    for plugin in db.list_plugins(include_hidden=True):
        try:
            await ensure_repo(plugin)
        except Exception:  # noqa: BLE001
            logging.exception("git backfill %s", plugin["slug"])


async def git_release(plugin: dict | None, sub: dict, new: bool = False) -> None:
    """Records a published version as a commit on `main` (a merge commit when it came from a branch)."""
    if not plugin:
        return
    slug = plugin["slug"]
    d = plugin["data"]
    try:
        if new:
            if d.get("fork_of") and gitstore.exists(d["fork_of"]):
                await asyncio.to_thread(gitstore.fork, d["fork_of"], slug)
            else:
                await asyncio.to_thread(gitstore.init, slug)
        elif not gitstore.exists(slug):
            # older history unknown: the repository starts at this version
            await asyncio.to_thread(gitstore.init, slug)
        merge = sub["data"].get("_merge") or {}
        changelog = sub["data"].get("changelog") or {}
        message = f"v{d.get('version') or '?'}"
        if new:
            message += ": первая публикация" + (f" (форк {d.get('fork_name')})" if d.get("fork_of") else "")
        elif merge:
            message += f": влита ветка {merge.get('branch')}"
        note = changelog.get("ru") or changelog.get("en") or ""
        if note:
            message += "\n\n" + note
        who = db.username_of(sub["user_id"]) or d.get("author", "")
        content = await file_bytes(sub["file_id"])
        await asyncio.to_thread(gitstore.commit, slug, gitstore.MAIN, content, sub["file_name"], message, who,
                                d.get("version", ""), sub["file_id"], gitstore.MAIN, merge.get("sha"), True)
        if not db.branch_by_name(slug, gitstore.MAIN):
            db.add_branch(slug, gitstore.MAIN, plugin["owner_id"])
        if merge.get("bid") and (branch := db.get_branch(merge["bid"])):
            db.set_branch_status(branch["id"], "merged")
            if branch["owner_id"] != plugin["owner_id"]:
                await notify(branch["owner_id"], "git_merged_note", b=esc(branch["name"]), name=esc(d["name"]),
                             v=esc(d.get("version", "")))
    except Exception:  # noqa: BLE001
        logging.exception("git release %s", slug)


def branch_state(branch: dict, plugin: dict) -> str:
    """'merging' only while its update submission is still undecided."""
    if branch["status"] == "merging":
        open_sub = db.open_submission(plugin["plugin_id"])
        if not open_sub or (open_sub["data"].get("_merge") or {}).get("bid") != branch["id"]:
            db.set_branch_status(branch["id"], "open")
            return "open"
    return branch["status"]


def may_see(plugin: dict | None, user_id: int) -> bool:
    return bool(plugin) and (not plugin["hidden"] or is_admin(user_id))


async def git_screen(plugin: dict, user_id: int, lang: str) -> tuple[str, InlineKeyboardMarkup]:
    await ensure_repo(plugin)
    slug, d = plugin["slug"], plugin["data"]
    lines = [t("git_head", lang, name=esc(d["name"]))]
    if d.get("fork_name"):
        lines.append(t("git_fork_of", lang, parent=esc(d["fork_name"])))
    lines += ["", t("git_branches", lang)]
    rows = []
    for branch in db.branches_of(slug):
        name = branch["name"]
        if name == gitstore.MAIN:
            lines.append(t("git_main_line", lang, n=gitstore.count(slug, name), v=esc(d.get("version") or "?")))
        else:
            if not gitstore.head_of(slug, name):
                continue
            status = branch_state(branch, plugin)
            mark = {"merged": t("git_merged", lang), "merging": t("git_merging", lang)}.get(status, "")
            lines.append(t("git_branch_line", lang, b=esc(name), who=esc(db.username_of(branch["owner_id"]) or "—"),
                           n=gitstore.count(slug, name, gitstore.MAIN), state=mark))
        rows.append([("🌿 " + name, f"gb:{branch['id']}")])
    forks = db.forks_of(slug)
    if forks:
        lines.append(t("git_forks", lang, n=len(forks)))
    lines += ["", t("git_hint", lang)]
    closed = d.get("proposals") == "closed"
    if closed:
        lines += ["", t("proposals_closed", lang)]
    if plugin["owner_id"] == user_id or is_admin(user_id):
        rows.append([(t("git_proposals_off" if closed else "git_proposals_on", lang), f"gp:{slug}")])
    rows += [[(t("git_new_branch", lang), f"gn:{slug}")], [(t("fork_btn", lang), f"fk:{slug}")]]
    if forks:
        rows.append([(t("git_forks_btn", lang, n=len(forks)), f"gk:{slug}")])
    rows.append([(t("git_bundle", lang), f"gz:{slug}")])
    rows.append([(t("back", lang), f"p:{slug}")])
    return "\n".join(lines), kb(rows)


@router.callback_query(F.data.startswith("g:"))
async def cb_git(call: CallbackQuery, state: FSMContext) -> None:
    plugin = db.get_plugin(call.data[2:])
    if not may_see(plugin, call.from_user.id):
        await call.answer("—", show_alert=True)
        return
    await reset(state)
    text, markup = await git_screen(plugin, call.from_user.id, lang_of(call.from_user))
    await show(state, call.message.chat.id, text, markup, edit=call.message)
    await call.answer()


def branch_kb(branch: dict, plugin: dict, user_id: int, lang: str) -> InlineKeyboardMarkup:
    slug, name = plugin["slug"], branch["name"]
    rows = []
    for c in gitstore.log(slug, name, 8):
        label = t("git_commit_btn", lang, v=("v" + c["version"]) if c["version"] else c["sha"][:7],
                  d=datetime.datetime.fromtimestamp(c["at"], MSK).strftime("%d.%m"),
                  msg=("🔀 " if c["merge"] else "") + c["subject"][:28])
        rows.append([(label, f"gf:{branch['id']}:{c['sha'][:10]}")])
    owner = plugin["owner_id"] == user_id or is_admin(user_id)
    author = branch["owner_id"] == user_id
    status = branch_state(branch, plugin)
    if name != gitstore.MAIN:
        if author and status in ("open", "merged"):
            rows.append([(t("git_push", lang), f"gu:{branch['id']}")])
        if owner and status == "open":
            rows.append([(t("git_merge", lang), f"gm:{branch['id']}")])
        if (author or owner) and status != "merging":
            rows.append([(t("git_delete", lang), f"gd:{branch['id']}")])
        if owner and branch["owner_id"] != plugin["owner_id"] and not is_admin(branch["owner_id"]):
            who = db.username_of(branch["owner_id"]) or str(branch["owner_id"])
            blocked = db.is_blocked(slug, branch["owner_id"])
            rows.append([(t("git_unblock" if blocked else "git_block", lang, who=who), f"gx:{branch['id']}")])
    rows.append([(t("back", lang), f"g:{slug}")])
    return kb(rows)


def branch_text(branch: dict, plugin: dict, lang: str) -> str:
    who = "" if branch["name"] == gitstore.MAIN else f" · {esc(db.username_of(branch['owner_id']) or '—')}"
    return t("git_branch_head", lang, name=esc(plugin["data"]["name"]), b=esc(branch["name"]), who=who)


def branch_of(call: CallbackQuery) -> tuple[dict, dict] | None:
    try:
        branch = db.get_branch(int(call.data.split(":")[1]))
    except ValueError:
        return None
    plugin = db.get_plugin(branch["slug"]) if branch else None
    if not branch or branch["status"] == "deleted" or not may_see(plugin, call.from_user.id):
        return None
    return branch, plugin


@router.callback_query(F.data.startswith("gb:"))
async def cb_branch(call: CallbackQuery, state: FSMContext) -> None:
    found = branch_of(call)
    if not found:
        await call.answer("—", show_alert=True)
        return
    branch, plugin = found
    lang = lang_of(call.from_user)
    await reset(state)
    await show(state, call.message.chat.id, branch_text(branch, plugin, lang),
               branch_kb(branch, plugin, call.from_user.id, lang), edit=call.message)
    await call.answer()


@router.callback_query(F.data.startswith("gf:"))
async def cb_branch_file(call: CallbackQuery) -> None:
    found = branch_of(call)
    sha = gitstore.resolve(found[1]["slug"], call.data.split(":")[2]) if found else None
    got = gitstore.file_at(found[1]["slug"], sha) if sha else None
    if not got:
        await call.answer("—", show_alert=True)
        return
    branch, plugin = found
    name, content = got
    commit = next((c for c in gitstore.log(plugin["slug"], branch["name"], 200) if c["sha"] == sha), None)
    caption = f"🧩 <b>{esc(plugin['data']['name'])}</b> · {esc(branch['name'])}"
    if commit:
        caption += (f" · v{esc(commit['version'])}" if commit["version"] else "") + f"\n{esc(commit['subject'])}"
    caption += f"\n<code>{sha[:10]}</code>"
    await bot.send_document(call.message.chat.id, BufferedInputFile(content, filename=name), caption=caption[:1000])
    await call.answer()


@router.callback_query(F.data.startswith("gz:"))
async def cb_bundle(call: CallbackQuery) -> None:
    plugin = db.get_plugin(call.data[3:])
    if not may_see(plugin, call.from_user.id):
        await call.answer("—", show_alert=True)
        return
    await call.answer("⏳")
    await ensure_repo(plugin)
    data = await asyncio.to_thread(gitstore.bundle, plugin["slug"])
    file = f"{plugin['slug']}.bundle"
    await bot.send_document(call.message.chat.id, BufferedInputFile(data, filename=file),
                            caption=t("git_bundle_caption", lang_of(call.from_user), name=esc(plugin["data"]["name"]),
                                      file=esc(file), slug=esc(plugin["slug"])))


@router.callback_query(F.data.startswith("gk:"))
async def cb_forks(call: CallbackQuery, state: FSMContext) -> None:
    plugin = db.get_plugin(call.data[3:])
    if not may_see(plugin, call.from_user.id):
        await call.answer("—", show_alert=True)
        return
    lang = lang_of(call.from_user)
    forks = db.forks_of(plugin["slug"])
    rows = [[(f"🍴 {p['data']['name']} · {p['data'].get('author', '')}"[:60], f"p:{p['slug']}")] for p in forks[:20]]
    rows.append([(t("back", lang), f"g:{plugin['slug']}")])
    await show(state, call.message.chat.id, t("git_forks", lang, n=len(forks)), kb(rows), edit=call.message)
    await call.answer()


@router.callback_query(F.data.startswith("gd:"))
async def cb_branch_delete(call: CallbackQuery, state: FSMContext) -> None:
    found = branch_of(call)
    if not found:
        await call.answer("—", show_alert=True)
        return
    branch, plugin = found
    uid = call.from_user.id
    if branch["name"] == gitstore.MAIN or not (branch["owner_id"] == uid or plugin["owner_id"] == uid or is_admin(uid)) \
            or branch_state(branch, plugin) == "merging":
        await call.answer("—", show_alert=True)
        return
    await asyncio.to_thread(gitstore.delete_branch, plugin["slug"], branch["name"])
    db.set_branch_status(branch["id"], "deleted")
    lang = lang_of(call.from_user)
    text, markup = await git_screen(plugin, uid, lang)
    await show(state, call.message.chat.id, text, markup, edit=call.message)
    await call.answer(t("git_deleted", lang))


@router.callback_query(F.data.startswith("gp:"))
async def cb_proposals_toggle(call: CallbackQuery, state: FSMContext) -> None:
    plugin = db.get_plugin(call.data[3:])
    uid = call.from_user.id
    if not plugin or not (plugin["owner_id"] == uid or is_admin(uid)):
        await call.answer("—", show_alert=True)
        return
    d = plugin["data"]
    if d.get("proposals") == "closed":
        d.pop("proposals", None)
    else:
        d["proposals"] = "closed"
    db.update_plugin_data(plugin["slug"], d)
    text, markup = await git_screen(db.get_plugin(plugin["slug"]), uid, lang_of(call.from_user))
    await show(state, call.message.chat.id, text, markup, edit=call.message)
    await call.answer()


@router.callback_query(F.data.startswith("gx:"))
async def cb_block_author(call: CallbackQuery, state: FSMContext) -> None:
    found = branch_of(call)
    uid = call.from_user.id
    if not found or not (found[1]["owner_id"] == uid or is_admin(uid)) or found[0]["owner_id"] == found[1]["owner_id"]:
        await call.answer("—", show_alert=True)
        return
    branch, plugin = found
    on = not db.is_blocked(plugin["slug"], branch["owner_id"])
    db.block(plugin["slug"], branch["owner_id"], on)
    lang = lang_of(call.from_user)
    await show(state, call.message.chat.id, branch_text(branch, plugin, lang), branch_kb(branch, plugin, uid, lang),
               edit=call.message)
    await call.answer(t("git_blocked_done", lang) if on else "✅")


def ban_target(arg: str) -> int | None:
    arg = arg.strip()
    if arg.lstrip("-").isdigit():
        return int(arg)
    return db.user_id_by_username(arg) if arg else None


@router.message(Command("ban"), F.chat.type == ChatType.PRIVATE)
async def cmd_ban(message: Message, command: CommandObject) -> None:
    """/ban <id|@username> [reason]: no submissions, branches or forks; their open branches are deleted."""
    if not is_admin(message.from_user.id):
        return
    who, _, reason = (command.args or "").partition(" ")
    uid = ban_target(who)
    if not uid or is_admin(uid):
        await message.answer("Формат: /ban &lt;id или @username&gt; [причина]. Пользователь должен был писать боту.")
        return
    db.ban(uid, reason.strip())
    removed = 0
    for plugin in db.list_plugins(include_hidden=True):
        for b in db.branches_of(plugin["slug"]):
            if b["owner_id"] == uid and b["name"] != gitstore.MAIN and b["status"] == "open":
                await asyncio.to_thread(gitstore.delete_branch, plugin["slug"], b["name"])
                db.set_branch_status(b["id"], "deleted")
                removed += 1
    for sub in db.open_submissions_of(uid):
        db.update_submission(sub["id"], status="rejected", reason="ban")
        await refresh_mod_cards(sub["id"])
    await message.answer(f"⛔ <code>{uid}</code> ({esc(db.username_of(uid) or '—')}) заблокирован. "
                         f"Удалено веток: {removed}. Снять: /unban {uid}")


@router.message(Command("unban"), F.chat.type == ChatType.PRIVATE)
async def cmd_unban(message: Message, command: CommandObject) -> None:
    if not is_admin(message.from_user.id):
        return
    uid = ban_target(command.args or "")
    await message.answer("✅ Разблокирован." if uid and db.unban(uid) else "Такого бана нет.")


@router.message(Command("bans"), F.chat.type == ChatType.PRIVATE)
async def cmd_bans(message: Message) -> None:
    if not is_admin(message.from_user.id):
        return
    rows = db.bans()
    await message.answer("⛔ <b>Баны</b>\n" + ("\n".join(
        f"• <code>{b['user_id']}</code> {esc(db.username_of(b['user_id']) or '')} — {esc(b.get('reason') or '—')} "
        f"({fmt_time(b['at'])})" for b in rows) or "пусто"))


# new branch: name → file (or the file the user already sent) → commit message

def default_branch_name(user, slug: str) -> str:
    base = gitstore.branch_name(user.username or "") or f"u{user.id}"
    name, n = base, 2
    while (b := db.branch_by_name(slug, name)) and b["status"] in ("open", "merging") and b["owner_id"] != user.id:
        name = f"{base[:20]}-{n}"
        n += 1
    return name


async def ask_branch_name(state: FSMContext, call: CallbackQuery, slug: str, keep_pending: bool) -> None:
    plugin = db.get_plugin(slug)
    user = call.from_user
    lang = lang_of(user)
    if not may_see(plugin, user.id):
        await call.answer("—", show_alert=True)
        return
    if not (db.quiz_passed(user.id) or is_admin(user.id)):
        await reset(state)
        await show(state, call.message.chat.id, submit_text(lang), submit_kb(lang), edit=call.message)
        await call.answer()
        return
    denied = (guard(user.id, lang, "branch") or proposal_block(plugin, user.id, lang))
    mine = [b for b in db.branches_of(slug) if b["owner_id"] == user.id and b["status"] in ("open", "merging")
            and b["name"] != gitstore.MAIN]
    if not denied and len(mine) >= MAX_OPEN_BRANCHES and not is_admin(user.id) and plugin["owner_id"] != user.id:
        denied = t("open_branches", lang, n=len(mine))
    if denied:
        await call.answer(re.sub(r"<[^>]+>", "", denied), show_alert=True)
        return
    pending = (await state.get_data()).get("pending") if keep_pending else None
    await reset(state)
    await state.set_state(Flow.branch_name)
    await state.update_data(gslug=slug, pending=pending)
    default = default_branch_name(user, slug)
    await show(state, call.message.chat.id, t("git_ask_name", lang, name=esc(plugin["data"]["name"])),
               kb([[(t("git_use_name", lang, b=default), f"gnu:{default}")], [(t("cancel", lang), f"g:{slug}")]]),
               edit=call.message)
    await call.answer()


@router.callback_query(F.data.startswith("gn:"))
async def cb_new_branch(call: CallbackQuery, state: FSMContext) -> None:
    await ask_branch_name(state, call, call.data[3:], keep_pending=False)


@router.callback_query(F.data.startswith("gnp:"))
async def cb_new_branch_with_file(call: CallbackQuery, state: FSMContext) -> None:
    await ask_branch_name(state, call, call.data[4:], keep_pending=True)


@router.callback_query(Flow.branch_name, F.data.startswith("gnu:"))
async def cb_branch_default(call: CallbackQuery, state: FSMContext) -> None:
    await choose_branch(state, call.message.chat.id, call.from_user, call.data[4:], edit=call.message)
    await call.answer()


@router.message(Flow.branch_name, F.text)
async def on_branch_name(message: Message, state: FSMContext) -> None:
    await choose_branch(state, message.chat.id, message.from_user, gitstore.branch_name(message.text or ""),
                        user_msg=message)


async def choose_branch(state: FSMContext, chat: int, user, name: str, edit: Message | None = None,
                        user_msg: Message | None = None) -> None:
    st = await state.get_data()
    slug = st.get("gslug")
    plugin = db.get_plugin(slug or "")
    lang = lang_of(user)
    if not plugin:
        await reset(state)
        return
    error = ""
    existing = db.branch_by_name(slug, name) if name else None
    if not name or not gitstore.valid_branch(name):
        error = t("git_bad_name", lang)
    elif existing and existing["status"] in ("open", "merging") and existing["owner_id"] != user.id:
        error = t("git_taken", lang, b=esc(name))
    if error:
        default = default_branch_name(user, slug)
        await show(state, chat, f"❗️ {error}\n\n" + t("git_ask_name", lang, name=esc(plugin["data"]["name"])),
                   kb([[(t("git_use_name", lang, b=default), f"gnu:{default}")],
                       [(t("cancel", lang), f"g:{slug}")]]), edit=edit, user_msg=user_msg)
        return
    branch = {"slug": slug, "name": name}
    pending = st.get("pending")
    if pending and pending.get("slug") == slug:
        await state.update_data(branch=branch, pending=None,
                                bfile={k: pending[k] for k in ("file_id", "name", "version")})
        await ask_commit_message(state, chat, lang, slug, edit=edit, user_msg=user_msg)
        return
    await state.set_state(Flow.file)
    await state.update_data(branch=branch, replace=None, in_mod=None, fork_of=None)
    await show(state, chat, t("git_ask_file", lang, b=esc(name), mb=MAX_FILE_MB, id=esc(plugin["plugin_id"])),
               kb([[(t("cancel", lang), f"g:{slug}")]]), edit=edit, user_msg=user_msg)


@router.callback_query(F.data.startswith("gu:"))
async def cb_branch_push(call: CallbackQuery, state: FSMContext) -> None:
    found = branch_of(call)
    if not found or found[0]["owner_id"] != call.from_user.id or found[0]["name"] == gitstore.MAIN:
        await call.answer("—", show_alert=True)
        return
    branch, plugin = found
    lang = lang_of(call.from_user)
    await reset(state)
    await state.set_state(Flow.file)
    await state.update_data(branch={"slug": plugin["slug"], "name": branch["name"]}, replace=None, fork_of=None)
    await show(state, call.message.chat.id,
               t("git_ask_file", lang, b=esc(branch["name"]), mb=MAX_FILE_MB, id=esc(plugin["plugin_id"])),
               kb([[(t("cancel", lang), f"gb:{branch['id']}")]]), edit=call.message)
    await call.answer()


async def ask_commit_message(state: FSMContext, chat: int, lang: str, slug: str, edit: Message | None = None,
                             user_msg: Message | None = None) -> None:
    await state.set_state(Flow.branch_msg)
    await show(state, chat, t("git_ask_msg", lang),
               kb([[(t("git_skip", lang), "gms")], [(t("cancel", lang), f"g:{slug}")]]), edit=edit, user_msg=user_msg)


@router.callback_query(Flow.branch_msg, F.data == "gms")
async def cb_commit_skip(call: CallbackQuery, state: FSMContext) -> None:
    await call.answer("⏳")
    await commit_branch(state, call.message.chat.id, call.from_user, "", edit=call.message)


@router.message(Flow.branch_msg, F.text)
async def on_commit_message(message: Message, state: FSMContext) -> None:
    await commit_branch(state, message.chat.id, message.from_user, (message.text or "").strip()[:200],
                        user_msg=message)


async def commit_branch(state: FSMContext, chat: int, user, text: str, edit: Message | None = None,
                        user_msg: Message | None = None) -> None:
    st = await state.get_data()
    br, bfile = st.get("branch") or {}, st.get("bfile") or {}
    plugin = db.get_plugin(br.get("slug", ""))
    lang = lang_of(user)
    if not plugin or not bfile:
        await reset(state)
        return
    existing = db.branch_by_name(plugin["slug"], br["name"])
    if existing and existing["status"] in ("open", "merging") and existing["owner_id"] != user.id:
        await reset(state)
        await show(state, chat, t("git_taken", lang, b=esc(br["name"])), kb([[(t("back", lang), f"g:{plugin['slug']}")]]),
                   edit=edit, user_msg=user_msg)
        return
    is_new = not (existing and existing["status"] in ("open", "merging"))
    denied = guard(user.id, lang, "commit") or (guard(user.id, lang, "branch") if is_new else None) \
        or proposal_block(plugin, user.id, lang)
    if denied:
        await reset(state)
        await show(state, chat, denied, kb([[(t("back", lang), f"g:{plugin['slug']}")]]), edit=edit, user_msg=user_msg)
        return
    await ensure_repo(plugin)
    content = await file_bytes(bfile["file_id"])
    head = gitstore.head_of(plugin["slug"], br["name"]) or gitstore.head_of(plugin["slug"], gitstore.MAIN)
    last = gitstore.file_at(plugin["slug"], head) if head else None
    if last and last[1] == content:
        await state.set_state(Flow.file)
        await state.update_data(bfile=None)
        await show(state, chat, f"❗️ {t('no_changes', lang)}\n\n" + t("git_ask_file", lang, b=esc(br["name"]),
                   mb=MAX_FILE_MB, id=esc(plugin["plugin_id"])), kb([[(t("cancel", lang), f"g:{plugin['slug']}")]]),
                   edit=edit, user_msg=user_msg)
        return
    version = bfile.get("version", "")
    await asyncio.to_thread(gitstore.commit, plugin["slug"], br["name"], content, bfile["name"],
                            text or f"v{version or '?'}", git_author(user), version, bfile["file_id"])
    db.record_action(user.id, "commit")
    if is_new:
        db.record_action(user.id, "branch")
    branch = db.add_branch(plugin["slug"], br["name"], user.id)
    await reset(state)
    owner = plugin["owner_id"]
    note = ""
    # the author hears about a branch once an hour at most, however often it is pushed to
    if owner != user.id and db.actions_since(owner, f"nb{branch['id']}", 3600) == 0:
        db.record_action(owner, f"nb{branch['id']}")
        note = t("git_owner_told", lang)
        olang = db.get_lang(owner) or "ru"
        try:
            await bot.send_message(owner, t("git_new_proposal", olang, who=esc(git_author(user)),
                                            name=esc(plugin["data"]["name"]), b=esc(br["name"]),
                                            v=esc(version or "?"), msg=f"\n{esc(text)}" if text else ""),
                                   reply_markup=kb([[(t("git_open_branch", olang), f"gb:{branch['id']}")]]),
                                   link_preview_options=NO_PREVIEW)
        except TelegramForbiddenError:
            db.set_blocked(owner)
        except TelegramBadRequest:
            pass
    await show(state, chat, t("git_pushed", lang, b=esc(br["name"]), name=esc(plugin["data"]["name"]),
                              v=esc(version or "?"), note=note),
               kb([[(t("git_open_branch", lang), f"gb:{branch['id']}")],
                   [(t("back", lang), f"p:{plugin['slug']}")]]), edit=edit, user_msg=user_msg)


@router.callback_query(F.data.startswith("gm:"))
async def cb_branch_merge(call: CallbackQuery, state: FSMContext) -> None:
    found = branch_of(call)
    uid = call.from_user.id
    if not found or found[0]["name"] == gitstore.MAIN or not (found[1]["owner_id"] == uid or is_admin(uid)):
        await call.answer("—", show_alert=True)
        return
    branch, plugin = found
    lang = lang_of(call.from_user)
    if db.open_submission(plugin["plugin_id"]):
        await call.answer(t("git_merge_busy", lang), show_alert=True)
        return
    head = gitstore.log(plugin["slug"], branch["name"], 1)
    got = gitstore.file_at(plugin["slug"], head[0]["sha"]) if head else None
    if not got:
        await call.answer("—", show_alert=True)
        return
    name, content = got
    text = content.decode("utf-8", errors="replace")
    meta = parse.parse_meta(text, name)
    if meta.get("id") != plugin["plugin_id"]:
        await call.answer(t("id_mismatch", lang, got=meta.get("id", "?"), want=plugin["plugin_id"]), show_alert=True)
        return
    file_id = head[0]["file_id"]
    if not file_id:  # no Telegram copy recorded: upload it once
        sent = await bot.send_document(call.message.chat.id, BufferedInputFile(content, filename=name))
        file_id = sent.document.file_id
    await call.answer()
    await reset(state)
    db.set_branch_status(branch["id"], "merging")
    await start_update(state, call.message.chat.id, call.from_user, lang, plugin, meta,
                       parse.risk_flags(text, name), file_id, name,
                       merge={"branch": branch["name"], "bid": branch["id"], "sha": head[0]["sha"]},
                       edit=call.message)


# fork: a copy of the file with a new id; the author changes it and sends it as a new plugin

def fork_id_for(plugin_id: str, user) -> str:
    suffix = gitstore.branch_name(user.username or "").replace(".", "_") or f"u{user.id}"
    base = f"{plugin_id}_{suffix}"[:60]
    new_id, n = base, 2
    while db.plugin_by_plugin_id(new_id) or db.open_submission(new_id):
        new_id = f"{base}_{n}"
        n += 1
    return new_id


def rewrite_id(text: str, file_name: str, new_id: str) -> str:
    if parse.ext_of(file_name) == "js":
        pattern = re.compile(r"^(\s*//\s*@id\s+).+?$", re.M)
        if pattern.search(text):
            return pattern.sub(lambda m: m.group(1) + new_id, text, count=1)
        return f"// @id {new_id}\n" + text
    pattern = re.compile(r"""^(__id__\s*=\s*)(?:"[^"\n]*"|'[^'\n]*')""", re.M)
    if pattern.search(text):
        return pattern.sub(lambda m: f'{m.group(1)}"{new_id}"', text, count=1)
    return f'__id__ = "{new_id}"\n' + text


async def make_fork_file(call: CallbackQuery, plugin: dict, file_id: str, file_name: str) -> tuple[Message, str, str]:
    """Sends the user their fork's file (new id); returns the message, the new id and the new text."""
    content = (await file_bytes(file_id)).decode("utf-8", errors="replace")
    new_id = fork_id_for(plugin["plugin_id"], call.from_user)
    text = rewrite_id(content, file_name, new_id)
    db.record_action(call.from_user.id, "fork")
    lang = lang_of(call.from_user)
    sent = await bot.send_document(call.message.chat.id, BufferedInputFile(text.encode(), filename=file_name),
                                   caption=t("fork_made", lang, name=esc(plugin["data"]["name"]), id=esc(new_id)))
    return sent, new_id, text


async def fork_allowed(call: CallbackQuery, state: FSMContext, plugin: dict | None) -> bool:
    lang = lang_of(call.from_user)
    if not may_see(plugin, call.from_user.id):
        await call.answer("—", show_alert=True)
        return False
    if not (db.quiz_passed(call.from_user.id) or is_admin(call.from_user.id)):
        await reset(state)
        await show(state, call.message.chat.id, submit_text(lang), submit_kb(lang), edit=call.message)
        await call.answer()
        return False
    if db.draft_of(call.from_user.id):
        await call.answer(t("has_draft", lang), show_alert=True)
        return False
    if denied := guard(call.from_user.id, lang, "fork"):
        await call.answer(re.sub(r"<[^>]+>", "", denied), show_alert=True)
        return False
    return True


@router.callback_query(F.data.startswith("fk:"))
async def cb_fork(call: CallbackQuery, state: FSMContext) -> None:
    plugin = db.get_plugin(call.data[3:])
    if not await fork_allowed(call, state, plugin):
        return
    await call.answer("⏳")
    lang = lang_of(call.from_user)
    await ensure_repo(plugin)
    await reset(state)
    await make_fork_file(call, plugin, plugin["file_id"], plugin["file_name"])
    await state.set_state(Flow.file)
    await state.update_data(fork_of=plugin["slug"], branch=None, replace=None, in_mod=None, pending=None)
    await show(state, call.message.chat.id, file_prompt(lang), kb([[(t("cancel", lang), f"p:{plugin['slug']}")]]),
               edit=call.message)


@router.callback_query(F.data.startswith("fkp:"))
async def cb_fork_sent_file(call: CallbackQuery, state: FSMContext) -> None:
    """The user's own file of someone else's plugin becomes a fork right away."""
    plugin = db.get_plugin(call.data[4:])
    pending = (await state.get_data()).get("pending") or {}
    if pending.get("slug") != (plugin or {}).get("slug"):
        await call.answer("—", show_alert=True)
        return
    if not await fork_allowed(call, state, plugin):
        return
    await call.answer("⏳")
    lang = lang_of(call.from_user)
    await ensure_repo(plugin)
    sent, new_id, text = await make_fork_file(call, plugin, pending["file_id"], pending["name"])
    await reset(state)
    meta = parse.parse_meta(text, pending["name"])
    await start_new(state, call.message.chat.id, call.from_user, lang, meta, parse.risk_flags(text, pending["name"]),
                    sent.document.file_id, pending["name"],
                    fork={"slug": plugin["slug"], "name": plugin["data"]["name"]}, edit=call.message)


# ---- admin ------------------------------------------------------------------------

def admin_text() -> str:
    plugins = db.list_plugins(include_hidden=True)
    hidden = sum(1 for p in plugins if p["hidden"])
    return (
        "🛠 <b>Админка плагинов</b>\n\n"
        f"Плагинов: {len(plugins)}" + (f" (скрыто {hidden})" if hidden else "") + "\n"
        f"Заявок на проверке: {len(db.pending_submissions())}\n"
        f"Запланировано: {len(db.submissions_with_status('scheduled'))}\n"
        f"Пользователей бота: {db.user_count()} (за неделю {db.active_users(7)})\n"
        f"Присылали заявки: {db.submitter_count()}\n\n"
        f"«Проверено на»: <b>{esc(checked_version())}</b>\n"
        f"Минимальная версия: <b>{esc(min_version())}</b>\n"
        f"Модерация: <code>{', '.join(map(str, MOD_CHAT_IDS))}</code> · канал: @{CHANNEL}"
    )


def admin_kb() -> InlineKeyboardMarkup:
    return kb([
        [(f"📥 Очередь ({len(db.pending_submissions())})", "aq"), ("📚 Плагины", "al:0")],
        [("👥 Пользователи", "au"), ("📰 Дайджест в канал", "adg")],
        [("✅ Проверено на", "as:checked"), ("🔢 Мин. версия", "as:min")],
    ])


@router.message(Command("admin"), F.chat.type == ChatType.PRIVATE)
async def cmd_admin(message: Message, state: FSMContext) -> None:
    if not is_admin(message.from_user.id):
        return
    await state.clear()
    await show(state, message.chat.id, admin_text(), admin_kb(), fresh=True)


@router.message(Command("chatid"))
async def cmd_chatid(message: Message) -> None:
    if is_admin(message.from_user.id):
        await message.answer(f"<code>{message.chat.id}</code>")


@router.callback_query(F.data == "adm")
async def cb_admin(call: CallbackQuery, state: FSMContext) -> None:
    if is_admin(call.from_user.id):
        await reset(state)
        await show(state, call.message.chat.id, admin_text(), admin_kb(), edit=call.message)
    await call.answer()


@router.callback_query(F.data == "aq")
async def cb_queue(call: CallbackQuery, state: FSMContext) -> None:
    if not is_admin(call.from_user.id):
        await call.answer()
        return
    pending = db.pending_submissions()
    rows = [[(f"№{s['id']} · {s['data']['name']}" + (" 🔄" if s["kind"] == "update" else ""), f"aqs:{s['id']}")]
            for s in pending[:40]]
    rows.append([("◀️ Назад", "adm")])
    await show(state, call.message.chat.id, "📥 <b>Заявки на проверке</b>" + ("" if pending else "\n\nПусто."),
               kb(rows), edit=call.message)
    await call.answer()


@router.callback_query(F.data.startswith("aqs:"))
async def cb_queue_item(call: CallbackQuery) -> None:
    sub = db.get_submission(int(call.data[4:]))
    if is_admin(call.from_user.id) and sub:
        await post_to_mods(sub, call.message.chat.id)
    await call.answer()


def users_csv() -> bytes:
    def ts(v):
        return datetime.datetime.fromtimestamp(v, MSK).strftime("%Y-%m-%d %H:%M") if v else ""

    out = io.StringIO()
    w = csv.writer(out)
    w.writerow(["user_id", "username", "first_name", "last_name", "language_code", "bot_lang", "premium",
                "first_seen", "last_seen", "blocked", "quiz_passed", "submissions", "pending", "approved",
                "rejected", "last_submission", "plugins"])
    for r in db.users_report():
        w.writerow([r["user_id"], r["username"] or "", r["first_name"] or "", r["last_name"] or "",
                    r["language_code"] or "", r["lang"] or "", r["is_premium"] or 0, ts(r["first_seen"]),
                    ts(r["last_seen"]), r["blocked"] or 0, r["quiz_passed"] or 0, r["submissions"] or 0,
                    r["pending"] or 0, r["approved"] or 0, r["rejected"] or 0, ts(r["last_submission"]),
                    r["plugins"] or 0])
    return ("﻿" + out.getvalue()).encode("utf-8")  # BOM: Excel opens Cyrillic correctly


@router.callback_query(F.data == "au")
async def cb_users(call: CallbackQuery, state: FSMContext) -> None:
    if not is_admin(call.from_user.id):
        await call.answer()
        return
    rows = db.users_report()
    submitters = [r for r in rows if r["submissions"]]
    lines = [f"👥 <b>Пользователи</b>: {len(rows)} · за неделю {db.active_users(7)} · за день {db.active_users(1)}",
             f"Присылали заявки: {len(submitters)}", ""]
    for r in submitters[:25]:
        name = "@" + r["username"] if r["username"] else (r["first_name"] or str(r["user_id"]))
        lines.append(f"• {user_link(r['user_id'], name)} — заявок {r['submissions']}, опубликовано "
                     f"{r['approved'] or 0}, отклонено {r['rejected'] or 0}, плагинов {r['plugins'] or 0}")
    await show(state, call.message.chat.id, "\n".join(lines),
               kb([[("📤 Выгрузить CSV", "auc")], [("◀️ Назад", "adm")]]), edit=call.message)
    await call.answer()


@router.callback_query(F.data == "auc")
async def cb_users_csv(call: CallbackQuery) -> None:
    if not is_admin(call.from_user.id):
        await call.answer()
        return
    name = f"alkugram-plugins-users-{datetime.date.today():%Y%m%d}.csv"
    await call.message.answer_document(BufferedInputFile(users_csv(), filename=name))
    await call.answer()


@router.callback_query(F.data.startswith("al:"))
async def cb_admin_list(call: CallbackQuery, state: FSMContext) -> None:
    if not is_admin(call.from_user.id):
        await call.answer()
        return
    page = int(call.data[3:])
    plugins = db.list_plugins(include_hidden=True)
    chunk = plugins[page * PAGE:(page + 1) * PAGE]
    rows = [[(("🙈 " if p["hidden"] else "") + p["data"]["name"], f"ap:{p['slug']}")] for p in chunk]
    nav = (([("◀️", f"al:{page - 1}")] if page else [])
           + ([("▶️", f"al:{page + 1}")] if (page + 1) * PAGE < len(plugins) else []))
    rows += [nav, [("◀️ Назад", "adm")]]
    await show(state, call.message.chat.id, "📚 <b>Плагины</b>" + ("" if plugins else "\n\nПусто."), kb(rows),
               edit=call.message)
    await call.answer()


def admin_plugin_text(plugin: dict) -> str:
    d = plugin["data"]
    head = (f"🧩 <b>{esc(d['name'])}</b> · <code>{esc(plugin['slug'])}</code>\n"
            f"Владелец: {user_link(plugin['owner_id'], str(plugin['owner_id']))} · v{esc(d.get('version', ''))}\n"
            f"Подписчиков: {len(db.subscribers(plugin['slug']))}"
            + (" · 🙈 скрыт" if plugin["hidden"] else "")
            + (f"\n{channel_link(plugin['channel_msg_id'])}" if plugin["channel_msg_id"] else "") + "\n\n")
    return head + fit((post.post_html(d, BOT_USERNAME, plugin["slug"], lim) for lim in (None, 600, 300)),
                      TEXT_LIMIT - tg_len(head) - 10)


def admin_plugin_kb(plugin: dict) -> InlineKeyboardMarkup:
    slug = plugin["slug"]
    return kb([
        [("✏️ Править", f"ed:p{slug}"), ("🌐 RU→EN", f"tr:p{slug}:ru"), ("🌐 EN→RU", f"tr:p{slug}:en")],
        [("📎 Новый файл (опубликовать сразу)", f"up:p{slug}:d")],
        [("🙈 Скрыть" if not plugin["hidden"] else "👁 Показать", f"ah:{slug}"), ("🔁 Новый пост", f"ar:{slug}")],
        [("🗑 Удалить", f"ad:{slug}")],
        [("◀️ К списку", "al:0")],
    ])


@router.callback_query(F.data.startswith("ap:"))
async def cb_admin_plugin(call: CallbackQuery, state: FSMContext) -> None:
    plugin = db.get_plugin(call.data[3:])
    if not is_admin(call.from_user.id) or not plugin:
        await call.answer()
        return
    await reset(state)
    await show(state, call.message.chat.id, admin_plugin_text(plugin), admin_plugin_kb(plugin), edit=call.message)
    await call.answer()


@router.callback_query(F.data.startswith("ah:"))
async def cb_admin_hide(call: CallbackQuery, state: FSMContext) -> None:
    plugin = db.get_plugin(call.data[3:])
    if not is_admin(call.from_user.id) or not plugin:
        await call.answer()
        return
    db.set_plugin_hidden(plugin["slug"], not plugin["hidden"])
    plugin = db.get_plugin(plugin["slug"])
    await show(state, call.message.chat.id, admin_plugin_text(plugin), admin_plugin_kb(plugin), edit=call.message)
    await call.answer("Скрыт из каталога" if plugin["hidden"] else "Снова в каталоге")


@router.callback_query(F.data.startswith("ar:"))
async def cb_admin_repost(call: CallbackQuery, state: FSMContext) -> None:
    plugin = db.get_plugin(call.data[3:])
    if not is_admin(call.from_user.id) or not plugin:
        await call.answer()
        return
    msg = await send_to_channel(plugin["file_id"], plugin["data"], plugin["slug"])
    db.save_plugin(plugin["slug"], plugin["plugin_id"], plugin["owner_id"], plugin["data"], plugin["file_id"],
                   plugin["file_name"], msg.message_id)
    plugin = db.get_plugin(plugin["slug"])
    await show(state, call.message.chat.id, admin_plugin_text(plugin), admin_plugin_kb(plugin), edit=call.message)
    await call.answer("Опубликовано заново")


@router.callback_query(F.data.startswith("ad:"))
async def cb_admin_delete(call: CallbackQuery) -> None:
    slug = call.data[3:]
    if not is_admin(call.from_user.id):
        await call.answer()
        return
    await call.message.edit_reply_markup(reply_markup=kb([
        [("🗑 Да, удалить плагин и пост", f"ady:{slug}")], [("↩️ Нет", f"ap:{slug}")]]))
    await call.answer("Удалить навсегда?", show_alert=True)


@router.callback_query(F.data.startswith("ady:"))
async def cb_admin_delete_yes(call: CallbackQuery, state: FSMContext) -> None:
    plugin = db.get_plugin(call.data[4:])
    if not is_admin(call.from_user.id) or not plugin:
        await call.answer()
        return
    if plugin["channel_msg_id"]:
        await delete_quietly(CHANNEL_ID, plugin["channel_msg_id"])
    db.delete_plugin(plugin["slug"])
    await show(state, call.message.chat.id, f"🗑 {esc(plugin['data']['name'])} удалён.",
               kb([[("◀️ К списку", "al:0")]]), edit=call.message)
    await call.answer()


@router.callback_query(F.data.startswith("as:"))
async def cb_admin_setting(call: CallbackQuery, state: FSMContext) -> None:
    if not is_admin(call.from_user.id):
        await call.answer()
        return
    which = call.data[3:]
    await state.set_state(Flow.checked if which == "checked" else Flow.minver)
    current = checked_version() if which == "checked" else min_version()
    title = "Версия для «Проверено на»" if which == "checked" else "Минимальная версия для новых плагинов"
    await show(state, call.message.chat.id, f"{title}\nСейчас: <b>{esc(current)}</b>\n\nНапишите новую:",
               kb([[("◀️ Назад", "adm")]]), edit=call.message)
    await call.answer()


@router.message(StateFilter(Flow.checked, Flow.minver), F.text)
async def on_admin_setting(message: Message, state: FSMContext) -> None:
    if not is_admin(message.from_user.id):
        return
    value = message.text.strip()
    if not re.fullmatch(r"\d+(\.\d+){0,3}", value):
        await show(state, message.chat.id, "❗️ Нужна версия вида 13.2 или 13.2.1\n\nНапишите новую:",
                   kb([[("◀️ Назад", "adm")]]), user_msg=message)
        return
    key = "checked_version" if await state.get_state() == Flow.checked.state else "min_version"
    db.set_setting(key, value)
    await reset(state)
    await show(state, message.chat.id, admin_text(), admin_kb(), user_msg=message)


@router.callback_query(F.data == "adg")
async def cb_digest(call: CallbackQuery) -> None:
    if not is_admin(call.from_user.id):
        await call.answer()
        return
    since = float(db.get_setting("last_digest", "0"))
    updated = db.plugins_updated_since(since)
    if not updated:
        await call.answer("С прошлого дайджеста обновлений нет", show_alert=True)
        return
    lines = ["🔄 <b>Обновлённые плагины</b> · <b>Updated plugins</b>", ""]
    for p in updated[:40]:
        link = channel_link(p["channel_msg_id"]) or post.bot_link(BOT_USERNAME, p["slug"])
        lines.append(f'• <a href="{link}">{esc(p["data"]["name"])}</a>')
    lines += ["", f'<a href="{post.bot_link(BOT_USERNAME, "start")}">Уведомления об обновлениях — в боте</a>']
    await bot.send_message(CHANNEL_ID, "\n".join(lines), link_preview_options=NO_PREVIEW)
    db.set_setting("last_digest", str(time.time()))
    await call.answer(f"Опубликовано: {len(updated)}", show_alert=True)


# ---- search (any other text in DM) ------------------------------------------------

@router.message(F.chat.type == ChatType.PRIVATE, F.text, StateFilter(None))
async def on_search(message: Message, state: FSMContext) -> None:
    lang = lang_of(message.from_user)
    q = message.text.strip()
    if q.startswith("/"):
        await show(state, message.chat.id, welcome(lang), main_menu(lang), user_msg=message)
        return
    found = db.search_plugins(q)
    if not found:
        await show(state, message.chat.id, f"{t('nothing_found', lang, q=esc(q))}\n\n{welcome(lang)}",
                   main_menu(lang), user_msg=message)
        return
    await show(state, message.chat.id, t("found", lang, q=esc(q)),
               plugin_list_kb(found[:PAGE], 0, "x", "m:home", lang), user_msg=message)


@router.errors()
async def on_error(event) -> bool:
    """A button pressed while the bot was down can no longer be answered: nothing to fix, don't log a traceback."""
    e = event.exception
    if isinstance(e, TelegramBadRequest) and "query is too old" in str(e):
        return True
    logging.error("update failed", exc_info=(type(e), e, e.__traceback__))
    return True


@router.message(F.chat.type == ChatType.PRIVATE)
async def on_other(message: Message) -> None:
    """Stickers, photos, voice…: nothing to do with them, keep the chat clean."""
    await delete_quietly(message.chat.id, message.message_id)


# ---- run --------------------------------------------------------------------------

bot = Bot(BOT_TOKEN, default=DefaultBotProperties(parse_mode=ParseMode.HTML))


async def main() -> None:
    global BOT_USERNAME
    logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(name)s: %(message)s")
    db.conn()
    me = await bot.get_me()
    BOT_USERNAME = me.username
    dp = Dispatcher()
    dp.message.outer_middleware(Flood())
    dp.callback_query.outer_middleware(Flood())
    dp.message.outer_middleware(Users())
    dp.callback_query.outer_middleware(Users())
    dp.inline_query.outer_middleware(Users())
    dp.include_router(router)
    asyncio.create_task(scheduler())
    asyncio.create_task(backfill_repos())
    logging.info("@%s → channel %s, moderation %s", BOT_USERNAME, CHANNEL_ID, MOD_CHAT_IDS)
    await dp.start_polling(bot, allowed_updates=dp.resolve_used_update_types())


if __name__ == "__main__":
    asyncio.run(main())
