// @name Удалить мои сообщения
// @id delete-my-messages
// @version 1.0
// @min_version 13.0
// @description Удаляет у всех участников все ваши сообщения в группе, где вы сейчас. Запуск: команда .wipe в группе или пункт «Удалить все мои сообщения здесь» в меню сообщения; повторная команда останавливает. Ищет ваши сообщения и удаляет их, поэтому при установке будет предупреждение о чтении истории и удалении сообщений. Ничего никуда не отправляет.
// @author AlkuGram

// Deletes every message of yours in one group, for all members. Two triggers start it: the command (".wipe" by
// default) typed in the group's message field, which is not sent, and the message action «Удалить все мои сообщения
// здесь». The same trigger again stops a run. messages.search (from_id: "self") finds your messages 100 at a time,
// newest first, and each batch is deleted with channels.deleteMessages (supergroups) or messages.deleteMessages
// (basic groups). FLOOD_WAIT is waited out; a batch the server refuses is retried message by message. Nothing leaves
// the phone: the plugin only calls Telegram as your account.

// Ids of the chats being cleaned right now → { stop, deleted, failed, title }.
var running = {};

var TWO32 = 4294967296;
var PAUSE_MS = 350;          // between batches, to stay clear of FLOOD_WAIT
var MAX_FLOOD_WAIT_S = 600;  // longer waits stop the run instead of hanging for hours

// MARK: settings

AlkuGram.settings(function () {
  var rows = [
    { type: "header", text: "Запуск" },
    { type: "input", key: "command", text: "Команда", default: ".wipe" },
    { type: "switch", key: "confirm", text: "Спрашивать подтверждение", default: true },
    { type: "input", key: "older_days", text: "Только старше, дней (0 — все)", default: "0" },
    { type: "divider", text: "Откройте группу и отправьте команду: она не уйдёт в чат, а запустит удаление. То же — через меню любого сообщения: «Удалить все мои сообщения здесь». Повторная команда останавливает." }
  ];
  var active = Object.keys(running);
  if (active.length) {
    rows.push({ type: "header", text: "Сейчас идёт" });
    active.forEach(function (key) {
      var s = running[key];
      rows.push({
        type: "text",
        text: "Остановить: " + (s.title || "чат") + " (удалено " + s.deleted + ")",
        onClick: function () { s.stop = true; AlkuGram.toast("Останавливаю…"); }
      });
    });
  }
  return rows;
});

function command() {
  return String(AlkuGram.getSetting("command", ".wipe") || ".wipe").trim().toLowerCase();
}

function olderThanDays() {
  var n = parseInt(String(AlkuGram.getSetting("older_days", "0")), 10);
  return isFinite(n) && n > 0 ? n : 0;
}

// MARK: chat ids

// Turns the id a hook gives into what sendRequest needs, or null for chats that aren't groups.
// - Android passes Bot API-style dialog ids: negative for groups (−chatId, −channelId).
// - iPhone passes its internal peer id: bits 32–34 are the kind (1 group, 2 supergroup/channel),
//   the bits above them are the high part of the Telegram id. iPhone builds before 308 read only
//   Bot API ids in sendRequest (an internal id gave PEER_NOT_FOUND), so the id is converted:
//   −chatId for a group, −100… for a supergroup. Builds 308+ take either form.
function resolveChat(rawId) {
  var id = Number(rawId);
  if (!isFinite(id) || id === 0) return null;
  if (id < 0) {
    return { key: String(id), peer: id, kind: null };   // Android: basic group or supergroup, probed later
  }
  var upper = Math.floor(id / TWO32);
  var low = id - upper * TWO32;
  var ns = upper % 8;
  var tgId = Math.floor(upper / 8) * TWO32 + low;
  if (ns === 1) return { key: String(id), peer: -tgId, kind: "chat" };
  if (ns === 2) return { key: String(id), peer: -(1000000000000 + tgId), kind: "channel" };
  return null;
}

// MARK: Telegram calls

function errorText(e) {
  if (!e) return "неизвестная ошибка";
  return String(e.text || e.message || e);
}

function call(request) {
  return new Promise(function (resolve, reject) {
    AlkuGram.sendRequest(request, function (result, error) {
      if (error) reject(error); else resolve(result);
    });
  });
}

// A call that waits out FLOOD_WAIT_N and tries again.
async function callPatiently(request, state) {
  for (;;) {
    try {
      return await call(request);
    } catch (e) {
      var m = /FLOOD_WAIT_(\d+)/.exec(errorText(e));
      if (!m) throw e;
      var seconds = parseInt(m[1], 10);
      if (seconds > MAX_FLOOD_WAIT_S) throw e;
      AlkuGram.toast("Telegram просит подождать " + seconds + " с…");
      await sleep(seconds * 1000 + 500);
      if (state.stop) throw { text: "STOPPED" };
    }
  }
}

// Android doesn't say whether a group is a basic group or a supergroup: ask harmlessly.
// Only a failure to resolve the peer as a channel means "basic group"; any other error stops,
// because messages.deleteMessages without a peer would apply the ids to the wrong chats.
async function probeKind(target, state) {
  if (target.kind) return;
  try {
    await callPatiently({ _: "channels.getMessages", channel: target.peer, id: [] }, state);
    target.kind = "channel";
  } catch (e) {
    var t = errorText(e);
    if (t === "PEER_NOT_FOUND" || t === "CHANNEL_INVALID" || t === "PEER_ID_INVALID") {
      target.kind = "chat";
    } else {
      throw e;
    }
  }
}

function deleteRequest(target, ids) {
  if (target.kind === "channel") {
    return { _: "channels.deleteMessages", channel: target.peer, id: ids };
  }
  return { _: "messages.deleteMessages", revoke: true, id: ids };
}

async function deleteIds(target, ids, state) {
  try {
    await callPatiently(deleteRequest(target, ids), state);
    state.deleted += ids.length;
  } catch (e) {
    if (errorText(e) === "STOPPED" || ids.length === 1) {
      if (ids.length === 1 && errorText(e) !== "STOPPED") { state.failed += 1; return; }
      throw e;
    }
    // One message the server refuses fails the whole batch: retry them one by one.
    for (var i = 0; i < ids.length && !state.stop; i++) {
      try {
        await callPatiently(deleteRequest(target, [ids[i]]), state);
        state.deleted += 1;
      } catch (e2) {
        if (errorText(e2) === "STOPPED") throw e2;
        state.failed += 1;
      }
    }
  }
}

// MARK: the run

async function wipe(target, title) {
  var state = { stop: false, deleted: 0, failed: 0, title: title };
  running[target.key] = state;
  var days = olderThanDays();
  var maxDate = days > 0 ? Math.floor(Date.now() / 1000) - days * 86400 : 0;
  var offsetId = 0;
  var lastReport = 0;
  AlkuGram.toast("Удаляю ваши сообщения… Повторите команду, чтобы остановить.");
  try {
    await probeKind(target, state);
    while (!state.stop) {
      var res = await callPatiently({
        _: "messages.search",
        peer: target.peer,
        q: "",
        from_id: "self",
        filter: { _: "inputMessagesFilterEmpty" },
        min_date: 0,
        max_date: maxDate,
        offset_id: offsetId,
        add_offset: 0,
        limit: 100,
        max_id: 0,
        min_id: 0,
        hash: 0
      }, state);
      var list = (res && res.messages) || [];
      var ids = [];
      for (var i = 0; i < list.length; i++) {
        var m = list[i];
        if (m && m._ !== "messageEmpty" && typeof m.id === "number" && m.id > 0) ids.push(m.id);
      }
      if (!ids.length) break;
      offsetId = Math.min.apply(null, ids);
      await deleteIds(target, ids, state);
      if (state.deleted - lastReport >= 300) {
        lastReport = state.deleted;
        AlkuGram.toast("Удалено " + state.deleted + "…");
      }
      await sleep(PAUSE_MS);
    }
    var summary = (state.stop ? "Остановлено. " : "Готово. ") + "Удалено: " + state.deleted +
      (state.failed ? ", не удалось: " + state.failed : "");
    AlkuGram.toast(summary);
    if (state.deleted >= 300) AlkuGram.notify(title || "Удаление сообщений", summary);
  } catch (e) {
    var t = errorText(e);
    if (t === "STOPPED") {
      AlkuGram.toast("Остановлено. Удалено: " + state.deleted);
    } else {
      AlkuGram.toast("Ошибка: " + t + ". Удалено: " + state.deleted);
      AlkuGram.log("delete-my-messages:", t);
    }
  }
  delete running[target.key];
}

async function start(rawId, title) {
  var target = resolveChat(rawId);
  if (!target) {
    AlkuGram.toast("Это работает только в группах");
    return;
  }
  var current = running[target.key];
  if (current) {
    current.stop = true;
    AlkuGram.toast("Останавливаю… Удалено: " + current.deleted);
    return;
  }
  if (AlkuGram.getSetting("confirm", true)) {
    var days = olderThanDays();
    var ok = await AlkuGram.ui.confirm(
      "Удалить все свои сообщения?",
      "Все ваши сообщения" + (days ? " старше " + days + " дн." : "") +
        " в «" + (title || "этой группе") + "» будут удалены у всех участников. Отменить это нельзя."
    );
    if (!ok) return;
  }
  await wipe(target, title);
}

// MARK: triggers

// 1. A command typed in the group's message field. It is not sent.
AlkuGram.onOutgoing(function (text, chat) {
  if (String(text || "").trim().toLowerCase() !== command()) return text;
  if (chat.type !== "group" && chat.type !== "channel") return text;   // in private chats the command is sent as is
  setTimeout(function () { start(chat.id, chat.title); }, 0);
  return false;
});

// 2. The message menu: touch and hold any message in the group.
AlkuGram.addMessageAction("Удалить все мои сообщения здесь", function (message) {
  if (message.isPrivate) {
    AlkuGram.toast("Это работает только в группах");
    return;
  }
  start(message.chatId, message.chatTitle);
});
