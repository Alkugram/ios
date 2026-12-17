// @name Комната удаления
// @id delete-room
// @version 1.2
// @description /delete в чате — входящие сообщения собеседника удаляются сами, у обоих. /delete 30 — через 30 секунд, /delete off — выключить
// @author AlkuGram
// @min_version 13.3

// How it works
// - "/delete" typed in a chat is not sent: it turns the chat into a room. From then on every incoming message there
//   is deleted for both sides as it arrives (messages.deleteMessages with revoke; in supergroups and channels
//   channels.deleteMessages, which needs the right to delete others' messages).
// - "/delete 30" waits 30 seconds first (also "/delete 5m", "/delete 1h"), so there is time to read.
// - "/delete off" (or "/delete" again in a room) turns it off. Settings list the rooms.
// - Two ways in: onIncoming deletes at once, but it only sees chats with notifications on. So every POLL_MS the
//   plugin also reads each room's latest messages (messages.getHistory) and deletes the incoming ones sent after
//   the room was turned on: muted chats work too, and what arrived while the app was closed goes on the next launch.
// - "Работать в фоне" keeps the app alive in the background (AlkuGram.keepAlive) while there is a room.

var ROOMS_KEY = "rooms";      // { chatId: { title, type, delay, since } }
var PENDING_KEY = "pending";  // [ { chatId, ids: [..], at } ]
var MAX_DELAY = 7 * 24 * 3600;
var POLL_MS = 3000;        // muted chats get no onIncoming: this is their delay
var pollPausedUntil = 0;   // set by FLOOD_WAIT on getHistory
var TWO32 = 4294967296;

function rooms() {
  var value = AlkuGram.storage.get(ROOMS_KEY);
  return value && typeof value === "object" ? value : {};
}

function saveRooms(value) {
  AlkuGram.storage.set(ROOMS_KEY, value);
  if (typeof syncRunning === "function") {
    syncRunning();
  }
}

function pending() {
  var value = AlkuGram.storage.get(PENDING_KEY);
  return Array.isArray(value) ? value : [];
}

function savePending(value) {
  AlkuGram.storage.set(PENDING_KEY, value);
}

function formatDelay(seconds) {
  if (!seconds) {
    return "сразу";
  }
  if (seconds % 3600 === 0) {
    return "через " + seconds / 3600 + " ч";
  }
  if (seconds % 60 === 0) {
    return "через " + seconds / 60 + " мин";
  }
  return "через " + seconds + " с";
}

// "30" → 30, "30s" / "30с" → 30, "5m" / "5м" → 300, "1h" / "1ч" → 3600; null when not a duration.
function parseDelay(text) {
  var match = /^(\d+)\s*(s|с|sec|сек|m|м|min|мин|h|ч)?$/i.exec(text);
  if (!match) {
    return null;
  }
  var value = parseInt(match[1], 10);
  var unit = (match[2] || "s").toLowerCase();
  if (unit === "m" || unit === "м" || unit === "min" || unit === "мин") {
    value *= 60;
  } else if (unit === "h" || unit === "ч") {
    value *= 3600;
  }
  return Math.min(value, MAX_DELAY);
}

// MARK: - Deleting

// Ids waiting for the next request, per chat, so a burst of messages costs one request.
var queue = {};
var flushTimer = null;
var retryAfter = 0;

// Ids already sent for deletion, so the hook and the poll don't delete one message twice.
var requested = {};

function enqueue(chatId, id) {
  var key = String(chatId);
  var mark = key + ":" + id;
  if (requested[mark]) {
    return;
  }
  requested[mark] = Date.now();
  if (!queue[key]) {
    queue[key] = [];
  }
  queue[key].push(id);
  if (flushTimer === null) {
    flushTimer = setTimeout(flush, Math.max(120, retryAfter - Date.now()));
  }
}

function flush() {
  flushTimer = null;
  var batch = queue;
  queue = {};
  Object.keys(batch).forEach(function (key) {
    deleteNow(key, batch[key]);
  });
}

// The client's internal id (bits 32–34 the namespace, the bits above them the id's high part) as a Bot API dialog
// id, which every build's sendRequest reads: positive for users, -id for basic groups, -100… for channels.
function dialogId(chatId) {
  var value = Number(chatId);
  var low = value % TWO32;
  var high = Math.floor(value / TWO32);
  var namespace = high % 8;
  var id = Math.floor(high / 8) * TWO32 + low;
  if (namespace === 1) {
    return -id;
  }
  if (namespace === 2) {
    return -(1000000000000 + id);
  }
  return id;
}

function deleteNow(chatId, ids) {
  var room = rooms()[chatId];
  var type = room ? room.type : "private";
  var request;
  if (type === "channel") {
    // Supergroups and channels: needs the right to delete others' messages.
    request = { _: "channels.deleteMessages", channel: dialogId(chatId), id: ids };
  } else {
    // Private chats and basic groups: ids are per account there, revoke deletes for everyone.
    request = { _: "messages.deleteMessages", revoke: true, id: ids };
  }
  AlkuGram.sendRequest(request, function (result, error) {
    if (!error) {
      return;
    }
    var text = error.text || String(error);
    var wait = /FLOOD_WAIT_(\d+)/.exec(text);
    if (wait) {
      retryAfter = Date.now() + (parseInt(wait[1], 10) + 1) * 1000;
      ids.forEach(function (id) {
        delete requested[chatId + ":" + id];
        enqueue(chatId, id);
      });
      return;
    }
    if (/MESSAGE_DELETE_FORBIDDEN|CHAT_ADMIN_REQUIRED|RIGHT_FORBIDDEN/.test(text)) {
      AlkuGram.toast("🗑 " + (room ? room.title : "Чат") + ": нет прав удалять чужие сообщения");
      return;
    }
    AlkuGram.log("delete-room: " + text);
  });
}

function schedule(chatId, id, delay) {
  if (!delay) {
    enqueue(chatId, id);
    return;
  }
  var at = Date.now() + delay * 1000;
  var list = pending();
  list.push({ chatId: String(chatId), ids: [id], at: at });
  savePending(list);
  setTimeout(sweep, delay * 1000 + 50);
}

// Deletes every pending entry whose time has come; also run at launch for those left from before.
function sweep() {
  var now = Date.now();
  var keep = [];
  pending().forEach(function (entry) {
    if (entry.at <= now) {
      entry.ids.forEach(function (id) { enqueue(entry.chatId, id); });
    } else {
      keep.push(entry);
    }
  });
  savePending(keep);
  if (keep.length > 0) {
    var next = Math.min.apply(null, keep.map(function (entry) { return entry.at; }));
    setTimeout(sweep, Math.max(1000, next - now + 50));
  }
}

// MARK: - Poll

function poll() {
  if (Date.now() < pollPausedUntil) {
    return;
  }
  var stored = rooms();
  Object.keys(stored).forEach(function (key) {
    var room = stored[key];
    var since = Math.floor((room.since || 0) / 1000);
    AlkuGram.sendRequest({ _: "messages.getHistory", peer: dialogId(key), offset_id: 0, offset_date: 0, add_offset: 0, limit: 20, max_id: 0, min_id: 0, hash: 0 }, function (result, error) {
      if (error) {
        var wait = /FLOOD_WAIT_(\d+)/.exec(error.text || String(error));
        if (wait) {
          pollPausedUntil = Date.now() + (parseInt(wait[1], 10) + 1) * 1000;
        }
        return;
      }
      if (!result || !Array.isArray(result.messages)) {
        return;
      }
      var now = Math.floor(Date.now() / 1000);
      result.messages.forEach(function (message) {
        if (message._ !== "message" || message.out || !message.id || message.date < since) {
          return;
        }
        if (message.date + (room.delay || 0) <= now) {
          enqueue(key, message.id);
        }
      });
    });
  });
  // Forget old marks: a message is gone a minute after its request.
  var cutoff = Date.now() - 10 * 60 * 1000;
  Object.keys(requested).forEach(function (mark) {
    if (requested[mark] < cutoff) {
      delete requested[mark];
    }
  });
}

var pollTimer = null;

function pollLoop() {
  pollTimer = null;
  if (Object.keys(rooms()).length === 0) {
    return;
  }
  poll();
  pollTimer = setTimeout(pollLoop, POLL_MS);
}

// Starts or stops the poll and the background keep-alive to match the rooms.
function syncRunning() {
  var active = Object.keys(rooms()).length > 0;
  if (active && pollTimer === null) {
    pollTimer = setTimeout(pollLoop, 500);
  }
  if (AlkuGram.keepAlive) {
    AlkuGram.keepAlive(active && AlkuGram.getSetting("background", true) !== false, { always: true });
  }
}

// MARK: - Hooks

AlkuGram.onIncoming(function (message) {
  if (message.outgoing) {
    return;
  }
  var room = rooms()[String(message.chatId)];
  if (!room) {
    return;
  }
  schedule(message.chatId, message.id, room.delay || 0);
});

AlkuGram.onOutgoing(function (text, chat) {
  var match = /^\/delete(?:@\w+)?(?:\s+(.*))?$/i.exec((text || "").trim());
  if (!match) {
    return text;
  }
  var argument = (match[1] || "").trim().toLowerCase();
  var key = String(chat.id);
  var stored = rooms();

  if (chat.type === "secret") {
    AlkuGram.toast("🗑 В секретных чатах не работает: там есть свой таймер удаления");
    return false;
  }

  if (argument === "off" || argument === "stop" || argument === "выкл" || (argument === "" && stored[key])) {
    if (stored[key]) {
      delete stored[key];
      saveRooms(stored);
      AlkuGram.toast("🗑 Комната выключена: " + chat.title);
    } else {
      AlkuGram.toast("🗑 Здесь комната не включена");
    }
    return false;
  }

  var delay = argument === "" ? 0 : parseDelay(argument);
  if (delay === null) {
    AlkuGram.toast("🗑 /delete, /delete 30, /delete 5m или /delete off");
    return false;
  }

  stored[key] = {
    title: chat.title || "Чат",
    type: chat.type,
    delay: delay,
    since: Date.now()
  };
  saveRooms(stored);
  var note = chat.type === "private" ? "" : " Нужны права удалять чужие сообщения.";
  AlkuGram.toast("🗑 Комната включена: входящие удаляются у обоих " + formatDelay(delay) + "." + note);
  return false;
});

// MARK: - Settings

AlkuGram.settings(function () {
  var stored = rooms();
  var keys = Object.keys(stored);
  var rows = [
    { type: "header", text: "Фон" },
    { type: "switch", key: "background", text: "Работать в фоне", default: true },
    { type: "divider", text: "Пока есть комната, AlkuGram не засыпает в фоне и удаляет сразу. Без этого удаление догонит при следующем открытии приложения." },
    { type: "header", text: "Комнаты" }
  ];
  if (keys.length === 0) {
    rows.push({ type: "divider", text: "Пока нет. Напишите /delete в чате, и входящие там будут удаляться у обоих. /delete 30 — через 30 секунд, /delete off — выключить." });
  } else {
    keys.forEach(function (key) {
      var room = stored[key];
      rows.push({
        type: "text",
        text: "🗑 " + room.title + " — " + formatDelay(room.delay),
        onClick: function () {
          AlkuGram.ui.confirm("Выключить комнату?", room.title + ": входящие больше не будут удаляться.").then(function (ok) {
            if (!ok) {
              return;
            }
            var current = rooms();
            delete current[key];
            saveRooms(current);
            AlkuGram.toast("🗑 Комната выключена: " + room.title);
            AlkuGram.ui.openSettings();
          });
        }
      });
    });
    rows.push({ type: "divider", text: "Нажмите на комнату, чтобы выключить её. Удаляются входящие, пришедшие после /delete: сразу, а пришедшие пока AlkuGram был закрыт — при следующем открытии." });
  }
  return rows;
});

sweep();
syncRunning();
