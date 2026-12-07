// @name NewYear Interface
// @id atmospheric-snow
// @version 2.0.0-loom
// @min_version 13.3
// @description Новогодний снег, гирлянды и морозная обводка для панели, кнопок, поля ввода, вкладок и профиля. Настройки — экран на Loom с живым превью
// @author @alkury

// iOS-версия NewYear Interface на движке Loom. Снег и украшения рисует само приложение (модуль AlkuGramFestive),
// плагин только включает оформление и передаёт настройки (AlkuGram.ui.setFestive). Экран настроек — документ Loom:
// переключатели, выбор вариантов и превью, которое сразу показывает плотность, скорость, ветер, цвет и гирлянду.
// Ключи настроек — как в Python-версии (atmospheric_snow_ios.plugin).
// Приложение само экономит батарею: снег идёт 30 кадров в секунду, при энергосбережении и нагреве — реже и
// вдвое меньше снежинок, а при сильном нагреве и в фоне останавливается.

// (ключ плагина, ключ AlkuGram.ui.setFestive, значение по умолчанию)
var KEYS = [
  ["snow_enabled", "snow_enabled", true],
  ["snow_area", "snow_area", 0],
  ["navbar_festive_enabled", "navbar_enabled", true],
  ["glass_pills_enabled", "glass_pills_enabled", true],
  ["profile_festive_enabled", "profile_enabled", true],
  ["navbar_style", "decor_style", 0],
  ["navbar_garland_palette", "garland_palette", 0],
  ["navbar_active_glow", "active_glow", true],
  ["snow_density", "density", 1],
  ["snow_speed", "speed", 1],
  ["snow_wind", "wind", 1],
  ["snow_style", "snow_style", 2],
  ["snow_size", "snow_size", 0],
  ["snow_opacity", "snow_opacity", 4],
  ["snow_color", "snow_color", 0]
];

function current() {
  var state = {};
  KEYS.forEach(function (k) {
    var value = AlkuGram.getSetting(k[0], k[2]);
    if (typeof k[2] === "boolean") {
      value = !!value;
    } else {
      value = parseInt(value, 10);
      if (isNaN(value)) { value = k[2]; }
    }
    state[k[0]] = value;
  });
  return state;
}

function apply() {
  var state = current();
  var values = {};
  KEYS.forEach(function (k) { values[k[1]] = state[k[0]]; });
  AlkuGram.ui.setFestive(values);
}

var SETTINGS = [
  'state snow_enabled = true',
  'state snow_area = 0',
  'state navbar_festive_enabled = true',
  'state glass_pills_enabled = true',
  'state profile_festive_enabled = true',
  'state navbar_style = 0',
  'state navbar_garland_palette = 0',
  'state navbar_active_glow = true',
  'state snow_density = 1',
  'state snow_speed = 1',
  'state snow_wind = 1',
  'state snow_style = 2',
  'state snow_size = 0',
  'state snow_opacity = 4',
  'state snow_color = 0',
  '',
  'let palettes = [',
  '    ["#ff4d4d", "#ffd23f", "#3ddc84", "#4dabff", "#ff7ad9", "#ff4d4d", "#ffd23f", "#3ddc84", "#4dabff", "#ff7ad9", "#ff4d4d", "#ffd23f"],',
  '    ["#ffd36b", "#ffb347", "#ffe9a8", "#ff9f43", "#ffd36b", "#ffb347", "#ffe9a8", "#ff9f43", "#ffd36b", "#ffb347", "#ffe9a8", "#ff9f43"],',
  '    ["#7ee8ff", "#a78bfa", "#5eead4", "#93c5fd", "#7ee8ff", "#a78bfa", "#5eead4", "#93c5fd", "#7ee8ff", "#a78bfa", "#5eead4", "#93c5fd"]',
  ']',
  'let flakeColors = ["#ffffff", "#ffffff", "#a8dcff", "#ffe2b0"]',
  '',
  '// iOS 27 grouped list: sentence-case header, card with the system\'s large radius, footnote under it.',
  'component Group(title = "", note = "") {',
  '    VStack(spacing: 8, alignment: .leading) {',
  '        if title != "" { Text(title).font(size: 15, weight: .semibold).color(.secondary).padding(h: 20) }',
  '        VStack(spacing: 0, alignment: .leading) { content }.fillWidth().background(.card).cornerRadius(26)',
  '        if note != "" { Text(note).font(.footnote).color(.secondary).padding(h: 20) }',
  '    }.fillWidth()',
  '}',
  '',
  '// The settings icon: a white symbol on a coloured rounded tile.',
  'component Icon(name, tint) {',
  '    ZStack { Image(name).color(.white).frame(width: 17, height: 17) }.frame(width: 30, height: 30).background(tint).cornerRadius(8)',
  '}',
  '',
  '// Separators start at the text, as in the system lists.',
  'component Separator() {',
  '    HStack(spacing: 0) { Spacer().frame(width: 60); VStack(spacing: 0) { Divider() }.grow() }.fillWidth()',
  '}',
  '',
  'component Row(icon, tint, title, note = "") {',
  '    HStack(spacing: 14) {',
  '        Icon(name: icon, tint: tint)',
  '        VStack(spacing: 2, alignment: .leading) {',
  '            Text(title)',
  '            if note != "" { Text(note).font(.footnote).color(.secondary) }',
  '        }.grow()',
  '        content',
  '    }.padding(h: 16, v: 11).fillWidth()',
  '}',
  '',
  '// Variants with a check mark; the plugin stores the choice and pushes it back into the state.',
  'component Choices(key, titles, selected) {',
  '    for it in slice(titles, 0, 8) key it.i {',
  '        if it.i > 0 { Separator() }',
  '        Row(icon: it.icon, tint: it.c, title: it.t) {',
  '            if it.i == selected { Image("checkmark").color(.accent).frame(width: 17, height: 17) }',
  '        }.onTap { emit("setting", key, it.i) }.id("\\(key)-\\(it.i)")',
  '    }',
  '}',
  '',
  'component Picker(icon, tint, title) {',
  '    VStack(spacing: 10, alignment: .leading) {',
  '        HStack(spacing: 14) { Icon(name: icon, tint: tint); Text(title).grow() }',
  '        content',
  '    }.padding(h: 16, v: 12).fillWidth()',
  '}',
  '',
  'ScrollView {',
  '    VStack(spacing: 26, alignment: .leading) {',
  '        // Live preview: the snow uses the chosen density, speed, wind, size, opacity and colour.',
  '        VStack(spacing: 8, alignment: .leading) {',
  '            ZStack {',
  '                Rect().fill("#0f2238").fillWidth().fillHeight()',
  '                VStack(spacing: 10) {',
  '                    HStack(spacing: 9) {',
  '                        for c in palettes[navbar_garland_palette] key c {',
  '                            Circle().fill(c).frame(width: 9, height: 9).opacity(navbar_festive_enabled ? 1 : 0.15)',
  '                        }',
  '                    }',
  '                    Text("С Новым годом!").font(size: 28, weight: .bold).color(.white)',
  '                    Text(snow_enabled ? "Так будет выглядеть снег" : "Снег выключен").font(.footnote).color("#9fb4cc")',
  '                }',
  '                if snow_enabled {',
  '                    Rect().hitThrough().particles(birthRate: 3 + snow_density * 5, lifetime: 12, velocity: 22 + snow_speed * 22,',
  '                        velocityRange: 12, direction: 90 - (snow_wind - 1) * 14 - snow_wind * 4, emissionRange: 18 + snow_wind * 12,',
  '                        scale: 0.16 + snow_size * 0.07, scaleRange: 0.08, spinRange: snow_style == 0 ? 0 : 2,',
  '                        image: snow_style == 0 ? "circle.fill" : "snowflake", color: flakeColors[snow_color],',
  '                        alpha: 0.25 + snow_opacity * 0.19, x: 0.5, y: 0, shape: "line")',
  '                }',
  '            }.frame(height: 190).fillWidth().cornerRadius(26).clip().id("preview")',
  '            Text("Новогоднее оформление AlkuGram: снег, гирлянды и иней на панели, кнопках, поле ввода, подсказках и в профиле.")',
  '                .font(.footnote).color(.secondary).padding(h: 20)',
  '        }',
  '',
  '        Group {',
  '            Row(icon: "snowflake", tint: "#0a84ff", title: "Снег", note: "Падает поверх интерфейса") {',
  '                Toggle(isOn: $snow_enabled).onChange { emit("setting", "snow_enabled", newValue) }.id("snow")',
  '            }',
  '        }',
  '        if snow_enabled {',
  '            Group(title: "Где показывать") {',
  '                Choices(key: "snow_area", titles: [',
  '                    ["i": 0, "t": "Везде", "icon": "iphone", "c": "#8e8e93"],',
  '                    ["i": 1, "t": "Только в чатах", "icon": "bubble.left.fill", "c": "#34c759"],',
  '                    ["i": 2, "t": "Список чатов и чаты", "icon": "list.bullet", "c": "#5e5ce6"]',
  '                ], selected: snow_area)',
  '            }',
  '        }',
  '',
  '        Group(title: "Оформление", note: "Гирлянда и иней есть и на многострочном поле ввода, и в списке подсказок, и на карточках нового профиля") {',
  '            Row(icon: "dock.rectangle", tint: "#34c759", title: "Нижняя панель", note: "Сугробы, гирлянда и свечение") {',
  '                Toggle(isOn: $navbar_festive_enabled).onChange { emit("setting", "navbar_festive_enabled", newValue) }.id("navbar")',
  '            }',
  '            Separator()',
  '            Row(icon: "capsule.fill", tint: "#ff9500", title: "Кнопки и поле ввода", note: "Кнопки, ввод, папки и вкладки") {',
  '                Toggle(isOn: $glass_pills_enabled).onChange { emit("setting", "glass_pills_enabled", newValue) }.id("pills")',
  '            }',
  '            Separator()',
  '            Row(icon: "person.crop.circle.fill", tint: "#af52de", title: "Профиль", note: "Аватар, карточки, музыка и баланс") {',
  '                Toggle(isOn: $profile_festive_enabled).onChange { emit("setting", "profile_festive_enabled", newValue) }.id("profile")',
  '            }',
  '            Separator()',
  '            Row(icon: "sparkles", tint: "#ffcc00", title: "Морозные искры", note: "Мерцают на кнопках") {',
  '                Toggle(isOn: $navbar_active_glow).onChange { emit("setting", "navbar_active_glow", newValue) }.id("glow")',
  '            }',
  '        }',
  '        Group(title: "Стиль") {',
  '            Choices(key: "navbar_style", titles: [',
  '                ["i": 0, "t": "Снежная шапка и гирлянда", "icon": "cloud.snow.fill", "c": "#0a84ff"],',
  '                ["i": 1, "t": "Морозная: лёд и сосульки", "icon": "snowflake", "c": "#32ade6"],',
  '                ["i": 2, "t": "Тёплая гирлянда", "icon": "lightbulb.fill", "c": "#ff9500"],',
  '                ["i": 3, "t": "Северное сияние и искры", "icon": "sparkles", "c": "#5e5ce6"]',
  '            ], selected: navbar_style)',
  '        }',
  '        Group(title: "Цвета гирлянды") {',
  '            Choices(key: "navbar_garland_palette", titles: [',
  '                ["i": 0, "t": "Новогоднее ассорти", "icon": "paintpalette.fill", "c": "#ff3b30"],',
  '                ["i": 1, "t": "Тёплое золото", "icon": "sun.max.fill", "c": "#ff9f0a"],',
  '                ["i": 2, "t": "Ледяной неон", "icon": "drop.fill", "c": "#30b0c7"]',
  '            ], selected: navbar_garland_palette)',
  '        }',
  '',
  '        if snow_enabled {',
  '            Group(title: "Снегопад") {',
  '                Picker(icon: "cloud.snow.fill", tint: "#0a84ff", title: "Плотность") {',
  '                    Segments(titles: ["Лёгкий", "Средний", "Сильный"], selected: snow_density).onChange { emit("setting", "snow_density", newValue) }.fillWidth().id("density")',
  '                }',
  '                Separator()',
  '                Picker(icon: "arrow.down", tint: "#34c759", title: "Скорость") {',
  '                    Segments(titles: ["Медленно", "Обычно", "Быстро"], selected: snow_speed).onChange { emit("setting", "snow_speed", newValue) }.fillWidth().id("speed")',
  '                }',
  '                Separator()',
  '                Picker(icon: "wind", tint: "#8e8e93", title: "Ветер") {',
  '                    Segments(titles: ["Штиль", "Бриз", "Метель"], selected: snow_wind).onChange { emit("setting", "snow_wind", newValue) }.fillWidth().id("wind")',
  '                }',
  '            }',
  '            Group(title: "Снежинки") {',
  '                Picker(icon: "snowflake", tint: "#32ade6", title: "Вид") {',
  '                    Segments(titles: ["Боке", "Снежинки", "Смешанный"], selected: snow_style).onChange { emit("setting", "snow_style", newValue) }.fillWidth().id("style")',
  '                }',
  '                Separator()',
  '                Picker(icon: "textformat.size", tint: "#5e5ce6", title: "Размер") {',
  '                    StepSlider(value: snow_size, steps: ["45%", "70%", "100%", "135%", "175%"]).onChange { emit("setting", "snow_size", newValue) }.id("size")',
  '                }',
  '                Separator()',
  '                Picker(icon: "circle.lefthalf.filled", tint: "#636366", title: "Яркость") {',
  '                    StepSlider(value: snow_opacity, steps: ["25%", "50%", "75%", "100%", "135%"]).onChange { emit("setting", "snow_opacity", newValue) }.id("opacity")',
  '                }',
  '                Separator()',
  '                Picker(icon: "paintbrush.fill", tint: "#ff2d55", title: "Цвет") {',
  '                    Segments(titles: ["Авто", "Белый", "Голубой", "Тёплый"], selected: snow_color).onChange { emit("setting", "snow_color", newValue) }.fillWidth().id("color")',
  '                }',
  '            }',
  '        }',
  '',
  '        Text("NewYear Interface 2.0 · Loom · AlkuGram 13.3+. Снег сам замедляется при энергосбережении и нагреве телефона и останавливается в фоне.")',
  '            .font(.footnote).color(.secondary).padding(h: 20)',
  '    }.padding(h: 16, v: 12)',
  '}'
].join("\n");

AlkuGram.settingsLoom(SETTINGS, {
  state: current,
  onEvent: function (name, args, screen) {
    if (name !== "setting" || args.length < 2) { return; }
    // The prelude has already saved the value; the screen's state follows it (variant lists only emit), then the
    // interface is redrawn with the new settings.
    screen.set(String(args[0]), args[1]);
    apply();
  }
});

apply();
