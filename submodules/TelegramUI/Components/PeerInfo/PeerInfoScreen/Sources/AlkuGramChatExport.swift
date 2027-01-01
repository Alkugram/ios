import Foundation
import UIKit
import Display
import AccountContext
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import TelegramUIPreferences
import TelegramStringFormatting
import PresentationDataUtils
import UndoUI

// AlkuGram: "Export Chat" — the whole history of a chat as one self-contained HTML page (bubbles, day separators,
// replies, forwards, photos embedded as JPEG), over a fixed background that repeats as tiles and drifts slowly in a
// loop. Everything is inside the one file, so it opens in any browser and can be sent as is.

// 800 px is Telegram's own "y" size: it is usually stored already, and a phone screen shows no more of it.
private let alkuGramExportPhotoSide: CGFloat = 800.0
private let alkuGramExportPhotoTimeout: Double = 12.0
/// Photos fetched and encoded at once: one at a time spent most of an export waiting on single downloads.
private let alkuGramExportPhotoConcurrency = 6
private let alkuGramExportPageSize: Int32 = 100

/// The history from the server, oldest first. `progress` gets the number of messages loaded so far and the total.
private func alkuGramExportLoadHistory(context: AccountContext, peerId: EnginePeer.Id, progress: @escaping (Int, Int) -> Void) -> Signal<[EngineMessage], NoError> {
    return Signal { subscriber in
        let disposable = MetaDisposable()
        var collected: [EngineMessage.Id: EngineMessage] = [:]

        // `messages.getHistory` page by page, newest first, each one older than the oldest id so far.
        func page(offsetId: Int32) {
            disposable.set((context.engine.messages.alkuGramHistoryPage(peerId: peerId, offsetId: offsetId, limit: alkuGramExportPageSize)
            |> deliverOnMainQueue).start(next: { result in
                let previousCount = collected.count
                var oldestId: Int32?
                for message in result.messages where message.id.namespace == Namespaces.Message.Cloud {
                    collected[message.id] = message
                    oldestId = min(oldestId ?? message.id.id, message.id.id)
                }
                progress(collected.count, max(result.totalCount, collected.count))
                if let oldestId, oldestId > 1, collected.count > previousCount, collected.count < result.totalCount {
                    page(offsetId: oldestId)
                } else {
                    subscriber.putNext(collected.values.sorted(by: { $0.index < $1.index }))
                    subscriber.putCompletion()
                }
            }))
        }
        page(offsetId: 0)
        return disposable
    }
}

/// A photo of the message as a JPEG data URL, downloaded if it is not cached, at most `alkuGramExportPhotoSide` wide.
private func alkuGramExportImageData(context: AccountContext, message: EngineMessage, media: AnyMediaReference, representations: [TelegramMediaImageRepresentation], userContentType: MediaResourceUserContentType) -> Signal<String?, NoError> {
    // The smallest copy whose long side is enough for the page; `imageRepresentationLargerThan` wants both sides
    // larger, which a normal photo's 800x600 "y" never is, so it always fell back to the full-size original.
    let wanted = Int32(alkuGramExportPhotoSide * 0.85)
    let enough = representations.filter { max($0.dimensions.width, $0.dimensions.height) >= wanted }
    guard let representation = enough.min(by: { max($0.dimensions.width, $0.dimensions.height) < max($1.dimensions.width, $1.dimensions.height) }) ?? largestImageRepresentation(representations) else {
        return .single(nil)
    }
    let resource = EngineMediaResource(representation.resource)
    let fetch = context.engine.resources.fetch(reference: .media(media: media, resource: representation.resource), userLocation: .peer(message.id.peerId), userContentType: userContentType)
    |> ignoreValues
    |> `catch` { _ -> Signal<Never, NoError> in
        return .complete()
    }
    let data = context.engine.resources.data(resource: resource)
    |> filter { $0.isComplete }
    |> take(1)
    |> deliverOn(Queue.concurrentDefaultQueue())
    |> map { data -> String? in
        // ImageIO decodes straight to the reduced size, without the full-size bitmap and a redraw.
        guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: data.path) as CFURL, nil) else {
            return nil
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: Int(alkuGramExportPhotoSide)
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return nil
        }
        guard let jpeg = UIImage(cgImage: image).jpegData(compressionQuality: 0.7) else {
            return nil
        }
        return "data:image/jpeg;base64," + jpeg.base64EncodedString()
    }
    // The data signal answers once the photo is complete; the fetch runs beside it until then.
    let combined = Signal<String?, NoError> { subscriber in
        let fetchDisposable = fetch.start()
        let dataDisposable = data.start(next: { value in
            subscriber.putNext(value)
            subscriber.putCompletion()
        })
        return ActionDisposable {
            fetchDisposable.dispose()
            dataDisposable.dispose()
        }
    }
    return combined
    |> timeout(alkuGramExportPhotoTimeout, queue: Queue.concurrentDefaultQueue(), alternate: .single(nil))
}

private func alkuGramExportPhotos(context: AccountContext, messages: [EngineMessage], progress: @escaping (Int, Int) -> Void) -> Signal<[EngineMessage.Id: String], NoError> {
    var jobs: [(EngineMessage.Id, Signal<String?, NoError>)] = []
    for message in messages {
        for media in message.media {
            if let image = media as? TelegramMediaImage {
                jobs.append((message.id, alkuGramExportImageData(context: context, message: message, media: .message(message: MessageReference(message._asMessage()), media: image), representations: image.representations, userContentType: .image)))
                break
            } else if let file = media as? TelegramMediaFile, file.isVideo || file.isAnimated, !file.previewRepresentations.isEmpty {
                jobs.append((message.id, alkuGramExportImageData(context: context, message: message, media: .message(message: MessageReference(message._asMessage()), media: file), representations: file.previewRepresentations, userContentType: .image)))
                break
            }
        }
    }
    if jobs.isEmpty {
        return .single([:])
    }
    return Signal { subscriber in
        let disposables = DisposableSet()
        var result: [EngineMessage.Id: String] = [:]
        var next = 0
        var done = 0
        var finished = false
        // Up to `alkuGramExportPhotoConcurrency` jobs at once; each one that ends starts the next. All on the main queue.
        func startNext() {
            guard !finished else {
                return
            }
            if done >= jobs.count {
                finished = true
                subscriber.putNext(result)
                subscriber.putCompletion()
                return
            }
            guard next < jobs.count else {
                return
            }
            let (id, signal) = jobs[next]
            next += 1
            disposables.add((signal |> deliverOnMainQueue).start(next: { value in
                if let value {
                    result[id] = value
                }
            }, completed: {
                done += 1
                progress(done, jobs.count)
                startNext()
            }))
        }
        Queue.mainQueue().async {
            for _ in 0 ..< min(alkuGramExportPhotoConcurrency, jobs.count) {
                startNext()
            }
        }
        return disposables
    }
}

private func alkuGramHTMLEscape(_ text: String) -> String {
    var result = ""
    result.reserveCapacity(text.count)
    for character in text {
        switch character {
        case "&":
            result += "&amp;"
        case "<":
            result += "&lt;"
        case ">":
            result += "&gt;"
        case "\"":
            result += "&quot;"
        case "\n":
            result += "<br>"
        default:
            result.append(character)
        }
    }
    return result
}

private func alkuGramSafeURL(_ url: String) -> String? {
    let lower = url.lowercased()
    if lower.hasPrefix("http://") || lower.hasPrefix("https://") || lower.hasPrefix("tg://") || lower.hasPrefix("mailto:") {
        return url
    }
    if !lower.contains(":") {
        return "https://" + url
    }
    return nil
}

/// Message text with its formatting: bold, italic, code, links and the like. Overlapping entities keep the order they
/// open in; the browser closes any left open at the end of the text.
private func alkuGramFormattedText(_ text: String, entities: [MessageTextEntity]) -> String {
    let utf16 = Array(text.utf16)
    if entities.isEmpty {
        return alkuGramHTMLEscape(text)
    }
    var opens: [Int: [String]] = [:]
    var closes: [Int: [String]] = [:]
    for entity in entities.sorted(by: { $0.range.lowerBound < $1.range.lowerBound || ($0.range.lowerBound == $1.range.lowerBound && $0.range.count > $1.range.count) }) {
        let lower = max(0, min(utf16.count, entity.range.lowerBound))
        let upper = max(lower, min(utf16.count, entity.range.upperBound))
        if lower == upper {
            continue
        }
        let tags: (String, String)?
        switch entity.type {
        case .Bold:
            tags = ("<b>", "</b>")
        case .Italic:
            tags = ("<i>", "</i>")
        case .Underline:
            tags = ("<u>", "</u>")
        case .Strikethrough:
            tags = ("<s>", "</s>")
        case .Code:
            tags = ("<code>", "</code>")
        case .Pre:
            tags = ("<pre>", "</pre>")
        case .Spoiler:
            tags = ("<span class=\"spoiler\" onclick=\"this.classList.add('shown')\">", "</span>")
        case .BlockQuote:
            tags = ("<blockquote>", "</blockquote>")
        case let .TextUrl(url):
            if let url = alkuGramSafeURL(url) {
                tags = ("<a href=\"\(alkuGramHTMLEscape(url))\" target=\"_blank\" rel=\"noopener\">", "</a>")
            } else {
                tags = nil
            }
        case .Url:
            let value = String(utf16CodeUnits: Array(utf16[lower ..< upper]), count: upper - lower)
            if let url = alkuGramSafeURL(value) {
                tags = ("<a href=\"\(alkuGramHTMLEscape(url))\" target=\"_blank\" rel=\"noopener\">", "</a>")
            } else {
                tags = nil
            }
        case .Email:
            let value = String(utf16CodeUnits: Array(utf16[lower ..< upper]), count: upper - lower)
            tags = ("<a href=\"mailto:\(alkuGramHTMLEscape(value))\">", "</a>")
        case .Mention:
            let value = String(utf16CodeUnits: Array(utf16[lower ..< upper]), count: upper - lower)
            tags = ("<a href=\"https://t.me/\(alkuGramHTMLEscape(String(value.dropFirst())))\" target=\"_blank\" rel=\"noopener\">", "</a>")
        default:
            tags = nil
        }
        if let (open, close) = tags {
            opens[lower, default: []].append(open)
            closes[upper, default: []].insert(close, at: 0)
        }
    }
    var result = ""
    var chunkStart = 0
    func flush(_ end: Int) {
        if end > chunkStart {
            result += alkuGramHTMLEscape(String(utf16CodeUnits: Array(utf16[chunkStart ..< end]), count: end - chunkStart))
        }
        chunkStart = end
    }
    let boundaries = Set(opens.keys).union(closes.keys).sorted()
    for boundary in boundaries {
        flush(boundary)
        result += (closes[boundary] ?? []).joined()
        result += (opens[boundary] ?? []).joined()
    }
    flush(utf16.count)
    return result
}

private func alkuGramDurationString(_ seconds: Double?) -> String {
    let total = Int(seconds ?? 0.0)
    return String(format: "%d:%02d", total / 60, total % 60)
}

private func alkuGramSizeString(_ size: Int64?) -> String {
    guard let size, size > 0 else {
        return ""
    }
    return ByteCountFormatter.string(fromByteCount: size, countStyle: .file)
}

/// A stable colour per author, from Telegram's name colour palette.
private func alkuGramAuthorColor(_ peerId: EnginePeer.Id) -> String {
    let colors = ["#e17076", "#eda86c", "#a695e7", "#7bc862", "#6ec9cb", "#65aadd", "#ee7aae"]
    return colors[Int(UInt64(bitPattern: peerId.id._internalGetInt64Value()) % UInt64(colors.count))]
}

private func alkuGramExportHTML(context: AccountContext, peer: EnginePeer, messages: [EngineMessage], photos: [EngineMessage.Id: String], presentationData: PresentationData, background: String?) -> String {
    let strings = presentationData.strings
    let nameOrder = presentationData.nameDisplayOrder
    let accountPeerId = context.account.peerId
    let contentSettings = context.currentContentSettings.with { $0 }
    let isChannel: Bool
    if case let .channel(channel) = peer, case .broadcast = channel.info {
        isChannel = true
    } else {
        isChannel = false
    }
    let isGroup: Bool
    switch peer {
    case .legacyGroup:
        isGroup = true
    case let .channel(channel):
        if case .group = channel.info {
            isGroup = true
        } else {
            isGroup = false
        }
    default:
        isGroup = false
    }

    let locale = Locale(identifier: alkuL("ru_RU", "en_US", "en_US", "en_US"))
    let dayFormatter = DateFormatter()
    dayFormatter.locale = locale
    dayFormatter.dateFormat = "d MMMM yyyy"
    let timeFormatter = DateFormatter()
    timeFormatter.locale = locale
    timeFormatter.dateFormat = "HH:mm"
    let fullFormatter = DateFormatter()
    fullFormatter.locale = locale
    fullFormatter.dateStyle = .long
    fullFormatter.timeStyle = .short

    let title = peer.displayTitle(strings: strings, displayOrder: nameOrder)
    var body = ""
    var lastDay = ""
    var lastAuthor: EnginePeer.Id?
    var lastTimestamp: Int32 = 0
    let messageById = Dictionary(messages.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

    for message in messages {
        let date = Date(timeIntervalSince1970: Double(message.timestamp))
        let day = dayFormatter.string(from: date)
        if day != lastDay {
            body += "<div class=\"day\"><span>\(alkuGramHTMLEscape(day))</span></div>\n"
            lastDay = day
            lastAuthor = nil
        }

        if message.media.contains(where: { $0 is TelegramMediaAction }) {
            let text = plainServiceMessageString(strings: strings, nameDisplayOrder: nameOrder, dateTimeFormat: presentationData.dateTimeFormat, message: message, accountPeerId: accountPeerId, forChatList: false, forForumOverview: false)?.text ?? ""
            if !text.isEmpty {
                body += "<div class=\"service\"><span>\(alkuGramHTMLEscape(text))</span></div>\n"
            }
            lastAuthor = nil
            continue
        }

        let outgoing = !isChannel && !message.flags.contains(.Incoming)
        let authorId = message.author?.id ?? message.id.peerId
        let continues = lastAuthor == authorId && message.timestamp - lastTimestamp < 5 * 60
        lastAuthor = authorId
        lastTimestamp = message.timestamp

        var bubble = ""
        if (isGroup || isChannel) && !outgoing && !continues, let author = message.author {
            bubble += "<div class=\"author\" style=\"color:\(alkuGramAuthorColor(author.id))\">\(alkuGramHTMLEscape(author.displayTitle(strings: strings, displayOrder: nameOrder)))</div>"
        }
        if let forwardInfo = message.forwardInfo {
            let source = forwardInfo.author.flatMap { EnginePeer($0).displayTitle(strings: strings, displayOrder: nameOrder) } ?? forwardInfo.authorSignature ?? alkuL("скрытый пользователь", "a hidden user", "隐藏用户", "مستخدم مخفي")
            bubble += "<div class=\"forward\">\(alkuL("Переслано от", "Forwarded from", "转发自", "أُعيد توجيهه من")) <b>\(alkuGramHTMLEscape(source))</b></div>"
        }
        for attribute in message.attributes {
            if let reply = attribute as? ReplyMessageAttribute {
                let target = messageById[reply.messageId] ?? message.associatedMessages[reply.messageId].flatMap(EngineMessage.init)
                var replyAuthor = ""
                var replyText = alkuL("Сообщение", "Message", "消息", "رسالة")
                if let target {
                    replyAuthor = target.author?.displayTitle(strings: strings, displayOrder: nameOrder) ?? ""
                    let description = descriptionStringForMessage(contentSettings: contentSettings, message: target, strings: strings, nameDisplayOrder: nameOrder, dateTimeFormat: presentationData.dateTimeFormat, accountPeerId: accountPeerId).0.string
                    replyText = String(description.prefix(120))
                }
                let link = messageById[reply.messageId] != nil ? " href=\"#m\(reply.messageId.id)\"" : ""
                bubble += "<a class=\"reply\"\(link)><b>\(alkuGramHTMLEscape(replyAuthor))</b><span>\(alkuGramHTMLEscape(replyText))</span></a>"
                break
            }
        }

        var mediaHTML = ""
        for media in message.media {
            if media is TelegramMediaImage {
                if let photo = photos[message.id] {
                    mediaHTML += "<img class=\"photo\" loading=\"lazy\" src=\"\(photo)\" onclick=\"zoom(this)\">"
                } else {
                    mediaHTML += "<div class=\"file\">🖼 \(alkuL("Фото", "Photo", "照片", "صورة"))</div>"
                }
            } else if let file = media as? TelegramMediaFile {
                if file.isSticker || file.isAnimatedSticker || file.isVideoSticker {
                    var emoji = "🙂"
                    for attribute in file.attributes {
                        if case let .Sticker(displayText, _, _) = attribute, !displayText.isEmpty {
                            emoji = displayText
                        }
                    }
                    mediaHTML += "<div class=\"sticker\">\(alkuGramHTMLEscape(emoji))</div>"
                } else if file.isInstantVideo {
                    mediaHTML += "<div class=\"file\">⏺ \(alkuL("Видеосообщение", "Video message", "视频消息", "رسالة فيديو")) · \(alkuGramDurationString(file.duration))</div>"
                } else if file.isVoice {
                    mediaHTML += "<div class=\"file\">🎤 \(alkuL("Голосовое сообщение", "Voice message", "语音消息", "رسالة صوتية")) · \(alkuGramDurationString(file.duration))</div>"
                } else if file.isVideo || file.isAnimated {
                    if let preview = photos[message.id] {
                        mediaHTML += "<div class=\"video\"><img class=\"photo\" loading=\"lazy\" src=\"\(preview)\"><span>▶ \(file.isAnimated ? "GIF" : alkuGramDurationString(file.duration))</span></div>"
                    } else {
                        mediaHTML += "<div class=\"file\">🎬 \(file.isAnimated ? "GIF" : alkuL("Видео", "Video", "视频", "فيديو")) · \(alkuGramDurationString(file.duration))</div>"
                    }
                } else if file.isMusic {
                    mediaHTML += "<div class=\"file\">🎵 \(alkuGramHTMLEscape(file.fileName ?? alkuL("Аудио", "Audio", "音频", "صوت"))) · \(alkuGramDurationString(file.duration))</div>"
                } else {
                    mediaHTML += "<div class=\"file\">📄 \(alkuGramHTMLEscape(file.fileName ?? alkuL("Файл", "File", "文件", "ملف"))) <small>\(alkuGramSizeString(file.size))</small></div>"
                }
            } else if !(media is TelegramMediaWebpage) {
                let description = descriptionStringForMessage(contentSettings: contentSettings, message: message, strings: strings, nameDisplayOrder: nameOrder, dateTimeFormat: presentationData.dateTimeFormat, accountPeerId: accountPeerId).0.string
                if !description.isEmpty && description != message.text {
                    mediaHTML += "<div class=\"file\">\(alkuGramHTMLEscape(description))</div>"
                }
            }
        }
        bubble += mediaHTML

        if !message.text.isEmpty {
            var entities: [MessageTextEntity] = []
            for attribute in message.attributes {
                if let attribute = attribute as? TextEntitiesMessageAttribute {
                    entities = attribute.entities
                }
            }
            bubble += "<div class=\"text\">\(alkuGramFormattedText(message.text, entities: entities))</div>"
        }

        var meta = timeFormatter.string(from: date)
        if message.attributes.contains(where: { $0 is EditedMessageAttribute }) {
            meta = alkuL("изм. ", "edited ", "已编辑 ", "معدّل ") + meta
        }
        bubble += "<div class=\"meta\" title=\"\(alkuGramHTMLEscape(fullFormatter.string(from: date)))\">\(meta)</div>"

        let classes = ["msg", outgoing ? "out" : "in", continues ? "cont" : "", mediaHTML.isEmpty ? "" : "has-media", message.text.isEmpty && !mediaHTML.isEmpty ? "media-only" : ""].filter { !$0.isEmpty }.joined(separator: " ")
        body += "<div class=\"\(classes)\" id=\"m\(message.id.id)\"><div class=\"bubble\">\(bubble)</div></div>\n"
    }

    let backgroundCSS: String
    if let background {
        backgroundCSS = "body::before { content: \"\"; position: fixed; inset: -360px; z-index: -1; background-image: url(\(background)); background-repeat: repeat; background-size: 360px auto; animation: drift 90s linear infinite; will-change: transform; pointer-events: none; }"
    } else {
        backgroundCSS = ""
    }

    let subtitle = alkuL("Экспорт AlkuGram · \(messages.count) сообщений · \(fullFormatter.string(from: Date()))", "AlkuGram export · \(messages.count) messages · \(fullFormatter.string(from: Date()))", "AlkuGram 导出 · \(messages.count) 条消息 · \(fullFormatter.string(from: Date()))", "تصدير AlkuGram · \(messages.count) رسالة · \(fullFormatter.string(from: Date()))")

    return """
    <!doctype html>
    <html lang="\(alkuL("ru", "en", "en", "en"))">
    <head>
    <meta charset="utf-8">
    <meta name="viewport" content="width=device-width, initial-scale=1">
    <title>\(alkuGramHTMLEscape(title))</title>
    <style>
    :root { --in: rgba(255,255,255,0.94); --out: rgba(222,240,255,0.96); --fg: #1c1c1e; --muted: #6e6e73; --accent: #2a8bf2; --chip: rgba(0,0,0,0.38); --header: rgba(255,255,255,0.82); }
    @media (prefers-color-scheme: dark) { :root { --in: rgba(36,36,40,0.94); --out: rgba(43,82,120,0.96); --fg: #f2f2f7; --muted: #a1a1a6; --accent: #6ab3f3; --chip: rgba(0,0,0,0.5); --header: rgba(28,28,30,0.82); } }
    * { box-sizing: border-box; }
    html, body { margin: 0; }
    body { color: var(--fg); font: 15px/1.38 -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, sans-serif; background: #f6e9ea; min-height: 100vh; }
    \(backgroundCSS)
    /* Only the rows on screen are laid out and painted: a page of thousands of bubbles opens at once. */
    .msg, .day, .service { content-visibility: auto; contain-intrinsic-size: auto 56px; }
    @keyframes drift { from { transform: translate3d(0, 0, 0); } to { transform: translate3d(360px, 640px, 0); } }
    @media (prefers-reduced-motion: reduce) { body::before { animation: none; } }
    header { position: sticky; top: 0; z-index: 2; padding: 12px 16px; text-align: center; background: var(--header); -webkit-backdrop-filter: blur(18px); backdrop-filter: blur(18px); box-shadow: 0 1px 0 rgba(0,0,0,0.08); }
    header h1 { margin: 0; font-size: 17px; font-weight: 600; }
    header p { margin: 2px 0 0; font-size: 12px; color: var(--muted); }
    main { max-width: 760px; margin: 0 auto; padding: 8px 10px 40px; }
    .day, .service { text-align: center; margin: 14px 0 8px; }
    .day span, .service span { display: inline-block; padding: 3px 10px; border-radius: 12px; background: var(--chip); color: #fff; font-size: 13px; font-weight: 500; }
    .service span { font-weight: 400; max-width: 80%; }
    .msg { display: flex; margin-top: 6px; }
    .msg.cont { margin-top: 2px; }
    .msg.out { justify-content: flex-end; }
    .bubble { position: relative; max-width: min(78%, 520px); padding: 6px 10px 6px; border-radius: 18px; background: var(--in); box-shadow: 0 1px 1px rgba(0,0,0,0.12); overflow-wrap: anywhere; }
    .out .bubble { background: var(--out); }
    .in:not(.cont) .bubble { border-bottom-left-radius: 6px; }
    .out:not(.cont) .bubble { border-bottom-right-radius: 6px; }
    .has-media .bubble { padding: 4px 4px 6px; }
    .has-media .bubble > .text, .has-media .bubble > .author, .has-media .bubble > .forward, .has-media .bubble > .reply, .has-media .bubble > .meta { margin-left: 6px; margin-right: 6px; }
    .author { font-weight: 600; font-size: 14px; margin-bottom: 2px; }
    .forward { font-size: 13px; color: var(--accent); margin-bottom: 3px; }
    .reply { display: block; border-left: 3px solid var(--accent); background: rgba(42,139,242,0.1); border-radius: 6px; padding: 3px 8px; margin: 2px 0 5px; text-decoration: none; color: inherit; font-size: 13px; }
    .reply b { display: block; color: var(--accent); }
    .reply span { display: block; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; color: var(--muted); }
    .text a { color: var(--accent); }
    .text code { font: 13px ui-monospace, Menlo, monospace; background: rgba(127,127,127,0.15); padding: 0 4px; border-radius: 4px; }
    .text pre { font: 13px ui-monospace, Menlo, monospace; background: rgba(127,127,127,0.15); padding: 8px; border-radius: 8px; white-space: pre-wrap; margin: 4px 0; }
    .text blockquote { margin: 4px 0; padding: 2px 8px; border-left: 3px solid var(--accent); }
    .spoiler { background: var(--muted); color: transparent; border-radius: 4px; cursor: pointer; }
    .spoiler.shown { background: none; color: inherit; }
    .meta { float: right; margin: 6px 0 -2px 10px; font-size: 11px; color: var(--muted); }
    .photo { display: block; max-width: 100%; max-height: 420px; border-radius: 14px; cursor: zoom-in; }
    .video { position: relative; }
    .video span { position: absolute; left: 8px; top: 8px; background: rgba(0,0,0,0.5); color: #fff; font-size: 12px; padding: 1px 7px; border-radius: 10px; }
    .file { padding: 6px 8px; border-radius: 12px; background: rgba(127,127,127,0.12); margin: 2px 0; }
    .file small { color: var(--muted); }
    .sticker { font-size: 64px; line-height: 1.1; padding: 2px 4px; }
    .media-only.has-media .bubble:has(.sticker) { background: none; box-shadow: none; }
    #zoom { position: fixed; inset: 0; z-index: 5; display: none; align-items: center; justify-content: center; background: rgba(0,0,0,0.86); cursor: zoom-out; }
    #zoom img { max-width: 96vw; max-height: 96vh; border-radius: 8px; }
    footer { text-align: center; font-size: 12px; color: var(--muted); padding: 0 0 24px; }
    </style>
    </head>
    <body>
    <header><h1>\(alkuGramHTMLEscape(title))</h1><p>\(alkuGramHTMLEscape(subtitle))</p></header>
    <main>
    \(body)
    </main>
    <footer>AlkuGram</footer>
    <div id="zoom" onclick="this.style.display='none'"><img alt=""></div>
    <script>
    function zoom(img) { var z = document.getElementById('zoom'); z.firstChild.src = img.src; z.style.display = 'flex'; }
    window.scrollTo(0, document.body.scrollHeight);
    </script>
    </body>
    </html>
    """
}

private func alkuGramExportFileName(_ title: String) -> String {
    let forbidden = CharacterSet(charactersIn: "/\\?%*|\"<>:")
    let cleaned = title.components(separatedBy: forbidden).joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
    return (cleaned.isEmpty ? "Chat" : String(cleaned.prefix(60))) + ".html"
}

extension PeerInfoScreenNode {
    func alkuGramExportChat() {
        guard let controller = self.controller else {
            return
        }
        let presentationData = self.presentationData
        let actionSheet = ActionSheetController(presentationData: presentationData)
        let start: (Bool) -> Void = { [weak self] includePhotos in
            self?.alkuGramRunChatExport(includePhotos: includePhotos)
        }
        actionSheet.setItemGroups([
            ActionSheetItemGroup(items: [
                ActionSheetTextItem(title: alkuL("Вся переписка одной HTML-страницей: открывается в любом браузере, фон закреплён и повторяется.", "The whole conversation as one HTML page: it opens in any browser, over a fixed repeating background.", "整段对话导出为单一 HTML 页面：可在任意浏览器打开，固定重复背景。", "المحادثة كاملة كصفحة HTML واحدة: تفتح في أي متصفح، بخلفية ثابتة متكررة.")),
                ActionSheetButtonItem(title: alkuL("С фотографиями", "With Photos", "含照片", "مع صور"), color: .accent, action: { [weak actionSheet] in
                    actionSheet?.dismissAnimated()
                    start(true)
                }),
                ActionSheetButtonItem(title: alkuL("Только текст", "Text Only", "仅文本", "نص فقط"), color: .accent, action: { [weak actionSheet] in
                    actionSheet?.dismissAnimated()
                    start(false)
                })
            ]),
            ActionSheetItemGroup(items: [
                ActionSheetButtonItem(title: presentationData.strings.Common_Cancel, color: .accent, font: .bold, action: { [weak actionSheet] in
                    actionSheet?.dismissAnimated()
                })
            ])
        ])
        controller.present(actionSheet, in: .window(.root))
    }

    private func alkuGramRunChatExport(includePhotos: Bool) {
        alkuGramStartChatExport(context: self.context, peerId: self.chatLocation.peerId ?? self.peerId, includePhotos: includePhotos, presentationData: self.presentationData)
    }
}

/// Runs on its own, like Restore conversations: a bar at the bottom of the window shows the progress, the app can be
/// used (and left) meanwhile, and the finished file is shared from the bar's button.
private func alkuGramStartChatExport(context: AccountContext, peerId: EnginePeer.Id, includePhotos: Bool, presentationData: PresentationData) {
    let signal = Signal<AlkuGramBackgroundTaskEvent, NoError> { subscriber in
        let disposable = MetaDisposable()
        let historyShare = includePhotos ? 0.5 : 0.9
        let lastReport = Atomic<Double>(value: 0.0)
        func report(_ fraction: Double, _ text: String, force: Bool = false) {
            // Progress arrives per message; the bar needs a few updates a second at most.
            let now = CFAbsoluteTimeGetCurrent()
            if !force && now - lastReport.with({ $0 }) < 0.2 {
                return
            }
            let _ = lastReport.swap(now)
            subscriber.putNext(.progress(fraction: fraction, text: text))
        }

        let background: String? = UIImage(bundleImageName: "AlkuGram/ExportBackground")?.jpegData(compressionQuality: 0.8).flatMap { "data:image/jpeg;base64," + $0.base64EncodedString() }

        let work = context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId))
        |> mapToSignal { peer -> Signal<(EnginePeer, String)?, NoError> in
            guard let peer else {
                return .single(nil)
            }
            return alkuGramExportLoadHistory(context: context, peerId: peerId, progress: { loaded, total in
                report(historyShare * Double(loaded) / Double(max(1, total)), alkuL("Сообщения: \(loaded) из \(total)", "Messages: \(loaded) of \(total)", "消息：\(loaded) / \(total)", "الرسائل: \(loaded) من \(total)"))
            })
            |> mapToSignal { messages -> Signal<(EnginePeer, String)?, NoError> in
                #if ALKUGRAM_APPSTORE
                // A message whose author restricted saving stays out of the file.
                let messages = messages.filter { !$0._asMessage().isCopyProtected() }
                #endif
                let photos: Signal<[EngineMessage.Id: String], NoError> = includePhotos ? alkuGramExportPhotos(context: context, messages: messages, progress: { done, total in
                    report(historyShare + 0.45 * Double(done) / Double(max(1, total)), alkuL("Фото: \(done) из \(total)", "Photos: \(done) of \(total)", "照片：\(done) / \(total)", "الصور: \(done) من \(total)"))
                }) : .single([:])
                return photos
                |> deliverOn(Queue.concurrentDefaultQueue())
                |> map { photos -> (EnginePeer, String)? in
                    report(0.96, alkuL("Собираю страницу…", "Building the page…", "正在构建页面…", "جارٍ إنشاء الصفحة…"), force: true)
                    return (peer, alkuGramExportHTML(context: context, peer: peer, messages: messages, photos: photos, presentationData: presentationData, background: background))
                }
            }
        }

        disposable.set(work.start(next: { result in
            guard let (peer, html) = result else {
                subscriber.putNext(.failed(text: alkuL("Не удалось загрузить переписку.", "Couldn't load the conversation.", "无法加载对话。", "تعذّر تحميل المحادثة.")))
                subscriber.putCompletion()
                return
            }
            let directory = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("AlkuGramExport", isDirectory: true)
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let title = peer.displayTitle(strings: presentationData.strings, displayOrder: presentationData.nameDisplayOrder)
            let url = directory.appendingPathComponent(alkuGramExportFileName(title))
            do {
                try html.data(using: .utf8)?.write(to: url, options: .atomic)
            } catch {
                subscriber.putNext(.failed(text: alkuL("Не удалось сохранить файл.", "Couldn't save the file.", "无法保存文件。", "تعذّر حفظ الملف.")))
                subscriber.putCompletion()
                return
            }
            // Into Saved Messages: from there the user forwards it, saves it to Files or opens it.
            let fileSize = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int64) ?? nil
            let fileId = Int64.random(in: Int64.min ... Int64.max)
            let file = TelegramMediaFile(fileId: EngineMedia.Id(namespace: Namespaces.Media.LocalFile, id: fileId), partialReference: nil, resource: LocalFileReferenceMediaResource(localFilePath: url.path, randomId: fileId), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "text/html", size: fileSize, attributes: [.FileName(fileName: url.lastPathComponent)], alternativeRepresentations: [])
            let message: EnqueueMessage = .message(text: alkuL("Экспорт чата «\(title)»", "Chat export “\(title)”", "聊天导出「\(title)」", "تصدير الدردشة «\(title)»"), attributes: [], inlineStickers: [:], mediaReference: .standalone(media: file), threadId: nil, replyToMessageId: nil, replyToStoryId: nil, localGroupingKey: nil, correlationId: nil, bubbleUpEmojiOrStickersets: [])
            let _ = enqueueMessages(account: context.account, peerId: context.account.peerId, messages: [message]).startStandalone()
            subscriber.putNext(.finished(text: alkuL("«\(title)» отправлен в Избранное", "“\(title)” sent to Saved Messages", "「\(title)」已发送到收藏", "تم إرسال «\(title)» إلى الرسائل المحفوظة"), actionTitle: alkuL("Открыть", "Open", "打开", "فتح"), action: {
                context.sharedContext.navigateToChat(accountId: context.account.id, peerId: context.account.peerId, messageId: nil)
            }))
            subscriber.putCompletion()
        }))
        return disposable
    }
    AlkuGramBulkTask.runBackground(context: context, title: alkuL("Экспорт чата", "Chat export", "聊天导出", "تصدير المحادثة"), initialText: alkuL("Загружаю сообщения…", "Loading messages…", "正在加载消息…", "جارٍ تحميل الرسائل…"), signal: signal)
}
