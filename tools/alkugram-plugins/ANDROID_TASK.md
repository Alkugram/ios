Рабочая папка: ~/Downloads/Telegram-master. Актуальная ветка — alkugram-13.3-exp (сборка ~50, скрытые сообщения уже есть) или alkugram-13.3 (сборка 49); НЕ alkugram-13.0 (там 30). Сначала уточни у пользователя, на какой ветке/сборке работать.

1. NewYear Interface на Android. Нужно, чтобы iOS-плагин /Users/alkury/Telegram-iOS/tools/alkugram-plugins/atmospheric_snow_ios.plugin заработал без изменений.
   - Python-модуль: добавить alkugram_ui.py в assets/alkugram/python. Копию взять из записи "alkugram_ui.py" в /Users/alkury/Telegram-iOS/submodules/TelegramUI/Sources/AlkuGramPythonSources.swift.
   - Команда хоста: обработать "festive" в Java-хосте плагинов так же, как case "festive" в AlkuGramPythonPlugins.swift. Там же лежит соответствие ключей.
   - Нативный рендер: перенести модуль /Users/alkury/Telegram-iOS/submodules/TelegramUI/Components/AlkuGramFestive/Sources/.
     - Настройки, пресеты и реестр хостов. Украшения перерисовываются при смене настроек и темы.
     - Снег: оверлей поверх decor view, касания не ловит. Настройка snow_area ограничивает его чатами или списком чатов, как в AlkuGramSnowOverlay.swift.
     - Украшения: нижняя панель вкладок, стеклянные кнопки, поле ввода, кнопки профиля, кольцо аватарки.
   - Как это должно выглядеть: оригинальный Android-плагин /Users/alkury/Downloads/atmospheric_snow.plugin. Это уже Canvas-код под Android.
   - Готово, когда: плагин ставится через AlkuGram ▸ Плагины, настройки применяются сразу, выгрузка плагина выключает эффекты.
2. Паритет с iOS. На Android уже есть эквалайзер, шумоподавление, даты регистрации, скрытые сообщения (обложки), toncenter key. Сверить с iOS-коммитами 30d36a9276, 636e1c81af, 42f9af5c21 и незакоммиченным в /Users/alkury/Telegram-iOS, портировать недостающее:
   - слова-обложки по смыслу (проверить, есть ли);
   - подогнанные подписи вкладок;
   - TON-сайты через ADNL/RLDP;
   - всё прочее, чего нет.
   Пропустить только iOS-специфичное и перечислить, что пропущено.
Сборка: JAVA_HOME=/opt/homebrew/opt/openjdk@21/libexec/openjdk.jdk/Contents/Home ./gradlew :TMessagesProj_App:assembleAfatDebug -PalkuAbis=arm64-v8a,x86_64
Проверка: эмулятор AlkuGram_Pixel_8. Никогда не нажимать финальную отправку сообщения и не проводить платежи.
Коммиты: в рабочую ветку («AlkuGram Android: …, build N»), без push.
