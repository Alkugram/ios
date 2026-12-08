import Foundation
import TelegramUIPreferences
import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import ItemListUI
import PresentationDataUtils
import AccountContext
import UndoUI
import LegacyMediaPickerUI

private final class PluginsArguments {
    var toggle: (String, Bool) -> Void = { _, _ in }
    var open: (AlkuGramPluginInfo) -> Void = { _ in }
    var addFromClipboard: () -> Void = {}
    var addFromFile: () -> Void = {}
    var addExample: (Int) -> Void = { _ in }
    var openSkill: () -> Void = {}
}

private enum PluginsEntry: ItemListNodeEntry {
    case installedHeader
    case plugin(Int32, AlkuGramPluginInfo)
    case empty
    case installedFooter
    case addHeader
    case addFromFile
    case addFromClipboard
    case example(Int32, String, Bool)
    case addFooter
    case skill
    case skillFooter

    var section: ItemListSectionId {
        switch self {
        case .installedHeader, .plugin, .empty, .installedFooter:
            return 0
        case .addHeader, .addFromFile, .addFromClipboard, .example, .addFooter:
            return 1
        case .skill, .skillFooter:
            return 2
        }
    }

    var stableId: Int32 {
        switch self {
        case .installedHeader: return 0
        case let .plugin(index, _): return 1 + index
        case .empty: return 900
        case .installedFooter: return 901
        case .addHeader: return 1000
        case .addFromFile: return 1001
        case .addFromClipboard: return 1002
        case let .example(index, _, _): return 1003 + index
        case .addFooter: return 1100
        case .skill: return 1200
        case .skillFooter: return 1201
        }
    }

    static func ==(lhs: PluginsEntry, rhs: PluginsEntry) -> Bool {
        switch lhs {
        case let .plugin(index, info):
            if case .plugin(index, info) = rhs { return true } else { return false }
        case let .example(index, title, installed):
            if case .example(index, title, installed) = rhs { return true } else { return false }
        default:
            return lhs.stableId == rhs.stableId
        }
    }

    static func <(lhs: PluginsEntry, rhs: PluginsEntry) -> Bool {
        return lhs.stableId < rhs.stableId
    }

    func item(presentationData: ItemListPresentationData, arguments: Any) -> ListViewItem {
        let arguments = arguments as! PluginsArguments
        switch self {
        case .installedHeader:
            return ItemListSectionHeaderItem(presentationData: presentationData, text: alkuL("УСТАНОВЛЕННЫЕ", "INSTALLED", "已安装", "مُثبَّت"), sectionId: self.section)
        case let .plugin(_, info):
            var text = info.description
            if let error = info.lastError {
                text = "⚠️ " + error
            } else if !info.version.isEmpty {
                text = "v\(info.version)" + (text.isEmpty ? "" : " · " + text)
            }
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, title: info.name, text: text, textColor: .primary, value: info.isEnabled, maximumNumberOfLines: 3, sectionId: self.section, style: .blocks, updated: { value in
                arguments.toggle(info.id, value)
            }, action: {
                arguments.open(info)
            })
        case .empty:
            return ItemListTextItem(presentationData: presentationData, text: .plain(alkuL("Плагинов пока нет.", "No plugins yet.", "暂无插件。", "لا توجد إضافات بعد.")), sectionId: self.section)
        case .installedFooter:
            return ItemListTextItem(presentationData: presentationData, text: .plain(alkuL("Нажмите на плагин, чтобы открыть его настройки, удалить или скопировать код. Установить .js или .plugin: «Из файла» ниже (Файлы, iCloud) или из чата: зажмите сообщение с файлом → «Установить плагин».", "Tap a plugin to open its settings, delete it or copy its code. Install a .js or .plugin file with “From File” below (Files, iCloud) or from a chat: touch and hold a message with the file → “Install Plugin”.", "点按插件可打开其设置、删除或复制代码。安装 .js 或 .plugin：下方「从文件」（文件、iCloud），或从聊天：长按带文件的消息 →「安装插件」。", "انقر على إضافة لفتح إعداداتها أو حذفها أو نسخ الكود. ثبّت .js أو .plugin بـ«من ملف» أدناه (الملفات، iCloud) أو من محادثة: اضغط مطولًا على رسالة بالملف ← «تثبيت إضافة».")), sectionId: self.section)
        case .addHeader:
            return ItemListSectionHeaderItem(presentationData: presentationData, text: alkuL("ДОБАВИТЬ", "ADD", "添加", "إضافة"), sectionId: self.section)
        case .addFromFile:
            return ItemListActionItem(presentationData: presentationData, systemStyle: .glass, title: alkuL("Из файла", "From File", "从文件", "من ملف"), kind: .generic, alignment: .natural, sectionId: self.section, style: .blocks, action: {
                arguments.addFromFile()
            })
        case .addFromClipboard:
            return ItemListActionItem(presentationData: presentationData, systemStyle: .glass, title: alkuL("Из буфера обмена", "From Clipboard", "从剪贴板", "من الحافظة"), kind: .generic, alignment: .natural, sectionId: self.section, style: .blocks, action: {
                arguments.addFromClipboard()
            })
        case let .example(index, title, installed):
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, title: alkuL("Пример: \(title)", "Example: \(title)", "示例：\(title)", "مثال: \(title)"), label: installed ? alkuL("Установлен", "Installed", "已安装", "مُثبَّت") : "", sectionId: self.section, style: .blocks, action: {
                arguments.addExample(Int(index))
            })
        case .skill:
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, title: alkuL("Написать плагин с ИИ", "Write a Plugin with AI", "使用 AI 编写插件", "كتابة إضافة بالذكاء الاصطناعي"), label: "GitHub", sectionId: self.section, style: .blocks, action: {
                arguments.openSkill()
            })
        case .skillFooter:
            return ItemListTextItem(presentationData: presentationData, text: .plain(alkuL("Справочник API и навык для ChatGPT, Claude и других ИИ: отправьте PLUGIN_API.md ассистенту вместе с задачей, и он напишет плагин. Те же файлы присылает @AlkuHelperbot по команде /plugins.", "The API reference and a skill for ChatGPT, Claude and other AI assistants: send PLUGIN_API.md along with your task and the assistant writes the plugin. @AlkuHelperbot sends the same files with /plugins.", "供 ChatGPT、Claude 等 AI 使用的 API 参考与技能：将 PLUGIN_API.md 与任务一并发给助手即可编写插件。@AlkuHelperbot 通过 /plugins 发送相同文件。", "مرجع API ومهارة لـ ChatGPT وClaude ومساعدي AI آخرين: أرسل PLUGIN_API.md مع مهمتك فيكتب المساعد الإضافة. يرسل @AlkuHelperbot نفس الملفات بـ /plugins.")), sectionId: self.section)
        case .addFooter:
            return ItemListTextItem(presentationData: presentationData, text: .plain(alkuL("Плагин — это JavaScript-файл с шапкой «// @name …» или .plugin в формате exteraGram (Python). Он может менять текст перед отправкой, добавлять пункты в меню сообщения и вызывать методы Telegram от вашего аккаунта: send_request({\"_\": \"messages.sendMessage\", …}) или AlkuGram.sendRequest. Классы Java (org.telegram…) на iPhone по-прежнему недоступны. Перед установкой AlkuGram проверяет код и предупреждает об опасном: удаление аккаунта, сеансы, пароль, платежи, отправка данных на чужие серверы, скрытый код. Проверка не гарантирует безопасность: устанавливайте только плагины, которым доверяете, они действуют от вашего имени.", "A plugin is a JavaScript file with a “// @name …” header or an exteraGram .plugin (Python). It can change text before sending, add items to the message menu and call Telegram methods as your account: send_request({\"_\": \"messages.sendMessage\", …}) or AlkuGram.sendRequest. Java classes (org.telegram…) still don't exist on iPhone. Before installing, AlkuGram reads the code and warns about risky things: deleting the account, sessions, the password, payments, sending data to other servers, hidden code. The check is not a guarantee: install only plugins you trust, they act on your behalf.", "插件是带有“// @name …”头注释的 JavaScript 文件，或 exteraGram 格式的 .plugin（Python）文件。它可在发送前修改文本、向消息菜单添加项，并以你的账号调用 Telegram 方法：send_request({\"_\": \"messages.sendMessage\", …}) 或 AlkuGram.sendRequest。Java 类（org.telegram…）在 iPhone 上仍不可用。安装前，AlkuGram 会读取代码并警告有风险的操作：删除账号、会话、密码、支付、向其他服务器发送数据、隐藏代码。检查并不保证安全：请只安装你信任的插件，它们会代表你行事。", "الإضافة ملف JavaScript برأس «// @name …» أو ملف .plugin بصيغة exteraGram (Python). يمكنها تغيير النص قبل الإرسال وإضافة عناصر إلى قائمة الرسالة واستدعاء طرق Telegram بحسابك: send_request({\"_\": \"messages.sendMessage\", …}) أو AlkuGram.sendRequest. فئات Java (org.telegram…) ما زالت غير متاحة على iPhone. قبل التثبيت، يقرأ AlkuGram الكود ويحذّر من الأمور الخطرة: حذف الحساب والجلسات وكلمة المرور والمدفوعات وإرسال البيانات إلى خوادم أخرى والكود المخفي. الفحص ليس ضمانًا: ثبّت فقط الإضافات التي تثق بها؛ فهي تعمل نيابةً عنك.")), sectionId: self.section)
        }
    }
}

func alkuGramPluginsController(context: AccountContext) -> ViewController {
    let manager = AlkuGramPluginManager.shared
    let arguments = PluginsArguments()
    let refresh = ValuePromise<Int>(0, ignoreRepeated: false)
    var refreshCounter = 0
    let bump: () -> Void = {
        refreshCounter += 1
        refresh.set(refreshCounter)
    }

    let signal = combineLatest(queue: .mainQueue(),
        context.sharedContext.presentationData,
        refresh.get()
    )
    |> map { presentationData, _ -> (ItemListControllerState, (ItemListNodeState, Any)) in
        let installed = manager.installedPlugins()
        var entries: [PluginsEntry] = [.installedHeader]
        if installed.isEmpty {
            entries.append(.empty)
        }
        for (index, info) in installed.enumerated() {
            entries.append(.plugin(Int32(index), info))
        }
        entries.append(.installedFooter)
        entries.append(.addHeader)
        entries.append(.addFromFile)
        entries.append(.addFromClipboard)
        for (index, example) in alkuGramPluginExamples.enumerated() {
            let id = AlkuGramPluginManager.parseInfo(source: example.source)?.id
            entries.append(.example(Int32(index), example.title, installed.contains(where: { $0.id == id })))
        }
        entries.append(.addFooter)
        entries.append(.skill)
        entries.append(.skillFooter)
        let controllerState = ItemListControllerState(presentationData: ItemListPresentationData(presentationData), title: .text(alkuL("Плагины", "Plugins", "插件", "الإضافات")), leftNavigationButton: nil, rightNavigationButton: nil, backNavigationButton: ItemListBackButton(title: presentationData.strings.Common_Back), animateChanges: false)
        let listState = ItemListNodeState(presentationData: ItemListPresentationData(presentationData), entries: entries, style: .blocks)
        return (controllerState, (listState, arguments))
    }

    // Plugins load asynchronously (errors appear after evaluation), so refresh when the manager reports changes.
    let updatesDisposable = manager.pluginsUpdated.signal().start(next: { _ in
        bump()
    })
    let controller = ItemListController(context: context, state: signal |> afterDisposed {
        updatesDisposable.dispose()
    })

    let showToast: (String) -> Void = { [weak controller] text in
        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
        controller?.present(UndoOverlayController(presentationData: presentationData, content: .info(title: nil, text: text, timeout: nil, customUndoText: nil), elevatedLayout: false, animateInAsReplacement: false, action: { _ in return false }), in: .current)
    }

    arguments.toggle = { id, value in
        manager.setEnabled(id: id, isEnabled: value)
        bump()
    }
    arguments.addFromClipboard = {
        guard let source = UIPasteboard.general.string, !source.isEmpty else {
            showToast(alkuL("В буфере обмена нет текста", "The clipboard has no text", "剪贴板中没有文本", "لا يوجد نص في الحافظة"))
            return
        }
        alkuGramInstallPluginChecked(context: context, source: source, present: { [weak controller] alert in
            controller?.present(alert, in: .window(.root))
        }, completion: { info, notPlugin in
            if let info {
                showToast(alkuL("Установлен «\(info.name)»", "Installed “\(info.name)”", "已安装「\(info.name)」", "تم تثبيت «\(info.name)»"))
            } else if notPlugin {
                showToast(alkuL("Это не плагин: нет строки «// @name …» или __name__ и BasePlugin", "Not a plugin: no “// @name …” line or __name__ and BasePlugin", "不是插件：没有「// @name …」行或 __name__ 与 BasePlugin", "ليس مكوّنًا إضافيًا: لا سطر «// @name …» ولا __name__ وBasePlugin"))
            }
            bump()
        })
    }
    arguments.addFromFile = { [weak controller] in
        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
        let picker = legacyICloudFilePicker(theme: presentationData.theme, mode: .import, hasMultiselection: true, documentTypes: ["public.item"], completion: { [weak controller] urls in
            var sources: [String] = []
            var failed = 0
            for url in urls {
                let didAccess = url.startAccessingSecurityScopedResource()
                defer {
                    if didAccess {
                        url.stopAccessingSecurityScopedResource()
                    }
                }
                if let data = try? Data(contentsOf: url), data.count <= 1024 * 1024, let source = String(data: data, encoding: .utf8) {
                    sources.append(source)
                } else {
                    failed += 1
                }
            }
            // One at a time: a plugin the safety check flags asks before it is installed.
            var installed: [String] = []
            var cancelled = 0
            func next(_ index: Int) {
                guard index < sources.count else {
                    if installed.count == 1 && failed == 0 {
                        showToast(alkuL("Установлен «\(installed[0])»", "Installed “\(installed[0])”", "已安装「\(installed[0])」", "تم تثبيت «\(installed[0])»"))
                    } else if !installed.isEmpty {
                        showToast(alkuL("Установлено плагинов: \(installed.count)", "Plugins installed: \(installed.count)", "已安装插件：\(installed.count)", "المكوّنات المثبتة: \(installed.count)") + (failed > 0 ? alkuL(", не подошло файлов: \(failed)", ", unsuitable files: \(failed)", "，不适用的文件：\(failed)", "، ملفات غير مناسبة: \(failed)") : ""))
                    } else if failed > 0 {
                        showToast(alkuL("Это не плагин: нужен .js со строкой «// @name …» или .plugin exteraGram", "Not a plugin: a .js file with a “// @name …” line or an exteraGram .plugin is required", "不是插件：需要带有「// @name …」行的 .js 文件或 exteraGram 的 .plugin", "ليس مكوّنًا إضافيًا: يلزم ملف .js يحتوي سطر «// @name …» أو .plugin من exteraGram"))
                    } else if cancelled > 0 {
                        showToast(alkuL("Установка отменена", "Installation cancelled", "安装已取消", "تم إلغاء التثبيت"))
                    }
                    bump()
                    return
                }
                alkuGramInstallPluginChecked(context: context, source: sources[index], present: { [weak controller] alert in
                    controller?.present(alert, in: .window(.root))
                }, completion: { info, notPlugin in
                    if let info {
                        installed.append(info.name)
                    } else if notPlugin {
                        failed += 1
                    } else {
                        cancelled += 1
                    }
                    next(index + 1)
                })
            }
            next(0)
        })
        controller?.present(picker, in: .window(.root))
    }
    arguments.openSkill = {
        context.sharedContext.applicationBindings.openUrl("https://github.com/Alkury/alkugram-plugin-skill")
    }
    arguments.addExample = { index in
        let example = alkuGramPluginExamples[index]
        if let info = manager.install(source: example.source) {
            showToast(alkuL("Установлен «\(info.name)»", "Installed “\(info.name)”", "已安装「\(info.name)」", "تم تثبيت «\(info.name)»"))
        }
        bump()
    }
    let sendPluginFile: (AlkuGramPluginInfo) -> Void = { [weak controller] info in
        guard let shared = manager.shareableFile(id: info.id) else {
            showToast(alkuL("Не удалось подготовить файл", "Couldn't prepare the file", "无法准备文件", "تعذّر تجهيز الملف"))
            return
        }
        let picker = context.sharedContext.makePeerSelectionController(PeerSelectionControllerParams(context: context, filter: [.onlyWriteable, .excludeDisabled, .doNotSearchMessages], hasContactSelector: false, title: alkuL("Отправить плагин", "Send Plugin", "发送插件", "إرسال الإضافة")))
        picker.peerSelected = { [weak picker] peer, threadId in
            picker?.dismiss()
            let resource = LocalFileMediaResource(fileId: Int64.random(in: Int64.min ... Int64.max))
            context.engine.resources.storeResourceData(id: EngineMediaResource.Id(resource.id), data: shared.data, synchronous: true)
            let mimeType = shared.fileName.hasSuffix(".js") ? "application/javascript" : "text/x-python"
            let file = TelegramMediaFile(fileId: EngineMedia.Id(namespace: Namespaces.Media.LocalFile, id: Int64.random(in: Int64.min ... Int64.max)), partialReference: nil, resource: resource, previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: mimeType, size: Int64(shared.data.count), attributes: [.FileName(fileName: shared.fileName)], alternativeRepresentations: [])
            let _ = enqueueMessages(account: context.account, peerId: peer.id, messages: [.message(text: "", attributes: [], inlineStickers: [:], mediaReference: .standalone(media: file), threadId: threadId, replyToMessageId: nil, replyToStoryId: nil, localGroupingKey: nil, correlationId: nil, bubbleUpEmojiOrStickersets: [])]).start()
            showToast(alkuL("Плагин отправлен", "Plugin sent", "插件已发送", "تم إرسال الإضافة"))
        }
        picker.navigationPresentation = .modal
        controller?.push(picker)
    }
    let sharePluginFile: (AlkuGramPluginInfo) -> Void = { [weak controller] info in
        guard let shared = manager.shareableFile(id: info.id) else {
            showToast(alkuL("Не удалось подготовить файл", "Couldn't prepare the file", "无法准备文件", "تعذّر تجهيز الملف"))
            return
        }
        let activity = UIActivityViewController(activityItems: [shared.url], applicationActivities: nil)
        if let window = controller?.view.window {
            activity.popoverPresentationController?.sourceView = window
            activity.popoverPresentationController?.sourceRect = CGRect(x: window.bounds.midX, y: window.bounds.height - 1.0, width: 1.0, height: 1.0)
        }
        context.sharedContext.applicationBindings.presentNativeController(activity)
    }
    let sharePlugin: (AlkuGramPluginInfo) -> Void = { [weak controller] info in
        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
        let actionSheet = ActionSheetController(presentationData: presentationData)
        actionSheet.setItemGroups([ActionSheetItemGroup(items: [
            ActionSheetTextItem(title: alkuL("Файл «\(info.name)» с пометкой AlkuGram — его можно установить из чата.", "“\(info.name)” as a file marked AlkuGram, installable from a chat.", "带 AlkuGram 标记的文件「\(info.name)」，可从聊天中安装。", "«\(info.name)» كملف بعلامة AlkuGram، قابل للتثبيت من المحادثة.")),
            ActionSheetButtonItem(title: alkuL("Отправить в чат", "Send to Chat", "发送到聊天", "الإرسال إلى المحادثة"), color: .accent, action: { [weak actionSheet] in
                actionSheet?.dismissAnimated()
                sendPluginFile(info)
            }),
            ActionSheetButtonItem(title: alkuL("Другие приложения…", "Other Apps…", "其他应用…", "تطبيقات أخرى…"), color: .accent, action: { [weak actionSheet] in
                actionSheet?.dismissAnimated()
                sharePluginFile(info)
            })
        ]), ActionSheetItemGroup(items: [
            ActionSheetButtonItem(title: presentationData.strings.Common_Cancel, color: .accent, font: .bold, action: { [weak actionSheet] in
                actionSheet?.dismissAnimated()
            })
        ])])
        controller?.present(actionSheet, in: .window(.root))
    }
    let showScanReport: (AlkuGramPluginInfo) -> Void = { [weak controller] info in
        guard let source = manager.source(id: info.id) else {
            return
        }
        let report = AlkuGramPluginScanner.scan(source: source)
        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
        let title: String
        switch report.level {
        case .danger: title = alkuL("Опасный плагин", "Dangerous plugin", "危险插件", "إضافة خطيرة")
        case .caution: title = alkuL("Стоит проверить", "Worth checking", "值得检查", "يستحق التحقق")
        default: title = alkuL("Проверка пройдена", "Check passed", "检查通过", "اجتاز الفحص")
        }
        controller?.present(textAlertController(context: context, title: title, text: report.fullText(), actions: [
            TextAlertAction(type: .defaultAction, title: presentationData.strings.Common_OK, action: {})
        ]), in: .window(.root))
    }
    arguments.open = { [weak controller] info in
        // Like exteraGram: a plugin with settings opens them; copying and deleting are at the bottom of the page.
        if info.isEnabled && info.lastError == nil {
            let footerActions: [(title: String, destructive: Bool, action: () -> Void)] = [
                (alkuL("Проверка безопасности", "Safety Check", "安全检查", "فحص الأمان"), false, {
                    showScanReport(info)
                }),
                (alkuL("Поделиться", "Share", "分享", "مشاركة"), false, {
                    sharePlugin(info)
                }),
                (alkuL("Скопировать код", "Copy Code", "复制代码", "نسخ الرمز"), false, {
                    if let source = manager.source(id: info.id) {
                        UIPasteboard.general.string = source
                        showToast(alkuL("Код скопирован", "Code copied", "代码已复制", "تم نسخ الرمز"))
                    }
                }),
                (alkuL("Удалить плагин", "Delete Plugin", "删除插件", "حذف الإضافة"), true, { [weak controller] in
                    manager.remove(id: info.id)
                    bump()
                    controller?.navigationController?.popViewController(animated: true)
                })
            ]
            if info.isPython {
                controller?.push(alkuGramPythonPluginSettingsController(context: context, pluginId: info.id, title: info.name, footerActions: footerActions))
                return
            }
            if manager.hasSettings(id: info.id), let settingsController = manager.settingsController(id: info.id, title: info.name, footerActions: footerActions) {
                controller?.push(settingsController)
                return
            }
        }
        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
        let actionSheet = ActionSheetController(presentationData: presentationData)
        var items: [ActionSheetItem] = [ActionSheetTextItem(title: [info.name, info.author.isEmpty ? nil : alkuL("Автор: \(info.author)", "Author: \(info.author)", "作者：\(info.author)", "المؤلف: \(info.author)"), info.description.isEmpty ? nil : info.description].compactMap { $0 }.joined(separator: "\n"))]
        if info.isPython && info.isEnabled && info.lastError == nil {
            items.append(ActionSheetButtonItem(title: alkuL("Настройки", "Settings", "设置", "الإعدادات"), color: .accent, action: { [weak actionSheet, weak controller] in
                actionSheet?.dismissAnimated()
                controller?.push(alkuGramPythonPluginSettingsController(context: context, pluginId: info.id, title: info.name))
            }))
        }
        items.append(ActionSheetButtonItem(title: alkuL("Проверка безопасности", "Safety Check", "安全检查", "فحص الأمان"), color: .accent, action: { [weak actionSheet] in
            actionSheet?.dismissAnimated()
            showScanReport(info)
        }))
        items.append(ActionSheetButtonItem(title: alkuL("Поделиться", "Share", "分享", "مشاركة"), color: .accent, action: { [weak actionSheet] in
            actionSheet?.dismissAnimated()
            sharePlugin(info)
        }))
        items.append(ActionSheetButtonItem(title: alkuL("Скопировать код", "Copy Code", "复制代码", "نسخ الرمز"), color: .accent, action: { [weak actionSheet] in
            actionSheet?.dismissAnimated()
            if let source = manager.source(id: info.id) {
                UIPasteboard.general.string = source
                showToast(alkuL("Код скопирован", "Code copied", "代码已复制", "تم نسخ الرمز"))
            }
        }))
        items.append(ActionSheetButtonItem(title: alkuL("Удалить плагин", "Delete Plugin", "删除插件", "حذف الإضافة"), color: .destructive, action: { [weak actionSheet] in
            actionSheet?.dismissAnimated()
            manager.remove(id: info.id)
            bump()
        }))
        actionSheet.setItemGroups([ActionSheetItemGroup(items: items), ActionSheetItemGroup(items: [
            ActionSheetButtonItem(title: presentationData.strings.Common_Cancel, color: .accent, font: .bold, action: { [weak actionSheet] in
                actionSheet?.dismissAnimated()
            })
        ])])
        controller?.present(actionSheet, in: .window(.root))
    }
    return controller
}
