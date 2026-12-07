"""Channel post / card text, categories, the rules quiz and the user-facing strings."""

import datetime
import html
import os
import random

CHANNEL = os.environ.get("CHANNEL", "alkugram_plugins").lstrip("@")
RULES_URL = os.environ.get("RULES_URL", "")

CATEGORIES = [
    # key, emoji, ru, en  (hashtags are the names without spaces)
    ("look", "🎨", "Внешний вид", "Appearance"),
    ("chats", "💬", "Чаты", "Chats"),
    ("media", "🖼", "Медиа", "Media"),
    ("privacy", "🔒", "Приватность", "Privacy"),
    ("tools", "🧰", "Инструменты", "Tools"),
    ("integr", "🤖", "Интеграции", "Integrations"),
    ("fun", "🎮", "Развлечения", "Fun"),
    ("libs", "📚", "Библиотеки", "Libraries"),
]
CAT = {key: (emoji, ru, en) for key, emoji, ru, en in CATEGORIES}
MAX_CATEGORIES = 3


def esc(value) -> str:
    return html.escape(str(value or ""), quote=False)


def cat_name(key: str, lang: str) -> str:
    emoji, ru, en = CAT.get(key, ("", key, key))
    return ru if lang == "ru" else en


def hashtag(text: str) -> str:
    return "#" + "".join(ch for ch in text if ch.isalnum() or ch == "_")


def today() -> str:
    return datetime.date.today().strftime("%d.%m.%y")


def bot_link(bot_username: str, payload: str) -> str:
    return f"https://t.me/{bot_username}?start={payload}"


# ---- channel post -----------------------------------------------------------

_LABELS = {
    "ru": ("Название", "Автор", "Описание", "Использование", "Настройки", "Категории", "Минимальная версия",
           "Проверено на", "Что нового"),
    "en": ("Title", "Author", "Description", "Usage", "Settings", "Categories", "Min.version", "Checked on",
           "What's new"),
}


def _block(data: dict, lang: str, limit: int | None = None, changelog: bool = False) -> str:
    l_name, l_author, l_desc, l_usage, l_settings, l_cats, l_min, l_checked, l_new = _LABELS[lang]

    def cut(text: str) -> str:
        if limit and len(text) > limit:
            return text[: limit - 1].rstrip() + "…"
        return text

    lines = [
        f"<b>{l_name}:</b> {esc(data.get('name'))}",
        f"<b>{l_author}:</b> {esc(data.get('author'))}",
    ]
    if data.get("fork_name"):
        lines.append(("<b>Форк:</b> " if lang == "ru" else "<b>Fork of:</b> ") + esc(data["fork_name"]))
    lines += [
        f"<b>{l_desc}:</b> {esc(cut(data.get('description', {}).get(lang, '')))}",
    ]
    usage = data.get("usage", {}).get(lang, "")
    if usage:
        lines.append(f"<b>{l_usage}:</b> {esc(cut(usage))}")
    lines.append(f"<b>{l_settings}:</b> {'✔️' if data.get('settings') else '✖️'}")
    cats = data.get("categories") or []
    if cats:
        lines.append(f"<b>{l_cats}:</b> {esc(', '.join(cat_name(c, lang) for c in cats))}")
    if data.get("min_version"):
        lines.append(f"<b>{l_min}:</b> {esc(data['min_version'])}")
    if data.get("checked_on"):
        lines.append(f"<b>{l_checked}:</b> {esc(data['checked_on'])}")
    new = data.get("changelog", {}).get(lang, "") if changelog else ""
    if new:
        lines.append(f"<b>{l_new}:</b> {esc(cut(new))}")
    return "\n".join(lines)


def post_html(data: dict, bot_username: str, slug: str | None, limit: int | None = None,
              changelog: bool = False) -> str:
    """The channel post: RU and EN in expandable quotes, hashtags, bot links."""
    tags = [f"#Plugins@{CHANNEL}"]
    for c in data.get("categories") or []:
        tags += [hashtag(cat_name(c, "ru")), hashtag(cat_name(c, "en"))]
    links = []
    if slug:
        links.append(f'<a href="{bot_link(bot_username, slug)}">Открыть в боте</a>')
    links.append(f'<a href="{bot_link(bot_username, "submit")}">Предложить плагин</a>')
    return (
        "🇷🇺 <b>[RU]:</b>\n"
        f"<blockquote expandable>{_block(data, 'ru', limit, changelog)}</blockquote>\n\n"
        "🇺🇸 <b>[EN]:</b>\n"
        f"<blockquote expandable>{_block(data, 'en', limit, changelog)}</blockquote>\n\n"
        + " | ".join(tags) + "\n\n" + " | ".join(links)
    )


def post_variants(data: dict, bot_username: str, slug: str | None, changelog: bool = False):
    """Full caption first, then shorter ones, for the 1024-character caption limit."""
    yield post_html(data, bot_username, slug, None, changelog)
    for limit in (400, 250, 160, 100, 60):
        yield post_html(data, bot_username, slug, limit, changelog)


# ---- user-facing strings ----------------------------------------------------

T = {
    "welcome": {
        "ru": "🧩 <b>Плагины AlkuGram</b>\n\n• <b>Каталог</b> — плагины по категориям и поиск (просто напишите "
              "название; в любом чате работает @{bot} запрос)\n• <b>Уведомления</b>, когда плагин обновился\n"
              "• <b>Предложить</b> свой плагин или его обновление — заявку проверят модераторы\n\n"
              "Канал: @{channel}",
        "en": "🧩 <b>AlkuGram Plugins</b>\n\n• <b>Catalog</b> — plugins by category and search (just type a name; "
              "@{bot} query works in any chat)\n• <b>Notifications</b> when a plugin is updated\n"
              "• <b>Suggest</b> your plugin or its update — moderators review every submission\n\n"
              "Channel: @{channel}",
    },
    "catalog": {"ru": "📂 Каталог", "en": "📂 Catalog"},
    "profile": {"ru": "👤 Профиль", "en": "👤 Profile"},
    "suggest": {"ru": "➕ Предложить", "en": "➕ Suggest"},
    "back": {"ru": "◀️ Назад", "en": "◀️ Back"},
    "cancel": {"ru": "✖️ Отмена", "en": "✖️ Cancel"},
    "all": {"ru": "Все плагины", "en": "All plugins"},
    "choose_cat": {"ru": "📂 Выберите категорию:", "en": "📂 Choose a category:"},
    "empty": {"ru": "Здесь пока пусто.", "en": "Nothing here yet."},
    "nothing_found": {"ru": "Ничего не нашлось по запросу «{q}».", "en": "Nothing found for “{q}”."},
    "found": {"ru": "🔎 Найдено по запросу «{q}»:", "en": "🔎 Results for “{q}”:"},
    "sub_on": {"ru": "🔔 Уведомлять об обновлениях", "en": "🔔 Notify about updates"},
    "sub_off": {"ru": "🔕 Не уведомлять", "en": "🔕 Stop notifications"},
    "in_channel": {"ru": "📢 Пост в канале", "en": "📢 Channel post"},
    "profile_text": {
        "ru": "👤 <b>Профиль</b>\n\nВаших плагинов: {mine}\nПодписок на обновления: {subs}\nОткрытых заявок: {pending}",
        "en": "👤 <b>Profile</b>\n\nYour plugins: {mine}\nUpdate subscriptions: {subs}\nOpen submissions: {pending}",
    },
    "my_plugins": {"ru": "🧩 Мои плагины", "en": "🧩 My plugins"},
    "my_subs": {"ru": "🔔 Подписки", "en": "🔔 Subscriptions"},
    "language": {"ru": "🌐 English", "en": "🌐 Русский"},
    "submit_menu": {
        "ru": "➕ <b>Предложить плагин</b>\n\nПеред отправкой прочитайте правила публикации.{rules}\n\n"
              "Новый плагин и обновление отправляются одинаково: пришлите файл. Если его <code>id</code> совпадает "
              "с вашим опубликованным плагином или заявкой, это будет обновление.",
        "en": "➕ <b>Suggest a plugin</b>\n\nRead the publishing rules before you send.{rules}\n\n"
              "A new plugin and an update are sent the same way: send the file. If its <code>id</code> matches your "
              "published plugin or submission, it becomes an update.",
    },
    "new_plugin": {"ru": "🧩 Отправить плагин", "en": "🧩 Send a plugin"},
    "rules": {"ru": "📖 Правила", "en": "📖 Rules"},
    "quiz_intro": {
        "ru": "📝 <b>Мини-тест по правилам</b>\n\nПеред первой заявкой ответьте на {n} вопросов. Ошибка — тест "
              "начнётся заново с новыми вопросами. Проходится один раз.",
        "en": "📝 <b>Rules quiz</b>\n\nBefore your first submission answer {n} questions. A mistake restarts the "
              "quiz with new questions. You only pass it once.",
    },
    "quiz_start": {"ru": "▶️ Начать тест", "en": "▶️ Start"},
    "quiz_q": {"ru": "<b>Вопрос {i} из {n}</b>\n\n", "en": "<b>Question {i} of {n}</b>\n\n"},
    "quiz_wrong": {"ru": "Неверно. Перечитайте правила — тест начнётся заново.",
                   "en": "Wrong. Re-read the rules — the quiz starts over."},
    "send_file": {
        "ru": "📎 <b>Отправьте файл плагина</b>\n\n<code>.plugin</code> или <code>.js</code>, до {mb} МБ. "
              "Название, автор, описание и версия берутся из файла.",
        "en": "📎 <b>Send the plugin file</b>\n\n<code>.plugin</code> or <code>.js</code>, up to {mb} MB. "
              "The name, author, description and version are read from the file.",
    },
    "bad_ext": {"ru": "Нужен файл .plugin или .js.", "en": "Send a .plugin or .js file."},
    "too_big": {"ru": "Файл больше {mb} МБ.", "en": "The file is larger than {mb} MB."},
    "no_name": {"ru": "В файле нет названия (__name__ или // @name).", "en": "The file has no name (__name__ or // @name)."},
    "old_min": {
        "ru": "❗️ Минимальная версия <b>{v}</b> больше не поддерживается.\n\nМинимум — <b>{min}</b>. Укажите "
              "<code>{field}</code> не ниже {min} и отправьте файл заново.",
        "en": "❗️ Minimum version <b>{v}</b> is no longer supported.\n\nThe minimum is <b>{min}</b>. Set "
              "<code>{field}</code> to {min} or higher and send the file again.",
    },
    "foreign_id": {
        "ru": "Плагин с id <code>{id}</code> уже опубликован другим автором. Смените id или напишите модераторам.",
        "en": "A plugin with id <code>{id}</code> is already published by another author. Change the id or contact "
              "the moderators.",
    },
    "ask_desc": {
        "ru": "✏️ Введите <b>описание</b>: что делает плагин. Можно на русском или английском — второй язык бот "
              "переведёт сам.",
        "en": "✏️ Enter the <b>description</b>: what the plugin does. Russian or English — the bot translates it "
              "into the other language.",
    },
    "ask_usage": {
        "ru": "✏️ Введите <b>использование</b>: как им пользоваться.\nПример: <code>Откройте чат и напишите "
              ".calc 2+2</code>\nЕсли всё работает само — напишите, что именно происходит (напр. "
              "<code>Пассивно: показывает погоду при открытии чата</code>).",
        "en": "✏️ Enter the <b>usage</b>: how to use it.\nExample: <code>Open a chat and type .calc 2+2</code>\n"
              "If it works by itself, say what happens (e.g. <code>Passive: shows the weather when a chat "
              "opens</code>).",
    },
    "ask_changelog": {
        "ru": "🆕 Это обновление <b>{name}</b> ({old} → {new}).\n\nНапишите, <b>что нового</b> — увидят подписчики. "
              "Или «-», чтобы пропустить.",
        "en": "🆕 This is an update of <b>{name}</b> ({old} → {new}).\n\nWrite <b>what's new</b> — subscribers will "
              "see it. Or “-” to skip.",
    },
    "ask_cats": {"ru": "Выберите от 1 до {n} категорий и нажмите «Готово».",
                 "en": "Choose 1 to {n} categories and tap “Done”."},
    "done": {"ru": "✅ Готово", "en": "✅ Done"},
    "need_cat": {"ru": "Выберите хотя бы одну категорию", "en": "Choose at least one category"},
    "max_cat": {"ru": "Не больше {n} категорий", "en": "No more than {n} categories"},
    "translating": {"ru": "⏳ Перевожу…", "en": "⏳ Translating…"},
    "preview_head": {
        "ru": "👀 <b>Так будет выглядеть пост.</b> Поправьте поля кнопками ниже и отправьте на проверку.\n\n",
        "en": "👀 <b>This is how the post will look.</b> Fix any field with the buttons and send it for review.\n\n",
    },
    "f_name": {"ru": "✏️ Название", "en": "✏️ Title"},
    "f_author": {"ru": "👤 Автор", "en": "👤 Author"},
    "f_desc": {"ru": "📄 Описание", "en": "📄 Description"},
    "f_usage": {"ru": "📖 Использование", "en": "📖 Usage"},
    "f_settings": {"ru": "⚙️ Настройки: {v}", "en": "⚙️ Settings: {v}"},
    "f_min": {"ru": "🔢 Мин. версия", "en": "🔢 Min. version"},
    "f_cats": {"ru": "🗂 Категории", "en": "🗂 Categories"},
    "f_notbefore": {"ru": "🕓 Не раньше…", "en": "🕓 Not before…"},
    "f_changelog": {"ru": "🆕 Что нового", "en": "🆕 What's new"},
    "send_to_admin": {"ru": "📨 Отправить на проверку", "en": "📨 Send for review"},
    "ask_field": {"ru": "Введите новое значение «{f}»:", "en": "Enter the new “{f}”:"},
    "ask_notbefore": {
        "ru": "Когда опубликовать не раньше? Формат <code>ДД.ММ ЧЧ:ММ</code> (МСК), или «-» — сразу после одобрения.",
        "en": "Publish not before when? Format <code>DD.MM HH:MM</code> (Moscow time), or “-” for right after approval.",
    },
    "bad_date": {"ru": "Не понял дату. Пример: 05.12 18:00", "en": "Couldn't read the date. Example: 05.12 18:00"},
    "cancel_q": {"ru": "Отменить заявку? Всё заполненное удалится.", "en": "Cancel the submission? Everything you filled in is deleted."},
    "cancel_yes": {"ru": "🗑 Да, отменить", "en": "🗑 Yes, cancel"},
    "cancel_no": {"ru": "↩️ Вернуться", "en": "↩️ Go back"},
    "cancelled": {"ru": "Заявка отменена.", "en": "Submission cancelled."},
    "sent": {
        "ru": "📨 Заявка №{id} отправлена модераторам. Решение придёт сюда.",
        "en": "📨 Submission #{id} was sent to the moderators. The decision will arrive here.",
    },
    "approved": {
        "ru": "✅ Ваш плагин <b>{name}</b> опубликован!{link}",
        "en": "✅ Your plugin <b>{name}</b> is published!{link}",
    },
    "approved_update": {"ru": "✅ Обновление <b>{name}</b> {v} опубликовано.{link}",
                        "en": "✅ The <b>{name}</b> {v} update is published.{link}"},
    "scheduled": {"ru": "✅ Заявка одобрена, плагин <b>{name}</b> выйдет {when}.",
                  "en": "✅ Approved: <b>{name}</b> will be published {when}."},
    "rejected": {
        "ru": "❌ Заявка на <b>{name}</b> отклонена.\n\n<b>Причина:</b> {reason}\n\nОтказ — не бан: можно доработать "
              "и прислать снова.",
        "en": "❌ The <b>{name}</b> submission was declined.\n\n<b>Reason:</b> {reason}\n\nA decline is not a ban: "
              "you can improve it and send again.",
    },
    "update_note": {
        "ru": "🔄 <b>{name}</b> обновлён до {v}.{new}",
        "en": "🔄 <b>{name}</b> was updated to {v}.{new}",
    },
    "has_draft": {"ru": "Сначала закончите или отмените текущую заявку.",
                  "en": "Finish or cancel your current submission first."},
    # updates: of a published plugin, or a new file for a submission that is not decided yet
    "upd_btn": {"ru": "⬆️ Выпустить обновление", "en": "⬆️ Release an update"},
    "my_reqs": {"ru": "📨 Мои заявки", "en": "📨 My submissions"},
    "replace_file": {"ru": "📎 Заменить файл", "en": "📎 Replace the file"},
    "withdraw": {"ru": "↩️ Отозвать заявку", "en": "↩️ Withdraw"},
    "continue": {"ru": "✏️ Продолжить заполнение", "en": "✏️ Continue editing"},
    "withdrawn": {"ru": "Заявка №{id} отозвана.", "en": "Submission #{id} withdrawn."},
    "send_new_file": {
        "ru": "📎 Пришлите новый файл для <b>{name}</b> (.plugin или .js, до {mb} МБ).\n"
              "<code>id</code> в файле должен остаться <code>{id}</code>.",
        "en": "📎 Send the new file for <b>{name}</b> (.plugin or .js, up to {mb} MB).\n"
              "The <code>id</code> in the file must stay <code>{id}</code>.",
    },
    "id_mismatch": {
        "ru": "В файле id <code>{got}</code>, а у плагина <code>{want}</code>. Обновление должно иметь тот же id.",
        "en": "The file's id is <code>{got}</code>, the plugin's is <code>{want}</code>. An update must keep the id.",
    },
    "file_replaced": {
        "ru": "🔁 <b>Файл заменён</b>: v{old} → v{new}. Проверьте пост и отправьте заявку снова.\n\n",
        "en": "🔁 <b>File replaced</b>: v{old} → v{new}. Check the post and send the submission again.\n\n",
    },
    "req_head": {"ru": "📨 <b>Заявка №{id}</b> · {kind}\nСтатус: {status}",
                 "en": "📨 <b>Submission #{id}</b> · {kind}\nStatus: {status}"},
    "kind_new": {"ru": "новый плагин", "en": "new plugin"},
    "kind_update": {"ru": "обновление", "en": "update"},
    "st_draft": {"ru": "✏️ не отправлена", "en": "✏️ not sent"},
    "st_pending": {"ru": "⏳ на проверке", "en": "⏳ in review"},
    "st_scheduled": {"ru": "🕓 одобрена, ждёт времени публикации", "en": "🕓 approved, waiting for its time"},
    "req_closed": {
        "ru": "Эта заявка уже рассмотрена. Если плагин опубликован, выпустите обновление из его карточки.",
        "en": "This submission is already decided. If the plugin is published, release an update from its card.",
    },
    "admin_replaced": {
        "ru": "🔧 Модератор заменил файл вашей заявки №{id} на <b>{name}</b> v{v}.",
        "en": "🔧 A moderator replaced the file of your submission #{id} with <b>{name}</b> v{v}.",
    },
    "req_hint": {
        "ru": "Нашли баг до публикации? «Заменить файл» — заявка вернётся к вам с новым файлом, остальное сохранится.",
        "en": "Found a bug before it's published? “Replace the file” returns the submission to you with the new file; "
              "everything else is kept.",
    },
}


T.update({
    # git: every plugin is a repository; branches propose changes, forks become new plugins
    "git_btn": {"ru": "🌿 Ветки и версии", "en": "🌿 Branches & versions"},
    "fork_btn": {"ru": "🍴 Форк", "en": "🍴 Fork"},
    "git_head": {"ru": "🌿 <b>{name}</b> · git", "en": "🌿 <b>{name}</b> · git"},
    "git_fork_of": {"ru": "🍴 Форк плагина <b>{parent}</b>", "en": "🍴 Fork of <b>{parent}</b>"},
    "git_branches": {"ru": "Ветки:", "en": "Branches:"},
    "git_main_line": {"ru": "• <b>main</b> — релизы: {n} · сейчас v{v}",
                      "en": "• <b>main</b> — releases: {n} · now v{v}"},
    "git_branch_line": {"ru": "• <b>{b}</b> — {who} · +{n} к main{state}",
                        "en": "• <b>{b}</b> — {who} · +{n} over main{state}"},
    "git_merged": {"ru": " · ✅ влита", "en": " · ✅ merged"},
    "git_merging": {"ru": " · ⏳ на проверке", "en": " · ⏳ in review"},
    "git_forks": {"ru": "Форков: {n}", "en": "Forks: {n}"},
    "git_hint": {
        "ru": "Каждая версия — коммит в <b>main</b>. Предложить правку автору — своя ветка: он может влить её "
              "обновлением (через модерацию). Форк — отдельный плагин со всей историей этого.",
        "en": "Every version is a commit on <b>main</b>. To suggest a change, push your own branch: the author can "
              "merge it as an update (moderated). A fork is a separate plugin that keeps this one's history.",
    },
    "git_new_branch": {"ru": "➕ Предложить правку (ветка)", "en": "➕ Suggest a change (branch)"},
    "git_forks_btn": {"ru": "🍴 Форки ({n})", "en": "🍴 Forks ({n})"},
    "git_bundle": {"ru": "📦 Скачать репозиторий", "en": "📦 Download the repository"},
    "git_bundle_caption": {
        "ru": "📦 Репозиторий <b>{name}</b>: все ветки и теги.\n<code>git clone {file} {slug}</code>",
        "en": "📦 <b>{name}</b> repository: every branch and tag.\n<code>git clone {file} {slug}</code>",
    },
    "git_branch_head": {"ru": "🌿 <b>{name}</b> / <b>{b}</b>{who}\n\nКоммиты (новые сверху), нажмите — пришлю файл:",
                        "en": "🌿 <b>{name}</b> / <b>{b}</b>{who}\n\nCommits (newest first), tap to get the file:"},
    "git_commit_btn": {"ru": "📄 {v} · {d} · {msg}", "en": "📄 {v} · {d} · {msg}"},
    "git_push": {"ru": "📤 Новый коммит", "en": "📤 New commit"},
    "git_merge": {"ru": "✅ Влить в main (обновление)", "en": "✅ Merge into main (update)"},
    "git_delete": {"ru": "🗑 Удалить ветку", "en": "🗑 Delete the branch"},
    "git_deleted": {"ru": "Ветка удалена.", "en": "Branch deleted."},
    "git_ask_name": {
        "ru": "🌿 Правка для <b>{name}</b>\n\nНазвание ветки: латиница, цифры, <code>-</code>, до 24 символов "
              "(например <code>fix-typo</code>).",
        "en": "🌿 A change to <b>{name}</b>\n\nBranch name: latin letters, digits, <code>-</code>, up to 24 "
              "characters (e.g. <code>fix-typo</code>).",
    },
    "git_use_name": {"ru": "Взять «{b}»", "en": "Use “{b}”"},
    "git_bad_name": {"ru": "Такое имя не подходит.", "en": "That name won't do."},
    "git_taken": {"ru": "Ветка <code>{b}</code> уже есть у другого человека — выберите другое имя.",
                  "en": "Branch <code>{b}</code> belongs to someone else — pick another name."},
    "git_ask_file": {
        "ru": "📎 Пришлите файл для ветки <b>{b}</b> (.plugin или .js, до {mb} МБ). <code>id</code> должен остаться "
              "<code>{id}</code>.",
        "en": "📎 Send the file for branch <b>{b}</b> (.plugin or .js, up to {mb} MB). The <code>id</code> must stay "
              "<code>{id}</code>.",
    },
    "git_ask_msg": {"ru": "✏️ Что изменено? Одной строкой — это описание коммита.",
                    "en": "✏️ What changed? One line — the commit message."},
    "git_skip": {"ru": "Пропустить", "en": "Skip"},
    "git_pushed": {"ru": "✅ Коммит в ветку <b>{b}</b> плагина <b>{name}</b> (v{v}).{note}",
                   "en": "✅ Committed to branch <b>{b}</b> of <b>{name}</b> (v{v}).{note}"},
    "git_owner_told": {"ru": "\nАвтор плагина получил уведомление и может влить её.",
                       "en": "\nThe plugin's author was notified and can merge it."},
    "git_new_proposal": {
        "ru": "🌿 {who} предлагает правку <b>{name}</b>: ветка <b>{b}</b>, v{v}.{msg}",
        "en": "🌿 {who} suggests a change to <b>{name}</b>: branch <b>{b}</b>, v{v}.{msg}",
    },
    "git_open_branch": {"ru": "🌿 Открыть ветку", "en": "🌿 Open the branch"},
    "git_merge_busy": {"ru": "У плагина уже есть заявка на проверке — дождитесь решения.",
                       "en": "The plugin already has a submission in review — wait for it."},
    "git_merged_note": {"ru": "✅ Ваша ветка <b>{b}</b> влита в <b>{name}</b> v{v}. Спасибо!",
                        "en": "✅ Your branch <b>{b}</b> was merged into <b>{name}</b> v{v}. Thank you!"},
    "git_foreign": {
        "ru": "Плагин <code>{id}</code> принадлежит другому автору. Можно предложить ему этот файл как ветку "
              "или сделать свой форк — отдельный плагин с новым id.",
        "en": "Plugin <code>{id}</code> belongs to another author. You can suggest this file to them as a branch "
              "or make your own fork — a separate plugin with a new id.",
    },
    "fork_made": {
        "ru": "🍴 Это ваш форк <b>{name}</b>: id заменён на <code>{id}</code>.\nИзмените код (и название, если "
              "хотите) и пришлите файл сюда — он уйдёт на проверку как новый плагин, история версий «{name}» "
              "сохранится в его репозитории.",
        "en": "🍴 Your fork of <b>{name}</b>: the id is now <code>{id}</code>.\nChange the code (and the name, if you "
              "like) and send the file here — it goes to review as a new plugin, keeping “{name}”'s version history "
              "in its repository.",
    },
    "fork_same_id": {"ru": "У форка id должен отличаться от <code>{id}</code>.",
                     "en": "A fork's id must differ from <code>{id}</code>."},
})


T.update({
    # anti-spam
    "flood": {"ru": "⏳ Слишком часто. Подождите минуту.", "en": "⏳ Too fast. Wait a minute."},
    "banned": {"ru": "⛔ Вам закрыта подача плагинов, веток и форков{reason}. Вопросы — модераторам.",
               "en": "⛔ You can't submit plugins, branches or forks{reason}. Ask the moderators."},
    "limit": {"ru": "⏳ Лимит: не больше {n} {what} за {period}. Попробуйте позже.",
              "en": "⏳ Limit: at most {n} {what} per {period}. Try later."},
    "w_send": {"ru": "заявок на проверку", "en": "submissions for review"},
    "w_branch": {"ru": "новых веток", "en": "new branches"},
    "w_commit": {"ru": "коммитов", "en": "commits"},
    "w_fork": {"ru": "форков", "en": "forks"},
    "p_day": {"ru": "сутки", "en": "a day"},
    "p_hour": {"ru": "час", "en": "an hour"},
    "open_branches": {"ru": "⏳ У вас уже {n} открытых веток в этом плагине — дождитесь решения автора или удалите лишние.",
                      "en": "⏳ You already have {n} open branches in this plugin — wait for the author or delete some."},
    "no_changes": {"ru": "Файл ничем не отличается от последней версии — коммитить нечего.",
                   "en": "The file is identical to the latest version — nothing to commit."},
    "blocked_here": {"ru": "🚫 Автор плагина не принимает от вас предложения.",
                     "en": "🚫 The plugin's author doesn't accept suggestions from you."},
    "proposals_closed": {"ru": "🔒 Автор плагина сейчас не принимает предложения.",
                         "en": "🔒 The plugin's author isn't accepting suggestions right now."},
    "git_proposals_on": {"ru": "🔓 Предложения: принимаются", "en": "🔓 Suggestions: open"},
    "git_proposals_off": {"ru": "🔒 Предложения: закрыты", "en": "🔒 Suggestions: closed"},
    "git_block": {"ru": "🚫 Не принимать от {who}", "en": "🚫 Block {who}"},
    "git_unblock": {"ru": "✅ Снова принимать от {who}", "en": "✅ Unblock {who}"},
    "git_blocked_done": {"ru": "Ветки от этого человека в плагин больше не принимаются.",
                         "en": "No more branches from this person in your plugin."},
})


def t(key: str, lang: str, **kw) -> str:
    text = T[key].get(lang) or T[key]["ru"]
    return text.format(**kw) if kw else text


# ---- rules and quiz ---------------------------------------------------------

RULES = {
    "ru": """📖 <b>Правила публикации плагинов</b>

Заявка проходит три проверки: технические требования → запреты → польза. Не прошла любую — отказ.

<b>🛠 Требования</b>
• Минимальная версия AlkuGram — не ниже {min}.
• Описание и использование понятны: что делает плагин и как им пользоваться.
• Плагин проверен на актуальной версии и не ломает приложение.

<b>✖️ Не публикуется никогда</b>
• Спам и автоматизация нарушений: автопостинг, рассылки, автоинвайт, накрутки, парсеры.
• Вред людям: слежка (в т. ч. за скрытым онлайном), доксинг, кража данных, фишинг, поддельные звёзды, NFT, Premium.
• Скрытый и вредоносный код: стиллеры, майнеры, бэкдоры, скрытая выгрузка данных, автоподписка на каналы,
  выполнение произвольного кода. Загрузка дополнений и самообновление — только отдельной настройкой, выключенной
  по умолчанию.
• Поддельные галочки, бейджи и «верификация» (кроме пометки себя как автора).
• Блокировка или подмена официальных каналов и функций AlkuGram.

<b>✏️ Отклоняется, но можно доработать</b>
• Повтор того, что уже есть в AlkuGram, Telegram или в опубликованном плагине, без заметных преимуществ.
• Слишком простая задача: один цвет, одна иконка, одно слово, одна ссылка.
• Сырая реализация: падения, тормоза, захардкоженные ключи и курсы.
• Шутка без пользы и код ИИ без проверки — ИИ можно, если автор понимает и проверил код.

<b>🍴 Форки</b> — только с разрешения автора оригинала, с сохранением его авторства и описанием изменений; не ради
косметики.

<b>🗂 Как решают</b>
Заявка уходит модераторам, они голосуют «за» или «против» с причиной. Автор получает решение и причину отказа.
Отказ — не бан: доработайте и пришлите снова.""",
    "en": """📖 <b>Plugin publishing rules</b>

A submission passes three checks: technical requirements → prohibitions → usefulness. Failing any means a decline.

<b>🛠 Requirements</b>
• Minimum AlkuGram version — {min} or higher.
• A clear description and usage: what the plugin does and how to use it.
• Tested on the current version; it doesn't break the app.

<b>✖️ Never published</b>
• Spam and abuse automation: auto-posting, mass messaging, auto-invites, fake engagement, scrapers.
• Harm to people: tracking (incl. hidden online status), doxxing, data theft, phishing, fake Stars, NFTs, Premium.
• Hidden or malicious code: stealers, miners, backdoors, hidden uploads, auto-joining channels, running arbitrary
  code. Downloading add-ons and self-updating only as a separate setting that is off by default.
• Fake checkmarks, badges and “verification” (except marking yourself as the author).
• Blocking or altering AlkuGram's official channels and features.

<b>✏️ Declined, but can be improved</b>
• Repeats AlkuGram, Telegram or a published plugin without a clear advantage.
• Too simple: one colour, one icon, one word, one link.
• Raw implementation: crashes, lag, hardcoded keys and rates.
• A joke with no use, or unchecked AI code — AI is fine if the author understands and tested the code.

<b>🍴 Forks</b> — only with the original author's permission, keeping their credit and describing the changes; not
for cosmetics.

<b>🗂 How it's decided</b>
Moderators vote for or against with a reason. The author gets the decision and the reason.
A decline is not a ban: improve it and send again.""",
}

# (question, options, index of the right option) — options are shuffled per user
QUIZ = {
    "ru": [
        ("Плагин показывает, когда человек в сети, даже если тот скрыл статус. Это:",
         ["Запрещено — вред пользователям", "Разрешено с предупреждением", "Разрешено только для контактов",
          "Разрешено, это открытые данные"], 0),
        ("Плагин меняет один цвет в интерфейсе. Скорее всего:",
         ["Отклонят — слишком простая задача", "Опубликуют, если есть настройки", "Опубликуют, это кастомизация",
          "Опубликуют, если код красивый"], 0),
        ("Какая минимальная версия AlkuGram допускается для нового плагина?",
         ["Не ниже {min}", "Любая, если плагин работает", "Не ниже 11.0", "Версия не важна"], 0),
        ("Плагин рисует поддельную галочку верификации. Это:",
         ["Запрещено — подделка элементов доверия", "Разрешено, если это шутка", "Разрешено, это только локально",
          "Разрешено для своего канала"], 0),
        ("Хорошая идея, но плагин падает и тормозит. Итог:",
         ["Отказ, можно доработать и прислать снова", "Опубликуют, идея важнее", "Автора забанят",
          "Опубликуют с пометкой «бета»"], 0),
        ("Когда плагину можно загружать дополнения и обновляться самому?",
         ["Только отдельной настройкой, выключенной по умолчанию", "Всегда, это удобно",
          "Если загрузка идёт с GitHub", "Если автор предупредил в описании"], 0),
        ("Заявку отклонили. Что это значит?",
         ["Отказ — не бан: можно доработать и отправить снова", "Плагин больше никогда не примут",
          "Нужно ждать месяц", "Автор получает бан"], 0),
        ("Форк, в котором только сменили название и цвет. Это:",
         ["Не принимается — форк ради косметики", "Принимается с согласия автора",
          "Принимается, это самостоятельная работа", "Принимается, если оригинал старый"], 0),
        ("Плагин сам подписывает пользователя на каналы. Это:",
         ["Запрещено — скрытое действие", "Можно, если канал автора", "Можно, если один канал",
          "Можно с уведомлением"], 0),
        ("Плагин использует ИИ-код. Когда его примут?",
         ["Если автор понимает код, проверил его и плагин качественный", "Никогда",
          "Всегда", "Только если написать, что это ИИ"], 0),
    ],
    "en": [
        ("A plugin shows when someone is online even if they hid their status. This is:",
         ["Prohibited — harm to users", "Allowed with a warning", "Allowed for contacts only",
          "Allowed, it's public data"], 0),
        ("A plugin changes one colour in the interface. Most likely:",
         ["Declined — too simple", "Published if it has settings", "Published, it's customization",
          "Published if the code is nice"], 0),
        ("What is the minimum AlkuGram version allowed for a new plugin?",
         ["{min} or higher", "Any, if it works", "11.0 or higher", "The version doesn't matter"], 0),
        ("A plugin draws a fake verification checkmark. This is:",
         ["Prohibited — faking trust marks", "Allowed as a joke", "Allowed, it's only local",
          "Allowed for your own channel"], 0),
        ("Good idea, but the plugin crashes and lags. Result:",
         ["Declined, improve it and send again", "Published, the idea matters more", "The author is banned",
          "Published as “beta”"], 0),
        ("When may a plugin download add-ons and update itself?",
         ["Only as a separate setting, off by default", "Always, it's convenient",
          "If it downloads from GitHub", "If the description warns about it"], 0),
        ("A submission was declined. What does it mean?",
         ["Not a ban: improve it and send again", "It will never be accepted", "Wait a month",
          "The author is banned"], 0),
        ("A fork that only changed the name and colour. This is:",
         ["Not accepted — a cosmetic fork", "Accepted with the author's consent",
          "Accepted, it's independent work", "Accepted if the original is old"], 0),
        ("A plugin silently subscribes the user to channels. This is:",
         ["Prohibited — a hidden action", "Fine for the author's channel", "Fine for one channel",
          "Fine with a notification"], 0),
        ("A plugin uses AI-written code. When is it accepted?",
         ["If the author understands and tested it and it's good quality", "Never", "Always",
          "Only if marked as AI"], 0),
    ],
}
QUIZ_LEN = 6


def new_quiz(lang: str) -> list[dict]:
    """Random questions with shuffled options: [{"i": question index, "order": [option indexes]}]."""
    picks = random.sample(range(len(QUIZ["ru"])), QUIZ_LEN)
    out = []
    for i in picks:
        order = list(range(len(QUIZ["ru"][i][1])))
        random.shuffle(order)
        out.append({"i": i, "order": order})
    return out


def quiz_text(lang: str, step: int, item: dict, min_version: str) -> str:
    question, options, _ = QUIZ[lang][item["i"]]
    lines = [t("quiz_q", lang, i=step + 1, n=QUIZ_LEN) + esc(question), ""]
    for n, idx in enumerate(item["order"], 1):
        lines.append(f"<b>{n}.</b> {esc(options[idx].format(min=min_version))}")
    return "\n".join(lines)


def quiz_right(item: dict, choice: int) -> bool:
    _, _, right = QUIZ["ru"][item["i"]]
    return item["order"][choice] == right
