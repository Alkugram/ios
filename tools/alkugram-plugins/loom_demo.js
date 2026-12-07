// @name Loom: пример экрана
// @id loom-demo
// @version 1.0
// @min_version 13.3
// @description Экран настроек и карточка, написанные на Loom (язык интерфейса Telegram) и нарисованные нативно — пример AlkuGram.settingsLoom и AlkuGram.ui.openLoom
// @author AlkuGram

// The settings page. emit("setting", key, value) saves the setting by itself; the page opens with `state`.
var SETTINGS = [
  'state snow = true',
  'state signature = ""',
  'state count = 0',
  '',
  'ZStack {',
  '    ScrollView {',
  '        VStack(spacing: 16, alignment: .leading) {',
  '            Text("Этот экран — документ Loom из плагина. Его состояние, привязки и анимации исполняет движок, а рисует нативный UIKit-хост AlkuGram.")',
  '                .font(.subheadline).foreground(.secondary)',
  '            VStack(spacing: 0) {',
  '                HStack(spacing: 12) {',
  '                    Image("snowflake").foreground(.teal)',
  '                    Text("Снег на этом экране")',
  '                    Spacer()',
  '                    Toggle(isOn: $snow).onChange { emit("setting", "snow", newValue) }',
  '                }.padding(14)',
  '                Divider()',
  '                HStack(spacing: 12) {',
  '                    Image("hand.tap").foreground(.orange)',
  '                    Text("Нажатий: \\(count)")',
  '                    Spacer()',
  '                    Button("+1") { withAnimation(0.25) { count += 1 }; emit("setting", "count", count) }',
  '                }.padding(14)',
  '                Divider()',
  '                VStack(spacing: 8, alignment: .leading) {',
  '                    Text("Подпись к сообщениям").font(.footnote).foreground(.secondary)',
  '                    TextField("Например: с телефона", text: $signature)',
  '                }.padding(14)',
  '            }.background(.card).cornerRadius(12)',
  '            Progress(value: count, maxValue: 10).frame(height: 6)',
  '            Button("Сохранить подпись") { emit("setting", "signature", trim(signature)); emit("saved", trim(signature)) }',
  '                .frame(maxWidth: .infinity).padding(14).background(.accent).foreground(.accentText).cornerRadius(12)',
  '        }.padding(16)',
  '    }',
  '    if snow {',
  '        Rect().hitThrough().particles(birthRate: 5, lifetime: 14, velocity: 45, velocityRange: 20, direction: 90,',
  '            emissionRange: 25, scale: 0.3, scaleRange: 0.15, spinRange: 2, image: "snowflake", color: "#9fd3ff", x: 0.5, y: 0, shape: "line")',
  '    }',
  '}'
].join("\n");

AlkuGram.settingsLoom(SETTINGS, {
  state: function () {
    return {
      snow: AlkuGram.getSetting("snow", true),
      signature: AlkuGram.getSetting("signature", ""),
      count: AlkuGram.getSetting("count", 0)
    };
  },
  onEvent: function (name, args) {
    if (name === "saved") { AlkuGram.toast(args[0] ? "Подпись сохранена: " + args[0] : "Подпись убрана"); }
  }
});

// A card opened from a message's menu: the plugin pushes the message text in and gets the choice back.
var CARD = [
  'state text = ""',
  'state words = 0',
  '',
  'VStack(spacing: 14, alignment: .leading) {',
  '    VStack(spacing: 8, alignment: .leading) {',
  '        Text("Сообщение").font(.footnote).foreground(.secondary)',
  '        Text(text)',
  '        Text("Слов: \\(words)").font(.caption).foreground(.secondary)',
  '    }.padding(14).background(.card).cornerRadius(12)',
  '    HStack(spacing: 10) {',
  '        Button("В поле ввода") { emit("insert") }.color(.accent).frame(maxWidth: .infinity).padding(12).background(.card).cornerRadius(10)',
  '        Button("Копировать") { emit("copy") }.color(.accent).frame(maxWidth: .infinity).padding(12).background(.card).cornerRadius(10)',
  '    }',
  '    Spacer()',
  '}.padding(16)'
].join("\n");

AlkuGram.addMessageAction("Loom-карточка", function (message) {
  var text = (message && message.text) || "";
  var screen = AlkuGram.ui.openLoom(CARD, {
    title: "Loom-карточка",
    state: { text: text, words: text.split(/\s+/).filter(function (w) { return w.length > 0; }).length },
    onEvent: function (name, args, handle) {
      if (name === "insert") { AlkuGram.setInputText(text); handle.close(); }
      if (name === "copy") { AlkuGram.copy(text); AlkuGram.toast("Скопировано"); }
    }
  });
});

AlkuGram.onOutgoing(function (text) {
  var signature = AlkuGram.getSetting("signature", "");
  return signature && text ? text + "\n— " + signature : text;
});
