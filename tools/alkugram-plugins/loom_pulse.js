// @name Пульс: статистика переписки
// @id loom-pulse
// @version 1.0
// @min_version 13.3
// @description Живая статистика ваших чатов на Loom: графики по дням и часам, доли чатов, ключевые слова с уведомлениями и тихими часами, карточка сообщения с шаблонами ответов. Всё считается и хранится только на устройстве.
// @author AlkuGram

// Pulse counts the messages this device sees from the moment the plugin is on: nothing is read from history and
// nothing leaves the phone. The screens are Loom documents; the plugin computes their state and keeps it live.

var DASHBOARD = String.raw`import ui

state tab = 0
state period = 1
state view = 0
state days = []
state inDays = []
state outDays = []
state hours = []
state inHours = []
state outHours = []
state range = [0.0, 1.0]
state hourRange = [0.0, 1.0]
state visible = ["in", "out"]
state chats = []
state pie = []
state todayIn = 0
state todayOut = 0
state total = 0
state busiest = "—"
state keywords = []
state nextKw = 1000
state query = ""
state matches = []
state notifyOn = true
state quietOn = true
state quietFrom = ["hours": 23, "minutes": 0]
state quietTo = ["hours": 8, "minutes": 0]
state accent = "#2481cc"
state selected = ""
state lastPie = ""
state empty = true
state live = false

func two(n) { return n < 10 ? "0\(n)" : "\(n)" }
func lastOf(l, n) { return count(l) > n ? slice(l, count(l) - n, count(l)) : l }
func spanDays() { return [7, 14, 30][period] }
func daySeries() {
    return [["id": "in", "name": "Входящие", "color": accent, "values": lastOf(inDays, spanDays())],
            ["id": "out", "name": "Исходящие", "color": "#FF9500", "darkColor": "#FF9F0A", "values": lastOf(outDays, spanDays())]]
}
func hourSeries() {
    return [["id": "in", "name": "Входящие", "color": accent, "values": inHours],
            ["id": "out", "name": "Исходящие", "color": "#FF9500", "darkColor": "#FF9F0A", "values": outHours]]
}

on chatAction(id) { emit("chat", selected, id) }

component Section(title, note = "") {
    VStack(spacing: 6, alignment: .leading) {
        Text(upper(title)).font(.caption).color(.secondary).padding(h: 16)
        VStack(spacing: 12, alignment: .leading) { content }.padding(14).fillWidth().background(.card).cornerRadius(12)
        if note != "" { Text(note).font(.caption).color(.secondary).padding(h: 16) }
    }.fillWidth()
}

component Tile(title, value, tint) {
    VStack(spacing: 4, alignment: .leading) {
        Text(value).font(.title2).color(tint)
        Text(title).font(.caption).color(.secondary)
    }.padding(12).fillWidth().background(.card).cornerRadius(12)
}

VStack(spacing: 0) {
    Segments(titles: ["Обзор", "Чаты", "Слова", "Настройки"], binding: $tab).fillWidth().padding(h: 16, v: 8).id("tabs")
    if tab == 0 {
        ScrollView {
            VStack(spacing: 20, alignment: .leading) {
                if empty {
                    VStack(spacing: 10, alignment: .leading) {
                        HStack(spacing: 10) { Image("waveform.path.ecg").color(accent); Text("Пульс только начал считать").font(.headline) }
                        Text("Статистика собирается из сообщений, которые приходят и уходят, пока плагин включён. История не читается, данные не покидают телефон.").font(.footnote).color(.secondary)
                        Button("Показать на примере") { emit("sample") }.id("sample")
                    }.padding(14).fillWidth().background(.card).cornerRadius(12)
                }
                HStack(spacing: 10) {
                    Tile(title: "входящих сегодня", value: "\(todayIn)", tint: accent)
                    Tile(title: "исходящих сегодня", value: "\(todayOut)", tint: "#FF9500")
                    Tile(title: "сообщений всего", value: "\(total)", tint: .text)
                }
                Section(title: "Активность", note: view == 0 ? "Тяните окно под графиком, чтобы выбрать дни; нажмите на легенду, чтобы скрыть линию" : "Самый оживлённый час: \(busiest)") {
                    Segments(titles: ["По дням", "По часам"], binding: $view, compact: true).fillWidth().id("view")
                    if view == 0 {
                        Chart(type: "area", series: daySeries(), x: lastOf(days, spanDays()), range: $range, visible: $visible, xFormat: .day, title: "Сообщения за \(spanDays()) дней").id("chart-days")
                        ChartPreview(type: "area", series: daySeries(), x: lastOf(days, spanDays()), range: $range, visible: $visible).id("preview")
                    } else {
                        Chart(type: "stackedBars", series: hourSeries(), x: hours, range: $hourRange, visible: $visible, xFormat: .hour, title: "По часам суток").id("chart-hours")
                    }
                    ChartLegend(series: daySeries(), visible: $visible).id("legend")
                }
                if live {
                    HStack(spacing: 8) { Spinner().frame(width: 14, height: 14); Text("Обновляется вживую").font(.caption).color(.secondary) }.padding(h: 16)
                }
                Spacer().frame(height: 24)
            }.padding(16)
        }.grow()
    }
    if tab == 1 {
        ScrollView {
            VStack(spacing: 20, alignment: .leading) {
                Section(title: "Доля чатов", note: "Нажмите на сектор, чтобы увидеть чат") {
                    PieChart(pie, text: lastPie == "" ? "\(total)" : lastPie).onChange { lastPie = newValue }.id("pie")
                }
                Section(title: "Все чаты · \(count(chats))", note: "Нажмите на чат — меню действий") {
                    if count(chats) == 0 { Text("Пока пусто").color(.secondary) }
                    for c in slice(chats, 0, 100) key c.id {
                        VStack(spacing: 6, alignment: .leading) {
                            HStack(spacing: 10) {
                                Text(c.title).grow()
                                Text("\(c.n)").font(.callout).color(.secondary)
                            }
                            Progress(value: c.n, maxValue: c.max).frame(height: 4).tint(accent)
                        }.padding(v: 4).fillWidth().onTap {
                            selected = c.id
                            ui.menu("chatAction", [["id": "copy", "title": "Скопировать название"], ["id": "forget", "title": "Не считать этот чат", "destructive": true]], c.title)
                        }.id("chat-\(c.id)")
                    }
                }
                Spacer().frame(height: 24)
            }.padding(16)
        }.grow().id("chats-scroll")
    }
    if tab == 2 {
        ScrollView {
            VStack(spacing: 20, alignment: .leading) {
                Section(title: "Ключевые слова", note: "Входящее сообщение с таким словом попадёт в список ниже и, если включено, придёт уведомлением") {
                    TokenField("Добавить слово…", text: $query, tokens: keywords).onTap {
                        if trim(query) != "" {
                            keywords = keywords + [["id": nextKw, "title": trim(query)]]
                            nextKw += 1
                            query = ""
                            emit("keywords", keywords)
                        }
                    }.onRemove { keywords = filter(keywords, k => k.id != id); emit("keywords", keywords) }.fillWidth().id("keywords")
                    HStack(spacing: 12) {
                        Image("bell.badge").color(accent)
                        Text("Уведомлять").grow()
                        Toggle(isOn: $notifyOn).onChange { emit("pref", "notifyOn", newValue) }.id("notify")
                    }
                }
                Section(title: "Совпадения · \(count(matches))") {
                    if count(matches) == 0 { Text("Совпадений ещё не было").color(.secondary) }
                    for m in slice(matches, 0, 50) key m.k {
                        VStack(spacing: 3, alignment: .leading) {
                            HStack(spacing: 6) { Text(m.word).font(.headline).color(accent); Spacer(); Text(m.time).font(.caption).color(.secondary) }
                            Text(m.text).font(.footnote)
                            Text(m.chat).font(.caption).color(.secondary)
                        }.padding(v: 4).fillWidth()
                    }
                    if count(matches) > 0 {
                        Button("Очистить") { if await ui.confirm("Очистить совпадения?") { emit("clearMatches") } }.id("clear-matches")
                    }
                }
                Spacer().frame(height: 24)
            }.padding(16)
        }.grow()
    }
    if tab == 3 {
        ScrollView {
            VStack(spacing: 20, alignment: .leading) {
                Section(title: "Тихие часы", note: "В это время уведомления о ключевых словах не приходят, совпадения всё равно сохраняются") {
                    HStack(spacing: 12) { Text("Включены").grow(); Toggle(isOn: $quietOn).onChange { emit("pref", "quietOn", newValue) }.id("quiet") }
                    HStack(spacing: 12) { Text("С").grow(); TimePicker(time: quietFrom).onChange { quietFrom = newValue; emit("pref", "quietFrom", newValue) }.accessibilityLabel("Начало тихих часов").id("quiet-from") }
                    HStack(spacing: 12) { Text("До").grow(); TimePicker(time: quietTo).onChange { quietTo = newValue; emit("pref", "quietTo", newValue) }.accessibilityLabel("Конец тихих часов").id("quiet-to") }
                    Text(quietOn ? "Тишина с \(two(quietFrom.hours)):\(two(quietFrom.minutes)) до \(two(quietTo.hours)):\(two(quietTo.minutes))" : "Уведомления в любое время").font(.footnote).color(.secondary)
                }
                Section(title: "Период графика") {
                    StepSlider(value: period, steps: ["7 дней", "14 дней", "30 дней"]).onChange { period = newValue; range = [0.0, 1.0]; emit("pref", "period", newValue) }.id("period")
                }
                Section(title: "Цвет", note: "Цвет входящих на графиках и акцентов") {
                    ColorPicker(color: accent).onChange { accent = newValue; emit("pref", "accent", newValue) }.id("accent")
                    HStack(spacing: 10) { Rect().fill(accent).frame(width: 28, height: 28).cornerRadius(8); Text(accent).font(.callout) }
                }
                Section(title: "Данные") {
                    Button("Сбросить статистику") {
                        if await ui.confirm("Сбросить статистику?", "Счётчики по дням, часам и чатам удалятся. Слова и настройки останутся.", "Сбросить", true) { emit("reset") }
                    }.color(.red).id("reset")
                }
                Spacer().frame(height: 24)
            }.padding(16)
        }.grow()
    }
}.background(.groupedBackground)
`;

// A card for one message, opened from its menu.
var CARD = String.raw`import ui

state text = ""
state words = 0
state chars = 0
state reading = ""
state chatTitle = ""
state chatN = 0
state share = 0
state rank = 0
state hours = []
state chatHours = []
state visible = ["c"]
state range = [0.0, 1.0]
state accent = "#2481cc"
state templates = []

on template(t) { emit("insert", t) }

component Stat(title, value) {
    VStack(spacing: 2) { Text(value).font(.headline); Text(title).font(.caption).color(.secondary) }.fillWidth()
}

ScrollView {
    VStack(spacing: 16, alignment: .leading) {
        VStack(spacing: 12, alignment: .leading) {
            Text(text)
            Divider()
            HStack(spacing: 0) { Stat(title: "слов", value: "\(words)"); Stat(title: "символов", value: "\(chars)"); Stat(title: "чтение", value: reading) }
        }.padding(14).fillWidth().background(.card).cornerRadius(12)
        VStack(spacing: 10, alignment: .leading) {
            Text(chatTitle).font(.headline)
            Text(chatN == 0 ? "Пульс ещё не видел сообщений этого чата" : "\(chatN) сообщ. · \(share)% всей переписки · место \(rank)").font(.footnote).color(.secondary)
            if chatN > 0 {
                Chart(type: "bars", series: [["id": "c", "name": "Сообщения", "color": accent, "values": chatHours]], x: hours, range: $range, visible: $visible, xFormat: .hour, title: "Когда пишут в этот чат").id("chat-hours")
            }
        }.padding(14).fillWidth().background(.card).cornerRadius(12)
        HStack(spacing: 10) {
            Button("Ответ-шаблон") { ui.menu("template", templates, "Вставить в поле ввода") }.color(.accent).frame(maxWidth: .infinity).padding(12).background(.card).cornerRadius(10).id("templates")
            Button("Копировать") { emit("copy") }.color(.accent).frame(maxWidth: .infinity).padding(12).background(.card).cornerRadius(10).id("copy")
        }
    }.padding(16)
}.background(.groupedBackground)
`;

var TEMPLATES = ["Спасибо!", "Сейчас не могу, отвечу позже", "Договорились 👍", "Можно подробнее?", "Перезвоню через 10 минут"];
var PALETTE = ["#3497ED", "#4BD964", "#FAC737", "#AF52DE", "#FF6B6B", "#8E8E93"];
var DAY_COUNT = 30;

// MARK: data

function load(key, fallback) {
  var raw = AlkuGram.storage.get(key);
  if (typeof raw !== "string") { return fallback; }
  try { return JSON.parse(raw); } catch (e) { return fallback; }
}

var data = load("data", null) || emptyData();
var prefs = load("prefs", {});
var keywords = load("keywords", []);
var matches = load("matches", []);

function emptyData() { return { days: {}, inHours: zeros(), outHours: zeros(), chats: {}, ignored: {} }; }
function zeros() { var a = []; for (var i = 0; i < 24; i++) { a.push(0); } return a; }
function pref(key, fallback) { return prefs[key] === undefined ? fallback : prefs[key]; }

var saveTimer = null;
function save() {
  if (saveTimer !== null) { return; }
  saveTimer = setTimeout(function () {
    saveTimer = null;
    AlkuGram.storage.set("data", JSON.stringify(data));
    AlkuGram.storage.set("matches", JSON.stringify(matches));
  }, 1500);
}

function dayKey(d) { return d.getFullYear() + "-" + (d.getMonth() + 1) + "-" + d.getDate(); }
function midnight(d) { var m = new Date(d.getTime()); m.setHours(0, 0, 0, 0); return m; }

function count(chatId, title, outgoing, date) {
  if (data.ignored[chatId]) { return; }
  var d = date ? new Date(date * 1000) : new Date();
  var key = dayKey(d);
  var day = data.days[key] || [0, 0];
  day[outgoing ? 1 : 0] += 1;
  data.days[key] = day;
  (outgoing ? data.outHours : data.inHours)[d.getHours()] += 1;
  var chat = data.chats[chatId] || { t: title || "Чат", n: 0, h: zeros() };
  if (title) { chat.t = title; }
  chat.n += 1;
  chat.h[d.getHours()] += 1;
  data.chats[chatId] = chat;
  save();
  refresh();
}

function sortedChats() {
  var list = [];
  for (var id in data.chats) { list.push({ id: id, title: data.chats[id].t, n: data.chats[id].n }); }
  list.sort(function (a, b) { return b.n - a.n; });
  return list;
}

// The pie shows the tapped chat's name inside its hole, which fits about a dozen characters.
function short(title) {
  var t = String(title).replace(/\s*\(пример\)$/, "");
  return t.length > 12 ? t.slice(0, 11) + "…" : t;
}

function two(n) { return n < 10 ? "0" + n : "" + n; }

// The dashboard's state, computed from the counters.
function dashboardState() {
  var now = new Date();
  var today = midnight(now);
  var days = [], inDays = [], outDays = [];
  for (var i = DAY_COUNT - 1; i >= 0; i--) {
    var d = new Date(today.getTime() - i * 86400000);
    var c = data.days[dayKey(d)] || [0, 0];
    days.push(Math.round(d.getTime() / 1000)); inDays.push(c[0]); outDays.push(c[1]);
  }
  var hours = [];
  for (var h = 0; h < 24; h++) { hours.push(Math.round(today.getTime() / 1000) + h * 3600); }
  var chats = sortedChats();
  var total = 0;
  chats.forEach(function (c) { total += c.n; });
  var top = chats.length ? chats[0].n : 1;
  var pie = chats.slice(0, 5).map(function (c, i) { return { id: short(c.title), count: c.n, color: PALETTE[i] }; });
  var rest = 0;
  chats.slice(5).forEach(function (c) { rest += c.n; });
  if (rest > 0) { pie.push({ id: "Остальные", count: rest, color: PALETTE[5] }); }
  var busiest = 0;
  for (var b = 1; b < 24; b++) { if (data.inHours[b] + data.outHours[b] > data.inHours[busiest] + data.outHours[busiest]) { busiest = b; } }
  var todayCounts = data.days[dayKey(now)] || [0, 0];
  return {
    days: days, inDays: inDays, outDays: outDays, hours: hours, inHours: data.inHours, outHours: data.outHours,
    chats: chats.map(function (c) { return { id: c.id, title: c.title, n: c.n, max: top }; }),
    pie: pie, todayIn: todayCounts[0], todayOut: todayCounts[1], total: total,
    busiest: total > 0 ? two(busiest) + ":00–" + two((busiest + 1) % 24) + ":00" : "—",
    empty: total === 0, keywords: keywords, nextKw: nextKeywordId(), matches: matches,
    notifyOn: pref("notifyOn", true), quietOn: pref("quietOn", true),
    quietFrom: pref("quietFrom", { hours: 23, minutes: 0 }), quietTo: pref("quietTo", { hours: 8, minutes: 0 }),
    accent: pref("accent", "#2481cc"), period: pref("period", 1)
  };
}

function nextKeywordId() {
  var max = 999;
  keywords.forEach(function (k) { if (k.id > max) { max = k.id; } });
  return max + 1;
}

// Open dashboards get the new counters at most once a second.
var dashboards = [];
var refreshTimer = null;
function refresh() {
  if (!dashboards.length || refreshTimer !== null) { return; }
  refreshTimer = setTimeout(function () {
    refreshTimer = null;
    var state = dashboardState();
    var keys = ["days", "inDays", "outDays", "hours", "inHours", "outHours", "chats", "pie", "todayIn", "todayOut", "total", "busiest", "empty", "matches"];
    dashboards.forEach(function (screen) { keys.forEach(function (k) { screen.set(k, state[k]); }); });
  }, 1000);
}

// MARK: keywords and quiet hours

function minutesOf(t) { return (t.hours || 0) * 60 + (t.minutes || 0); }
function isQuiet(d) {
  if (!pref("quietOn", true)) { return false; }
  var from = minutesOf(pref("quietFrom", { hours: 23, minutes: 0 })), to = minutesOf(pref("quietTo", { hours: 8, minutes: 0 }));
  var now = d.getHours() * 60 + d.getMinutes();
  return from <= to ? (now >= from && now < to) : (now >= from || now < to);
}

function checkKeywords(message) {
  if (!keywords.length || !message.text) { return; }
  var lower = message.text.toLowerCase();
  for (var i = 0; i < keywords.length; i++) {
    var word = String(keywords[i].title);
    if (lower.indexOf(word.toLowerCase()) < 0) { continue; }
    var d = new Date();
    var text = message.text.length > 140 ? message.text.slice(0, 140) + "…" : message.text;
    var chat = (message.fromName && message.fromName !== message.chatTitle ? message.fromName + " · " : "") + (message.chatTitle || "");
    matches.unshift({ k: String(d.getTime()) + "-" + i, word: word, text: text, chat: chat, time: two(d.getHours()) + ":" + two(d.getMinutes()) });
    matches = matches.slice(0, 50);
    save();
    if (pref("notifyOn", true) && !isQuiet(d)) { AlkuGram.notify("Пульс: «" + word + "»", chat + "\n" + text); }
    return;
  }
}

// MARK: hooks

AlkuGram.onIncoming(function (message) {
  if (message.outgoing) { return; }
  count(String(message.chatId), message.chatTitle, false, message.date);
  checkKeywords(message);
});

AlkuGram.onOutgoing(function (text, chat) {
  if (chat && chat.id !== undefined) { count(String(chat.id), chat.title, true, null); }
  return text;
});

// MARK: events

function handle(name, args) {
  if (name === "pref") {
    prefs[args[0]] = args[1];
    AlkuGram.storage.set("prefs", JSON.stringify(prefs));
    if (args[0] === "accent" || args[0] === "period") { dashboards.forEach(function (s) { s.set(args[0], args[1]); }); }
  } else if (name === "keywords") {
    keywords = (args[0] || []).map(function (k) { return { id: k.id, title: String(k.title) }; });
    AlkuGram.storage.set("keywords", JSON.stringify(keywords));
  } else if (name === "clearMatches") {
    matches = [];
    save();
    dashboards.forEach(function (s) { s.set("matches", []); });
  } else if (name === "reset") {
    var ignored = data.ignored;
    data = emptyData();
    data.ignored = ignored;
    save();
    refreshNow();
    AlkuGram.toast("Статистика сброшена");
  } else if (name === "sample") {
    fillSample();
    refreshNow();
  } else if (name === "chat") {
    var chat = data.chats[args[0]];
    if (!chat) { return; }
    if (args[1] === "copy") { AlkuGram.copy(chat.t); AlkuGram.toast("Скопировано: " + chat.t); }
    if (args[1] === "forget") {
      data.ignored[args[0]] = true;
      delete data.chats[args[0]];
      save();
      refreshNow();
      AlkuGram.toast("«" + chat.t + "» больше не считается");
    }
  }
}

function refreshNow() {
  var state = dashboardState();
  dashboards.forEach(function (s) { for (var k in state) { s.set(k, state[k]); } });
}

// Example counters, so the screens can be seen before real traffic arrives. Marked as examples in the chat names.
function fillSample() {
  var names = ["Семья (пример)", "Работа (пример)", "Друзья (пример)", "Канал новостей (пример)", "Спорт (пример)", "Соседи (пример)", "Книжный клуб (пример)"];
  var weights = [9, 7, 5, 4, 2, 1.5, 1];
  var seed = 7;
  function rnd() { seed = (seed * 16807) % 2147483647; return seed / 2147483647; }
  var today = midnight(new Date());
  var curve = [1, 0.5, 0.3, 0.2, 0.2, 0.4, 1, 2.5, 4, 5, 5.5, 6, 7, 6, 5.5, 5, 5.5, 6, 7, 8, 8.5, 7, 4.5, 2.5];
  var curveSum = curve.reduce(function (a, b) { return a + b; }, 0);
  var weightSum = weights.reduce(function (a, b) { return a + b; }, 0);
  for (var day = DAY_COUNT - 1; day >= 0; day--) {
    var base = new Date(today.getTime() - day * 86400000);
    var weekend = base.getDay() === 0 || base.getDay() === 6;
    var perDay = Math.round((weekend ? 30 : 55) + rnd() * 25 + (DAY_COUNT - day) * 0.8);
    for (var m = 0; m < perDay; m++) {
      var r = rnd() * curveSum, h = 0, acc = 0;
      for (h = 0; h < 24; h++) { acc += curve[h]; if (acc >= r) { break; } }
      h = Math.min(h, 23);
      var w = rnd() * weightSum, ci = 0, cw = 0;
      for (ci = 0; ci < names.length; ci++) { cw += weights[ci]; if (cw >= w) { break; } }
      ci = Math.min(ci, names.length - 1);
      var d = new Date(base.getTime() + h * 3600000 + Math.floor(rnd() * 3600000));
      if (d.getTime() > Date.now()) { continue; }
      var id = "sample-" + ci;
      if (data.ignored[id]) { continue; }
      var key = dayKey(d), out = rnd() < 0.35;
      var c = data.days[key] || [0, 0];
      c[out ? 1 : 0] += 1;
      data.days[key] = c;
      (out ? data.outHours : data.inHours)[d.getHours()] += 1;
      var chat = data.chats[id] || { t: names[ci], n: 0, h: zeros() };
      chat.n += 1; chat.h[d.getHours()] += 1;
      data.chats[id] = chat;
    }
  }
  save();
}

// MARK: screens

function openDashboard() {
  var screen = AlkuGram.ui.openLoom(DASHBOARD, {
    title: "Пульс",
    state: function () { var s = dashboardState(); s.live = true; return s; },
    onEvent: function (name, args) { handle(name, args); },
    onClose: function () { dashboards = dashboards.filter(function (s) { return s !== screen; }); }
  });
  dashboards.push(screen);
}

AlkuGram.settingsLoom(DASHBOARD, {
  state: dashboardState,
  onEvent: function (name, args) { handle(name, args); }
});

AlkuGram.addMessageAction("Пульс: открыть статистику", function () { openDashboard(); });

AlkuGram.addMessageAction("Пульс: карточка сообщения", function (message) {
  var text = message.text || "";
  var words = text.trim() ? text.trim().split(/\s+/).length : 0;
  var seconds = Math.max(1, Math.round(words / 3.3));
  var chats = sortedChats();
  var id = String(message.chatId);
  var chat = data.chats[id];
  var total = 0;
  chats.forEach(function (c) { total += c.n; });
  var rank = 0;
  chats.forEach(function (c, i) { if (c.id === id) { rank = i + 1; } });
  var today = midnight(new Date());
  var hours = [];
  for (var h = 0; h < 24; h++) { hours.push(Math.round(today.getTime() / 1000) + h * 3600); }
  AlkuGram.ui.openLoom(CARD, {
    title: "Сообщение",
    state: {
      text: text || "(без текста)", words: words, chars: text.length,
      reading: seconds < 60 ? seconds + " с" : Math.round(seconds / 60) + " мин",
      chatTitle: message.chatTitle || "Чат", chatN: chat ? chat.n : 0,
      share: chat && total ? Math.round(chat.n * 100 / total) : 0, rank: rank,
      hours: hours, chatHours: chat ? chat.h : zeros(), accent: pref("accent", "#2481cc"), templates: TEMPLATES
    },
    onEvent: function (name, args, screen) {
      if (name === "insert") { AlkuGram.setInputText(String(args[0])); screen.close(); }
      if (name === "copy") { AlkuGram.copy(text); AlkuGram.toast("Текст скопирован"); }
    }
  });
});
