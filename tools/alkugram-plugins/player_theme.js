// @name Тема плеера
// @id player_theme
// @version 1.0
// @min_version 13.3
// @description Оформление музыкального плеера, кнопка «Нравится» и журнал прослушиваний — пример AlkuGram.player
// @author AlkuGram

var PRESETS = [
  { name: "Как в Telegram", style: null },
  { name: "Неон", style: { accent: "#FF2BD6", textColor: "#F6E9FF", background: "#2A0845", backgroundAlpha: 0.85, buttonStyle: "outline", coverRadius: 28 } },
  { name: "Закат", style: { accent: "#FF8A3D", background: "cover", backgroundAlpha: 0.9, buttonStyle: "filled", coverRadius: 20 } },
  { name: "Мята", style: { accent: "#2ED3A0", textColor: "#E9FFF7", background: "#0E3B33", backgroundAlpha: 0.8, buttonStyle: "default", coverRadius: 14 } },
  { name: "Минимализм", style: { accent: "#FFFFFF", background: "theme", buttonStyle: "minimal", coverRadius: 4 } }
];

function trackKey(track) {
  if (!track) { return null; }
  if (track.source === "plugin") { return "p:" + track.provider + ":" + track.id; }
  return "t:" + track.chat_id + ":" + track.message_id;
}

function liked() { return AlkuGram.storage.get("liked") || {}; }

function applyStyle() {
  var preset = PRESETS[AlkuGram.getSetting("preset", 1)] || PRESETS[0];
  if (preset.style) {
    AlkuGram.player.setStyle(preset.style);
  } else {
    AlkuGram.player.clearStyle();
  }
}

function updateLikeButton(track) {
  var key = trackKey(track);
  var isLiked = key !== null && !!liked()[key];
  AlkuGram.player.addButton("like", isLiked ? "♥ В избранном" : "♡ Нравится", function (current) {
    var k = trackKey(current);
    if (k === null) { return; }
    var all = liked();
    if (all[k]) {
      delete all[k];
      AlkuGram.toast("Убрано из избранного");
    } else {
      all[k] = { title: current.title || "", performer: current.performer || "", at: Date.now() };
      AlkuGram.toast("Добавлено в избранное");
    }
    AlkuGram.storage.set("liked", all);
    updateLikeButton(current);
  });
}

function setupButtons() {
  if (AlkuGram.getSetting("like_button", true)) {
    var now = AlkuGram.player.current();
    updateLikeButton(now ? now.track : null);
  } else {
    AlkuGram.player.removeButton("like");
  }
  if (AlkuGram.getSetting("skip_button", false)) {
    AlkuGram.player.addButton("skip30", "+30 с", function () {
      var now = AlkuGram.player.current();
      if (now) { AlkuGram.player.seek((now.position || 0) + 30); }
    });
  } else {
    AlkuGram.player.removeButton("skip30");
  }
}

AlkuGram.player.on(function (event, data) {
  if (event === "track") {
    if (AlkuGram.getSetting("like_button", true)) { updateLikeButton(data.track); }
    var history = AlkuGram.storage.get("history") || [];
    history.unshift({ title: data.track.title || "", performer: data.track.performer || "", at: Date.now() });
    AlkuGram.storage.set("history", history.slice(0, 50));
  }
  if (AlkuGram.getSetting("log_events", false)) {
    console.log("player " + event + ": " + (data.track ? data.track.title : "") + (event === "position" ? " " + Math.round(data.position) + "s" : ""));
  }
});

function describe(entries) {
  return entries.map(function (item) {
    return { type: "text", text: item.title || "Без названия", subtext: item.performer || "" };
  });
}

AlkuGram.settings(function () {
  var likedList = Object.keys(liked()).map(function (k) { return liked()[k]; }).sort(function (a, b) { return b.at - a.at; });
  return [
    { type: "header", text: "Оформление" },
    { type: "selector", key: "preset", text: "Тема", default: 1, items: PRESETS.map(function (p) { return p.name; }), onChange: applyStyle },
    { type: "divider" },
    { type: "header", text: "Кнопки в плеере" },
    { type: "switch", key: "like_button", text: "«Нравится»", default: true, onChange: setupButtons },
    { type: "switch", key: "skip_button", text: "«+30 с»", default: false, onChange: setupButtons },
    { type: "switch", key: "log_events", text: "Писать события в лог", default: false },
    { type: "divider" },
    { type: "text", text: "Избранное (" + likedList.length + ")", onClick: function () {
      AlkuGram.ui.openMenu("Избранное", likedList.length ? describe(likedList) : [{ type: "divider", text: "Пока пусто." }]);
    } },
    { type: "text", text: "Недавно играло", onClick: function () {
      var history = AlkuGram.storage.get("history") || [];
      AlkuGram.ui.openMenu("Недавно играло", history.length ? describe(history) : [{ type: "divider", text: "Пока пусто." }]);
    } },
    { type: "divider", text: "Выключите плагин — плеер вернётся к обычному виду." }
  ];
});

applyStyle();
setupButtons();
