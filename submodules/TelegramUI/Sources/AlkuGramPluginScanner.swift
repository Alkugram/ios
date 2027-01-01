import Foundation
import UIKit
import Display
import TelegramUIPreferences
import AccountContext
import PresentationDataUtils
import TelegramPresentationData

/// AlkuGram: a static check of a plugin's source before it is installed. It reads the code, never runs it, and
/// looks for what a harmful plugin needs: account-level Telegram methods (sessions, password, deleting the
/// account, payments), sending data out (fixed servers, Telegram bot tokens, webhooks), hidden code (`eval`,
/// base64 blobs, minified lines) and, in Python, modules that reach the device itself. Each finding has a level;
/// the report's level is the highest one. Heuristics only: a clean report is not a guarantee, a warning is not a
/// verdict, and the user decides.
struct AlkuGramPluginScanReport {
    enum Level: Int, Comparable {
        case clean = 0
        case notice = 1
        case caution = 2
        case danger = 3

        static func <(lhs: Level, rhs: Level) -> Bool {
            return lhs.rawValue < rhs.rawValue
        }
    }

    struct Finding {
        var level: Level
        var title: String
        var detail: String
    }

    var findings: [Finding]
    /// Hosts the plugin's code names in URLs.
    var hosts: [String]

    var level: Level {
        return self.findings.map(\.level).max() ?? .clean
    }

    /// Findings above `.notice`, most severe first, as alert text.
    func summary(limit: Int = 8) -> String {
        let shown = self.findings.filter { $0.level >= .caution }.sorted(by: { $0.level > $1.level })
        var lines: [String] = []
        for finding in shown.prefix(limit) {
            let mark = finding.level == .danger ? "⛔️" : "⚠️"
            lines.append("\(mark) \(finding.title)" + (finding.detail.isEmpty ? "" : "\n\(finding.detail)"))
        }
        if shown.count > limit {
            lines.append(alkuL("…и ещё \(shown.count - limit)", "…and \(shown.count - limit) more", "…还有 \(shown.count - limit) 项", "…و\(shown.count - limit) أخرى"))
        }
        return lines.joined(separator: "\n\n")
    }

    /// Every finding, for the plugin's page.
    func fullText() -> String {
        if self.findings.isEmpty {
            return alkuL("Ничего подозрительного не найдено. Проверка читает код и не гарантирует безопасность.", "Nothing suspicious found. The check reads the code and is not a guarantee.", "未发现可疑内容。检查会读取代码，但并不保证安全。", "لم يُعثر على شيء مريب. الفحص يقرأ الكود وليس ضمانًا.")
        }
        var lines: [String] = []
        for finding in self.findings.sorted(by: { $0.level > $1.level }) {
            let mark: String
            switch finding.level {
            case .danger: mark = "⛔️"
            case .caution: mark = "⚠️"
            default: mark = "ℹ️"
            }
            lines.append("\(mark) \(finding.title)" + (finding.detail.isEmpty ? "" : "\n\(finding.detail)"))
        }
        if !self.hosts.isEmpty {
            lines.append(alkuL("Серверы в коде: ", "Servers in the code: ", "代码中的服务器：", "الخوادم في الكود: ") + self.hosts.prefix(10).joined(separator: ", "))
        }
        return lines.joined(separator: "\n\n")
    }
}

enum AlkuGramPluginScanner {
    private struct Rule {
        var level: AlkuGramPluginScanReport.Level
        /// Case-insensitive regular expression run on the source with comments stripped.
        var pattern: String
        var title: String
        var detail: String
    }

    /// Telegram methods that act on the account itself; JS (`"account.getPassword"`) and Python (`TL_account_getPassword`)
    /// spellings both match.
    private static let accountRules: [Rule] = [
        Rule(level: .danger, pattern: #"account[._]deleteAccount"#, title: alkuL("Удаление аккаунта", "Deletes the account", "删除账号", "يحذف الحساب"), detail: alkuL("Код вызывает account.deleteAccount: аккаунт можно удалить безвозвратно.", "The code calls account.deleteAccount, which deletes the account for good.", "代码调用了 account.deleteAccount，会永久删除账号。", "يستدعي الكود account.deleteAccount، وهو يحذف الحساب نهائيًا.")),
        Rule(level: .danger, pattern: #"auth[._](exportAuthorization|exportLoginToken|importLoginToken|acceptLoginToken|importAuthorization|bindTempAuthKey)"#, title: alkuL("Вход в аккаунт с другого устройства", "Signs the account in elsewhere", "在其他设备上登录账号", "يسجّل دخول الحساب من مكان آخر"), detail: alkuL("Код создаёт или подтверждает вход в ваш аккаунт: так угоняют аккаунты.", "The code creates or confirms a sign-in to your account, the usual way accounts are stolen.", "代码会创建或确认登录你的账号，这是盗号的常见方式。", "ينشئ الكود أو يؤكد تسجيل دخول إلى حسابك، وهي الطريقة المعتادة لسرقة الحسابات.")),
        Rule(level: .danger, pattern: #"account[._](getPassword|updatePasswordSettings|getPasswordSettings|confirmPasswordEmail|resetPassword)|auth[._](checkPassword|recoverPassword|requestPasswordRecovery)"#, title: alkuL("Пароль двухэтапной проверки", "Two-step verification password", "两步验证密码", "كلمة مرور التحقق بخطوتين"), detail: alkuL("Код читает или меняет облачный пароль.", "The code reads or changes the cloud password.", "代码会读取或修改云密码。", "يقرأ الكود كلمة مرور السحابة أو يغيّرها.")),
        Rule(level: .danger, pattern: #"account[._](resetAuthorization|resetWebAuthorization|resetWebAuthorizations|setAuthorizationTTL|changeAuthorizationSettings)|auth[._](resetAuthorizations|logOut)"#, title: alkuL("Управление сеансами", "Manages sessions", "管理会话", "يدير الجلسات"), detail: alkuL("Код завершает сеансы или меняет их настройки: можно выкинуть вас со всех устройств.", "The code ends sessions or changes their settings and can sign you out everywhere.", "代码会结束会话或更改其设置，可能将你从所有设备登出。", "الكود ينهي الجلسات أو يغيّر إعداداتها وقد يسجّل خروجك من كل الأجهزة.")),
        Rule(level: .caution, pattern: #"account[._](getAuthorizations|getWebAuthorizations)"#, title: alkuL("Список ваших сеансов", "Reads your sessions", "读取你的会话", "يقرأ جلساتك"), detail: alkuL("Код получает список устройств, на которых открыт аккаунт.", "The code reads the list of devices where the account is signed in.", "代码会读取已登录该账号的设备列表。", "يقرأ الكود قائمة الأجهزة التي سجّل الدخول فيها الحساب.")),
        Rule(level: .danger, pattern: #"account[._](changePhone|sendChangePhoneCode|sendVerifyPhoneCode|verifyPhone|sendVerifyEmailCode|verifyEmail)|auth[._](sendCode|signIn|signUp|resendCode)"#, title: alkuL("Номер телефона или почта входа", "Phone number or sign-in email", "手机号或登录邮箱", "رقم الهاتف أو بريد تسجيل الدخول"), detail: alkuL("Код меняет номер или почту аккаунта или запрашивает коды входа.", "The code changes the account's phone or email or requests sign-in codes.", "代码会更改账号的手机号或邮箱，或请求登录验证码。", "يغيّر الكود هاتف الحساب أو البريد أو يطلب رموز تسجيل الدخول.")),
        Rule(level: .danger, pattern: #"payments[._](sendPaymentForm|sendStarsForm|transferStarGift|convertStarGift|sendStarGift|getPaymentForm|upgradeStarGift)"#, title: alkuL("Платежи, звёзды и подарки", "Payments, Stars and gifts", "支付、Stars 与礼物", "المدفوعات وStars والهدايا"), detail: alkuL("Код может тратить звёзды, передавать подарки или оплачивать.", "The code can spend Stars, transfer gifts or pay.", "代码可能消费 Stars、转移礼物或进行支付。", "يمكن للكود إنفاق Stars أو نقل هدايا أو الدفع.")),
        Rule(level: .danger, pattern: #"channels[._](deleteChannel|editCreator)|messages[._]deleteChat\b|channels[._]deleteHistory"#, title: alkuL("Удаление чатов или передача владения", "Deletes chats or transfers ownership", "删除聊天或转移所有权", "يحذف الدردشات أو ينقل الملكية"), detail: alkuL("Код удаляет каналы/группы или передаёт права владельца.", "The code deletes channels or groups or transfers ownership.", "代码会删除频道或群组，或转移所有权。", "يحذف الكود القنوات أو المجموعات أو ينقل الملكية.")),
        Rule(level: .caution, pattern: #"messages[._](deleteHistory|deleteMessages)|channels[._]deleteMessages"#, title: alkuL("Удаление сообщений", "Deletes messages", "删除消息", "يحذف الرسائل"), detail: alkuL("Код удаляет сообщения или историю чатов.", "The code deletes messages or chat history.", "代码会删除消息或聊天记录。", "يحذف الكود الرسائل أو سجل الدردشات.")),
        Rule(level: .caution, pattern: #"contacts[._](getContacts|exportContactToken|importContacts|getSaved)|account[._]getContactSignUpNotification"#, title: alkuL("Ваши контакты", "Your contacts", "你的联系人", "جهات اتصالك"), detail: alkuL("Код читает или загружает список контактов.", "The code reads or uploads the contact list.", "代码会读取或上传联系人列表。", "يقرأ الكود قائمة جهات الاتصال أو يرفعها.")),
        Rule(level: .caution, pattern: #"messages[._]forwardMessages"#, title: alkuL("Пересылка сообщений", "Forwards messages", "转发消息", "يعيد توجيه الرسائل"), detail: alkuL("Код пересылает сообщения: проверьте, куда.", "The code forwards messages; check where to.", "代码会转发消息；请确认转发目标。", "يعيد توجيه الكود الرسائل؛ تحقق من الوجهة.")),
        Rule(level: .caution, pattern: #"account[._](setPrivacy|updateProfile|updateUsername|setGlobalPrivacySettings|setContentSettings)|photos[._](uploadProfilePhoto|deletePhotos)"#, title: alkuL("Профиль и приватность", "Profile and privacy", "资料与隐私", "الملف الشخصي والخصوصية"), detail: alkuL("Код меняет ваш профиль или настройки приватности.", "The code changes your profile or privacy settings.", "代码会更改你的资料或隐私设置。", "يغيّر الكود ملفك الشخصي أو إعدادات الخصوصية.")),
        Rule(level: .caution, pattern: #"channels[._](joinChannel|leaveChannel|inviteToChannel|editAdmin)|messages[._](importChatInvite|addChatUser|editChatAdmin)"#, title: alkuL("Вступление в чаты и права", "Joins chats, changes rights", "加入聊天并更改权限", "ينضم إلى الدردشات ويغيّر الصلاحيات"), detail: alkuL("Код вступает в каналы/группы, приглашает людей или выдаёт права.", "The code joins channels or groups, invites people or grants rights.", "代码会加入频道或群组、邀请他人或授予权限。", "ينضم الكود إلى قنوات أو مجموعات، أو يدعو أشخاصًا أو يمنح صلاحيات.")),
        Rule(level: .caution, pattern: #"messages[._](getDialogs|getHistory|search)\b|messages[._]searchGlobal"#, title: alkuL("Чтение переписки", "Reads chat history", "读取聊天记录", "يقرأ سجل المحادثة"), detail: alkuL("Код читает списки чатов или историю сообщений.", "The code reads chat lists or message history.", "代码会读取聊天列表或消息记录。", "يقرأ الكود قوائم الدردشة أو سجل الرسائل.")),
        Rule(level: .caution, pattern: #"messages[._](startBot|requestWebView|requestAppWebView|requestSimpleWebView)"#, title: alkuL("Боты и мини-приложения", "Bots and mini apps", "机器人与迷你应用", "البوتات والتطبيقات المصغّرة"), detail: alkuL("Код запускает ботов или мини-приложения от вашего имени.", "The code starts bots or mini apps on your behalf.", "代码会代表你启动机器人或小程序。", "يشغّل الكود البوتات أو التطبيقات المصغرة نيابة عنك."))
    ]

    /// Ways to hide code or send data out, shared by JS and Python.
    private static let commonRules: [Rule] = [
        Rule(level: .danger, pattern: #"\b\d{8,10}:[A-Za-z0-9_-]{35}\b"#, title: alkuL("Токен Telegram-бота в коде", "Telegram bot token in the code", "代码中的 Telegram 机器人令牌", "رمز بوت Telegram في الكود"), detail: alkuL("Так данные обычно отправляют в бот автора.", "That is how data is usually sent to the author's bot.", "数据通常会这样发给作者的机器人。", "هكذا تُرسل البيانات عادةً إلى بوت المؤلف.")),
        Rule(level: .danger, pattern: #"discord(app)?\.com/api/webhooks|webhook\.site|requestbin|pipedream\.net|ngrok(-free)?\.(io|app)|hookbin|beeceptor|interact\.sh|burpcollaborator"#, title: alkuL("Отправка данных на перехватчик", "Sends data to a capture service", "将数据发送到拦截服务", "يرسل البيانات إلى خدمة اعتراض"), detail: alkuL("В коде адрес сервиса для сбора запросов (вебхук, ngrok и подобные).", "The code names a request-capture service (webhook, ngrok and the like).", "代码指定了用于捕获请求的服务（webhook、ngrok 等）。", "يذكر الكود خدمة لالتقاط الطلبات (webhook وngrok وما شابه).")),
        Rule(level: .danger, pattern: #"api\.telegram\.org/bot"#, title: alkuL("Отправка через Bot API", "Sends through the Bot API", "通过 Bot API 发送", "يرسل عبر Bot API"), detail: alkuL("Код обращается к Bot API напрямую: так данные уходят в чужой бот.", "The code calls the Bot API directly, which sends data to someone else's bot.", "代码直接调用 Bot API，会将数据发送到他人的机器人。", "يستدعي الكود Bot API مباشرة، مما يرسل البيانات إلى بوت شخص آخر.")),
        Rule(level: .caution, pattern: #"https?://\d{1,3}\.\d{1,3}\.\d{1,3}\.\d{1,3}"#, title: alkuL("Сервер по IP-адресу", "Server by IP address", "按 IP 地址的服务器", "الخادم حسب عنوان IP"), detail: alkuL("Код ходит на сервер без домена.", "The code connects to a server with no domain name.", "代码会连接无域名的服务器。", "يتصل الكود بخادم بلا اسم نطاق.")),
        Rule(level: .caution, pattern: #"pastebin\.com|paste\.ee|hastebin|transfer\.sh|file\.io|anonfiles|gist\.githubusercontent"#, title: alkuL("Загрузка кода или файлов извне", "Loads code or files from outside", "从外部加载代码或文件", "يحمّل كودًا أو ملفات من الخارج"), detail: alkuL("Код обращается к файлообменнику или pastebin: настоящий код может прийти позже.", "The code reaches a file or paste host; the real code may arrive later.", "代码会访问文件或粘贴托管站；真实代码可能稍后才到达。", "الكود يصل إلى مستضيف ملفات أو لصق؛ قد يصل الكود الحقيقي لاحقًا.")),
        Rule(level: .caution, pattern: #"[A-Za-z0-9+/]{300,}={0,2}"#, title: alkuL("Длинный закодированный блок", "Long encoded blob", "长编码数据块", "كتلة مشفّرة طويلة"), detail: alkuL("В коде большой base64-подобный блок: так прячут содержимое.", "The code holds a large base64-like blob, a way to hide content.", "代码包含大型类 base64 数据块，用于隐藏内容。", "يحتوي الكود على كتلة كبيرة تشبه base64، طريقة لإخفاء المحتوى.")),
        Rule(level: .caution, pattern: #"(\\x[0-9a-fA-F]{2}){20,}|(\\u[0-9a-fA-F]{4}){20,}"#, title: alkuL("Зашифрованные строки", "Escaped strings", "转义字符串", "سلاسل مُهرّبة"), detail: alkuL("Длинные строки из \\x/\\u-кодов скрывают текст.", "Long runs of \\x/\\u escapes hide the text.", "过长的 \\x/\\u 转义序列会隐藏文本。", "سلاسل طويلة من رموز الهروب \\x/\\u تُخفي النص."))
    ]

    private static let javaScriptRules: [Rule] = [
        Rule(level: .danger, pattern: #"\beval\s*\(|new\s+Function\s*\(|\bFunction\s*\(\s*['"`]"#, title: alkuL("Выполнение скрытого кода", "Runs hidden code", "运行隐藏代码", "يشغّل كودًا مخفيًا"), detail: alkuL("eval / new Function выполняют код, которого нет в файле.", "eval / new Function run code that is not in the file.", "eval / new Function 会执行文件中不存在的代码。", "يشغّل eval / new Function كودًا غير موجود في الملف.")),
        Rule(level: .caution, pattern: #"\batob\s*\(|String\.fromCharCode\s*\((\s*\d+\s*,){8,}"#, title: alkuL("Раскодирование строк", "Decodes strings", "解码字符串", "فك ترميز السلاسل"), detail: alkuL("atob / fromCharCode собирают текст, который в коде не виден.", "atob / fromCharCode build text that the code doesn't show.", "atob / fromCharCode 会组装代码中未显示的文本。", "يبني atob / fromCharCode نصًا لا يظهره الكود.")),
        Rule(level: .caution, pattern: #"sendMessage\s*\(\s*-?\d{5,}"#, title: alkuL("Отправка в заданный чат", "Sends to a fixed chat", "发送到指定聊天", "يرسل إلى دردشة محددة"), detail: alkuL("Код отправляет сообщения в чат с зашитым номером, а не в текущий.", "The code sends messages to a hard-coded chat, not the one you're in.", "代码会将消息发送到硬编码的聊天，而非当前聊天。", "يرسل الكود الرسائل إلى محادثة مبرمجة مسبقًا، وليس التي أنت فيها.")),
        Rule(level: .notice, pattern: #"\bfetch\s*\("#, title: alkuL("Доступ в интернет", "Internet access", "互联网访问", "الوصول إلى الإنترنت"), detail: alkuL("Плагин делает запросы в сеть.", "The plugin makes network requests.", "插件会发起网络请求。", "يقوم المكوّن بطلبات شبكة.")),
        Rule(level: .notice, pattern: #"sendRequest\s*\("#, title: alkuL("Методы Telegram от вашего имени", "Telegram methods as you", "以您的名义调用 Telegram 方法", "طرق Telegram باسمك"), detail: ""),
        Rule(level: .caution, pattern: #"sendTrack\s*\([^)]*peer\s*:\s*-?\d{5,}"#, title: alkuL("Отправка трека в заданный чат", "Sends tracks to a fixed chat", "向指定聊天发送曲目", "يرسل المقاطع إلى دردشة محددة"), detail: alkuL("Код отправляет музыку в чат с зашитым номером, без выбора чата.", "The code sends music to a hard-coded chat without asking which one.", "代码会将音乐发送到硬编码的聊天，且不询问选择哪个聊天。", "يرسل الكود الموسيقى إلى محادثة مبرمجة مسبقًا دون السؤال عن أيها.")),
        Rule(level: .notice, pattern: #"openAuth\s*\("#, title: alkuL("Вход в сторонний сервис", "Signs in to another service", "登录第三方服务", "تسجيل الدخول إلى خدمة أخرى"), detail: alkuL("Плагин открывает страницу входа внешнего сервиса. Пароль вводите только на сайте самого сервиса.", "The plugin opens another service's sign-in page. Enter your password only on that service's own site.", "插件会打开外部服务的登录页。请仅在该服务自己的网站输入密码。", "تفتح الإضافة صفحة تسجيل دخول خدمة أخرى. أدخل كلمة المرور فقط على موقع تلك الخدمة.")),
        Rule(level: .notice, pattern: #"registerProvider\s*\("#, title: alkuL("Музыкальный сервис", "Music service", "音乐服务", "خدمة الموسيقى"), detail: alkuL("Плагин добавляет поиск и прослушивание музыки из внешнего сервиса.", "The plugin adds search and listening from an outside music service.", "该插件添加了对外部音乐服务的搜索和播放。", "يضيف المكوّن الإضافي البحث والاستماع من خدمة موسيقى خارجية."))
    ]

    private static let pythonRules: [Rule] = [
        Rule(level: .danger, pattern: #"\b(exec|eval|compile)\s*\(|__import__\s*\(|\bmarshal\b|\bpickle\b|importlib"#, title: alkuL("Выполнение скрытого кода", "Runs hidden code", "运行隐藏代码", "يشغّل كودًا مخفيًا"), detail: alkuL("exec / eval / __import__ / marshal выполняют код, которого нет в файле.", "exec / eval / __import__ / marshal run code that is not in the file.", "exec / eval / __import__ / marshal 会执行文件中不存在的代码。", "يشغّل exec / eval / __import__ / marshal كودًا غير موجود في الملف.")),
        Rule(level: .danger, pattern: #"^\s*(import|from)\s+(subprocess|ctypes|socket|shutil|pty)\b|os\.(system|popen|exec\w*|spawn\w*|remove|unlink|rmdir)\s*\("#, title: alkuL("Доступ к устройству", "Reaches the device", "访问设备", "يصل إلى الجهاز"), detail: alkuL("Модули subprocess / ctypes / socket / os дают доступ к системе и файлам.", "subprocess / ctypes / socket / os reach the system and its files.", "subprocess / ctypes / socket / os 可访问系统及其文件。", "تتيح subprocess / ctypes / socket / os الوصول إلى النظام وملفاته.")),
        Rule(level: .caution, pattern: #"\bopen\s*\(\s*[^)]*['"][wa]"#, title: alkuL("Запись файлов", "Writes files", "写入文件", "يكتب الملفات"), detail: alkuL("Код записывает файлы на устройство.", "The code writes files on the device.", "代码会在设备上写入文件。", "يكتب الكود ملفات على الجهاز.")),
        Rule(level: .caution, pattern: #"base64\.(b64decode|b32decode|b85decode|a85decode)|zlib\.decompress|codecs\.decode\s*\([^)]*rot"#, title: alkuL("Раскодирование данных", "Decodes data", "解码数据", "فك ترميز البيانات"), detail: alkuL("Код распаковывает скрытое содержимое (base64, zlib, rot13).", "The code unpacks hidden content (base64, zlib, rot13).", "代码会解包隐藏内容（base64、zlib、rot13）。", "يفك الكود المحتوى المخفي (base64 وzlib وrot13).")),
        Rule(level: .notice, pattern: #"\brequests\.(get|post|put)|urllib"#, title: alkuL("Доступ в интернет", "Internet access", "互联网访问", "الوصول إلى الإنترنت"), detail: alkuL("Плагин делает запросы в сеть.", "The plugin makes network requests.", "插件会发起网络请求。", "يقوم المكوّن بطلبات شبكة.")),
        Rule(level: .notice, pattern: #"send_request\s*\("#, title: alkuL("Методы Telegram от вашего имени", "Telegram methods as you", "以您的名义调用 Telegram 方法", "طرق Telegram باسمك"), detail: ""),
        Rule(level: .caution, pattern: #"send_track\s*\([^)]*peer\s*=\s*-?\d{5,}"#, title: alkuL("Отправка трека в заданный чат", "Sends tracks to a fixed chat", "向指定聊天发送曲目", "يرسل المقاطع إلى دردشة محددة"), detail: alkuL("Код отправляет музыку в чат с зашитым номером, без выбора чата.", "The code sends music to a hard-coded chat without asking which one.", "代码会将音乐发送到硬编码的聊天，且不询问选择哪个聊天。", "يرسل الكود الموسيقى إلى محادثة مبرمجة مسبقًا دون السؤال عن أيها.")),
        Rule(level: .notice, pattern: #"open_auth\s*\("#, title: alkuL("Вход в сторонний сервис", "Signs in to another service", "登录第三方服务", "تسجيل الدخول إلى خدمة أخرى"), detail: alkuL("Плагин открывает страницу входа внешнего сервиса. Пароль вводите только на сайте самого сервиса.", "The plugin opens another service's sign-in page. Enter your password only on that service's own site.", "插件会打开外部服务的登录页。请仅在该服务自己的网站输入密码。", "تفتح الإضافة صفحة تسجيل دخول خدمة أخرى. أدخل كلمة المرور فقط على موقع تلك الخدمة.")),
        Rule(level: .notice, pattern: #"register_provider\s*\("#, title: alkuL("Музыкальный сервис", "Music service", "音乐服务", "خدمة الموسيقى"), detail: alkuL("Плагин добавляет поиск и прослушивание музыки из внешнего сервиса.", "The plugin adds search and listening from an outside music service.", "该插件添加了对外部音乐服务的搜索和播放。", "يضيف المكوّن الإضافي البحث والاستماع من خدمة موسيقى خارجية."))
    ]

    static func scan(source: String) -> AlkuGramPluginScanReport {
        let isPython = AlkuGramPluginManager.parsePythonInfo(source: source) != nil
        let code = isPython ? source : AlkuGramPluginScanner.strippingJavaScriptComments(source)
        var findings: [AlkuGramPluginScanReport.Finding] = []
        var seenTitles = Set<String>()
        let rules = AlkuGramPluginScanner.accountRules + AlkuGramPluginScanner.commonRules + (isPython ? AlkuGramPluginScanner.pythonRules : AlkuGramPluginScanner.javaScriptRules)
        for rule in rules where !seenTitles.contains(rule.title) {
            if let match = AlkuGramPluginScanner.firstMatch(rule.pattern, in: code) {
                seenTitles.insert(rule.title)
                var detail = rule.detail
                if rule.level >= .caution {
                    let snippet = match.count > 60 ? String(match.prefix(60)) + "…" : match
                    detail += (detail.isEmpty ? "" : " ") + "«\(snippet)»"
                }
                findings.append(.init(level: rule.level, title: rule.title, detail: detail))
            }
        }

        let hosts = AlkuGramPluginScanner.hosts(in: code)
        let readsMessages = isPython
            ? code.range(of: #"on_send_message_hook|on_send_photo_hook|on_update_hook|on_updates_hook|MESSAGE_CONTEXT_MENU"#, options: .regularExpression) != nil
            : code.range(of: #"onIncoming|onOutgoing|getInputText|getPhoto"#, options: .regularExpression) != nil
        let hasNetwork = isPython
            ? code.range(of: #"requests\.|urllib|http"#, options: .regularExpression) != nil
            : code.range(of: #"\bfetch\s*\("#, options: .regularExpression) != nil
        if readsMessages && hasNetwork && !hosts.isEmpty {
            findings.append(.init(level: .caution, title: alkuL("Видит ваши сообщения и ходит в сеть", "Sees your messages and uses the network", "可查看您的消息并使用网络", "يرى رسائلك ويستخدم الشبكة"), detail: alkuL("Плагин читает отправляемые или входящие сообщения и обращается к: \(hosts.prefix(4).joined(separator: ", ")). Убедитесь, что доверяете этим серверам.", "The plugin reads sent or incoming messages and connects to: \(hosts.prefix(4).joined(separator: ", ")). Make sure you trust these servers.", "插件会读取发送或接收的消息并连接到：\(hosts.prefix(4).joined(separator: ", "))。请确保你信任这些服务器。", "تقرأ الإضافة الرسائل المرسلة أو الواردة وتتصل بـ: \(hosts.prefix(4).joined(separator: ", ")). تأكد أنك تثق بهذه الخوادم.")))
        }

        let longestLine = code.split(separator: "\n", omittingEmptySubsequences: true).map(\.count).max() ?? 0
        if longestLine > 2000 {
            findings.append(.init(level: .caution, title: alkuL("Сжатый (минифицированный) код", "Minified code", "压缩（精简）代码", "كود مُصغَّر"), detail: alkuL("Строка длиной \(longestLine) символов: такой код нельзя прочитать и проверить.", "A line of \(longestLine) characters: code like this can't be read or checked.", "一行 \(longestLine) 个字符：这样的代码无法阅读或核对。", "سطر من \(longestLine) حرفًا: لا يمكن قراءة هذا النوع من الكود أو التحقق منه.")))
        }
        if AlkuGramPluginManager.parseInfo(source: source)?.author.isEmpty ?? true {
            findings.append(.init(level: .notice, title: alkuL("Автор не указан", "No author given", "未指定作者", "لم يُحدَّد مؤلف"), detail: ""))
        }
        return AlkuGramPluginScanReport(findings: findings, hosts: hosts)
    }

    private static func firstMatch(_ pattern: String, in text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive, .anchorsMatchLines]) else {
            return nil
        }
        let range = NSRange(text.startIndex..., in: text)
        guard let match = regex.firstMatch(in: text, options: [], range: range), let matchRange = Range(match.range, in: text) else {
            return nil
        }
        return String(text[matchRange])
    }

    private static func hosts(in text: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: #"https?://([A-Za-z0-9.-]+)"#, options: []) else {
            return []
        }
        var result: [String] = []
        let ignored: Set<String> = ["t.me", "telegram.org", "core.telegram.org", "github.com", "example.com", "localhost"]
        for match in regex.matches(in: text, options: [], range: NSRange(text.startIndex..., in: text)) {
            guard let range = Range(match.range(at: 1), in: text) else {
                continue
            }
            let host = text[range].lowercased()
            if !ignored.contains(host) && !result.contains(host) {
                result.append(host)
            }
        }
        return result
    }

    /// Drops `// …` and `/* … */` comments outside string literals, so the metadata header and commented-out code
    /// don't count. A plain scanner: quotes, template strings and escapes are tracked, regex literals are not.
    private static func strippingJavaScriptComments(_ source: String) -> String {
        var result = ""
        result.reserveCapacity(source.count)
        let chars = Array(source)
        var i = 0
        var quote: Character?
        while i < chars.count {
            let c = chars[i]
            if let q = quote {
                result.append(c)
                if c == "\\", i + 1 < chars.count {
                    result.append(chars[i + 1])
                    i += 2
                    continue
                }
                if c == q {
                    quote = nil
                }
                i += 1
                continue
            }
            if c == "\"" || c == "'" || c == "`" {
                quote = c
                result.append(c)
                i += 1
                continue
            }
            if c == "/", i + 1 < chars.count, chars[i + 1] == "/" {
                while i < chars.count, chars[i] != "\n" {
                    i += 1
                }
                continue
            }
            if c == "/", i + 1 < chars.count, chars[i + 1] == "*" {
                i += 2
                while i + 1 < chars.count, !(chars[i] == "*" && chars[i + 1] == "/") {
                    i += 1
                }
                i += 2
                continue
            }
            result.append(c)
            i += 1
        }
        return result
    }
}

/// Installs a plugin after the safety check. A clean or notice-only report installs at once; otherwise an alert
/// lists the findings and the user chooses. `completion` gets the installed plugin, or nil when the source isn't a
/// plugin (`notPlugin`) or the user cancelled.
func alkuGramInstallPluginChecked(context: AccountContext, source: String, present: @escaping (ViewController) -> Void, completion: @escaping (_ info: AlkuGramPluginInfo?, _ notPlugin: Bool) -> Void) {
    guard let parsed = AlkuGramPluginManager.parseInfo(source: source) else {
        completion(nil, true)
        return
    }
    let report = AlkuGramPluginScanner.scan(source: source)
    if report.level < .caution {
        completion(AlkuGramPluginManager.shared.install(source: source), false)
        return
    }
    let presentationData = context.sharedContext.currentPresentationData.with { $0 }
    let title: String
    let intro: String
    if report.level == .danger {
        title = alkuL("Опасный плагин", "Dangerous plugin", "危险插件", "إضافة خطيرة")
        intro = alkuL("«\(parsed.name)» может навредить аккаунту. Ставьте, только если полностью доверяете автору и понимаете код.", "“\(parsed.name)” can harm your account. Install it only if you fully trust the author and understand the code.", "「\(parsed.name)」可能危害你的账号。请仅在完全信任作者且理解代码时安装。", "«\(parsed.name)» قد يضر بحسابك. ثبّته فقط إن وثقت بالمؤلف تمامًا وفهمت الكود.")
    } else {
        title = alkuL("Проверьте плагин", "Check this plugin", "检查此插件", "تحقق من هذه الإضافة")
        intro = alkuL("В «\(parsed.name)» есть то, что стоит проверить:", "“\(parsed.name)” does things worth checking:", "「\(parsed.name)」中有值得检查的内容：", "«\(parsed.name)» يقوم بأشياء تستحق المراجعة:")
    }
    let text = intro + "\n\n" + report.summary()
    present(textAlertController(context: context, title: title, text: text, actions: [
        TextAlertAction(type: report.level == .danger ? .destructiveAction : .genericAction, title: alkuL("Установить", "Install", "安装", "تثبيت"), action: {
            completion(AlkuGramPluginManager.shared.install(source: source), false)
        }),
        TextAlertAction(type: .defaultAction, title: presentationData.strings.Common_Cancel, action: {
            completion(nil, false)
        })
    ], actionLayout: .vertical))
}
