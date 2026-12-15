import SwiftUI
import WidgetKit
import ActivityKit
import AlkuGramLiveActivityAttributes

private let accent = Color(red: 0.16, green: 0.48, blue: 1.0)

private func formatBytes(_ value: Int64) -> String {
    let formatter = ByteCountFormatter()
    formatter.countStyle = .file
    formatter.allowedUnits = [.useKB, .useMB, .useGB]
    return formatter.string(fromByteCount: value)
}

private func formatSeconds(_ value: Int) -> String {
    if value >= 3600 {
        return String(format: "%d:%02d:%02d", value / 3600, (value % 3600) / 60, value % 60)
    }
    return String(format: "%d:%02d", value / 60, value % 60)
}

private enum AlkuLiveLanguage {
    case ru, en, zh, ar

    init(state: AlkuGramActivityContentState) {
        switch state.uiLanguage {
        case "en":
            self = .en
        case "zh":
            self = .zh
        case "ar":
            self = .ar
        case "ru":
            self = .ru
        default:
            self = (state.isEnglish ?? false) ? .en : .ru
        }
    }

    func text(_ ru: String, _ en: String, _ zh: String, _ ar: String) -> String {
        switch self {
        case .en:
            return en
        case .zh:
            return zh
        case .ar:
            return ar
        case .ru:
            return ru
        }
    }
}

private func filesText(_ count: Int, language: AlkuLiveLanguage) -> String {
    switch language {
    case .en:
        return count == 1 ? "1 file" : "\(count) files"
    case .zh:
        return "\(count) 个文件"
    case .ar:
        return count == 1 ? "ملف واحد" : "\(count) ملفات"
    case .ru:
        break
    }
    let mod10 = count % 10
    let mod100 = count % 100
    if mod10 == 1 && mod100 != 11 {
        return "\(count) файл"
    } else if (2...4).contains(mod10) && !(12...14).contains(mod100) {
        return "\(count) файла"
    } else {
        return "\(count) файлов"
    }
}

@available(iOS 16.2, *)
private struct TransferRow: View {
    let icon: String
    let title: String
    let transfer: AlkuGramActivityTransfer
    let cancel: URL?
    let language: AlkuLiveLanguage

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Image(systemName: icon).foregroundColor(accent)
                Text("\(title): \(filesText(self.transfer.count, language: self.language))").font(.system(size: 14, weight: .semibold))
                Spacer(minLength: 4)
                Text("\(Int((self.transfer.progress * 100.0).rounded()))%").font(.system(size: 14, weight: .semibold).monospacedDigit())
                if let cancel {
                    Link(destination: cancel) {
                        Image(systemName: "xmark.circle.fill").foregroundColor(.secondary)
                    }
                }
            }
            ProgressView(value: min(1.0, max(0.0, self.transfer.progress))).tint(accent)
            HStack(spacing: 8) {
                if let speed = self.transfer.bytesPerSecond, speed > 0 {
                    Text(self.language.text("\(formatBytes(speed))/с", "\(formatBytes(speed))/s", "\(formatBytes(speed))/秒", "\(formatBytes(speed))/ث"))
                }
                if let secondsLeft = self.transfer.secondsLeft {
                    Text(self.language.text("осталось ~\(formatSeconds(secondsLeft))", "~\(formatSeconds(secondsLeft)) left", "剩余 ~\(formatSeconds(secondsLeft))", "متبقٍ ~\(formatSeconds(secondsLeft))"))
                }
            }
            .font(.system(size: 12).monospacedDigit())
            .foregroundColor(.secondary)
        }
    }
}

#if !ALKUGRAM_APPSTORE
@available(iOS 16.2, *)
private struct ChatActivityRow: View {
    let activity: AlkuGramActivityChat
    let language: AlkuLiveLanguage

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "keyboard").foregroundColor(accent)
            VStack(alignment: .leading, spacing: 1) {
                Text(self.activity.text).font(.system(size: 14, weight: .semibold))
                Text(self.activity.additionalCount > 0 ? self.language.text("\(self.activity.chatTitle) и ещё \(self.activity.additionalCount)", "\(self.activity.chatTitle) and \(self.activity.additionalCount) more", "\(self.activity.chatTitle) 及其他 \(self.activity.additionalCount) 个", "\(self.activity.chatTitle) و\(self.activity.additionalCount) أخرى") : self.activity.chatTitle)
                    .font(.system(size: 12)).foregroundColor(.secondary).lineLimit(1)
            }
            Spacer(minLength: 4)
            Text(self.activity.since, style: .timer).font(.system(size: 13).monospacedDigit()).foregroundColor(.secondary).frame(maxWidth: 64, alignment: .trailing)
            Link(destination: AlkuGramActivityLink.stopActivity.url) {
                Image(systemName: "stop.circle.fill").foregroundColor(.secondary)
            }
        }
    }
}
#endif

@available(iOS 16.2, *)
private struct MessageRow: View {
    let message: AlkuGramActivityMessage
    let language: AlkuLiveLanguage

    var body: some View {
        Link(destination: self.message.url) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "bubble.left.fill").foregroundColor(accent).font(.system(size: 15))
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 4) {
                        Text(self.message.title).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                        Spacer(minLength: 4)
                        Text(self.message.date, style: .time).font(.system(size: 12)).foregroundColor(.secondary)
                    }
                    Text(self.message.text).font(.system(size: 14)).lineLimit(2)
                    if self.message.count > 1 {
                        Text(self.language.text("ещё \(self.message.count - 1)", "+\(self.message.count - 1) more", "还有 \(self.message.count - 1) 条", "و\(self.message.count - 1) أخرى"))
                            .font(.system(size: 12)).foregroundColor(.secondary)
                    }
                }
            }
        }
    }
}

#if !ALKUGRAM_APPSTORE
@available(iOS 16.2, *)
private struct TogglePill: View {
    let title: String
    let isOn: Bool
    let link: AlkuGramActivityLink

    var body: some View {
        Link(destination: self.link.url) {
            Text(self.title)
                .font(.system(size: 12, weight: .semibold))
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .frame(maxWidth: .infinity)
                .background(self.isOn ? accent : Color.gray.opacity(0.3))
                .foregroundColor(.white)
                .clipShape(Capsule())
        }
    }
}

@available(iOS 16.2, *)
private struct TogglesRow: View {
    let state: AlkuGramActivityContentState

    var body: some View {
        HStack(spacing: 6) {
            let language = AlkuLiveLanguage(state: self.state)
            TogglePill(title: "Spy", isOn: self.state.spyMode ?? false, link: .toggleSpy)
            TogglePill(title: language.text("Невидимка", "Ghost", "隐身", "شبح"), isOn: self.state.ghostMode ?? false, link: .toggleGhost)
            TogglePill(title: language.text("В сети", "Online", "在线", "متصل"), isOn: self.state.alwaysOnline ?? false, link: .toggleOnline)
        }
    }
}
#endif

@available(iOS 16.2, *)
private struct StatusRow: View {
    let state: AlkuGramActivityContentState

    var body: some View {
        HStack(spacing: 8) {
            if let connection = self.state.connection {
                HStack(spacing: 4) {
                    Circle().fill((self.state.isConnected ?? (connection == "В сети")) ? Color.green : Color.orange).frame(width: 7, height: 7)
                    Text(connection)
                }
            }
            if let since = self.state.backgroundSince, self.state.connection != nil {
                HStack(spacing: 3) {
                    Text(AlkuLiveLanguage(state: self.state).text("в фоне", "in background", "在后台", "في الخلفية"))
                    Text(since, style: .timer).monospacedDigit()
                }
            }
            Spacer(minLength: 0)
            if let unread = self.state.unreadCount, unread > 0 {
                HStack(spacing: 3) {
                    Image(systemName: "bubble.left.fill").foregroundColor(accent)
                    Text("\(unread)").monospacedDigit()
                }
            }
        }
        .font(.system(size: 12, weight: .medium))
        .foregroundColor(.secondary)
    }
}

@available(iOS 16.2, *)
private struct BlocksView: View {
    let state: AlkuGramActivityContentState

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            let language = AlkuLiveLanguage(state: self.state)
            if let message = self.state.message {
                MessageRow(message: message, language: language)
            }
            if let uploads = self.state.uploads {
                TransferRow(icon: "arrow.up.circle.fill", title: language.text("Отправка", "Uploading", "正在发送", "جارٍ الإرسال"), transfer: uploads, cancel: AlkuGramActivityLink.cancelUploads.url, language: language)
            }
            if let downloads = self.state.downloads {
                TransferRow(icon: "arrow.down.circle.fill", title: language.text("Загрузка", "Downloading", "正在下载", "جارٍ التنزيل"), transfer: downloads, cancel: nil, language: language)
            }
            #if !ALKUGRAM_APPSTORE
            if let activity = self.state.chatActivity {
                ChatActivityRow(activity: activity, language: language)
            }
            #endif
            if self.state.connection != nil || (self.state.unreadCount ?? 0) > 0 {
                StatusRow(state: self.state)
            }
            #if !ALKUGRAM_APPSTORE
            if self.state.spyMode != nil {
                TogglesRow(state: self.state)
            }
            #endif
        }
    }
}

@available(iOS 16.2, *)
private func compactIcon(_ state: AlkuGramActivityContentState) -> String {
    if state.message != nil && state.uploads == nil && state.downloads == nil {
        return "bubble.left.fill"
    }
    if state.uploads != nil {
        return "arrow.up.circle.fill"
    } else if state.downloads != nil {
        return "arrow.down.circle.fill"
    }
    #if !ALKUGRAM_APPSTORE
    if state.chatActivity != nil {
        return "keyboard"
    }
    #endif
    return "paperplane.fill"
}

@available(iOS 16.2, *)
private struct CompactTrailing: View {
    let state: AlkuGramActivityContentState

    var body: some View {
        #if ALKUGRAM_APPSTORE
        if let message = self.state.message, self.state.uploads == nil, self.state.downloads == nil {
            Text("\(message.count)").monospacedDigit().foregroundColor(accent)
        } else if let uploads = self.state.uploads {
            Text("\(Int((uploads.progress * 100.0).rounded()))%").monospacedDigit().foregroundColor(accent)
        } else if let downloads = self.state.downloads {
            Text("\(Int((downloads.progress * 100.0).rounded()))%").monospacedDigit().foregroundColor(accent)
        } else if let unread = self.state.unreadCount, unread > 0 {
            Text("\(unread)").monospacedDigit().foregroundColor(accent)
        } else {
            Text("AG").font(.system(size: 13, weight: .heavy)).foregroundColor(accent)
        }
        #else
        if let message = self.state.message, self.state.uploads == nil, self.state.downloads == nil {
            Text("\(message.count)").monospacedDigit().foregroundColor(accent)
        } else if let uploads = self.state.uploads {
            Text("\(Int((uploads.progress * 100.0).rounded()))%").monospacedDigit().foregroundColor(accent)
        } else if let downloads = self.state.downloads {
            Text("\(Int((downloads.progress * 100.0).rounded()))%").monospacedDigit().foregroundColor(accent)
        } else if let activity = self.state.chatActivity {
            Text(activity.since, style: .timer).monospacedDigit().foregroundColor(accent).frame(maxWidth: 44)
        } else if let unread = self.state.unreadCount, unread > 0 {
            Text("\(unread)").monospacedDigit().foregroundColor(accent)
        } else {
            Text("AG").font(.system(size: 13, weight: .heavy)).foregroundColor(accent)
        }
        #endif
    }
}

@available(iOS 16.2, *)
struct AlkuLiveActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: AlkuGramActivityAttributes.self) { context in
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("AlkuGram").font(.system(size: 13, weight: .heavy)).foregroundColor(accent)
                    Spacer()
                }
                BlocksView(state: context.state)
            }
            .padding(14)
            .widgetURL(context.state.message?.url ?? AlkuGramActivityLink.open.url)
        } dynamicIsland: { context in
            DynamicIsland {
                // No title row: the island itself is the app's; connection is shown in the status row.
                DynamicIslandExpandedRegion(.bottom) {
                    BlocksView(state: context.state)
                        .padding(.horizontal, 6)
                        .padding(.top, 2)
                }
            } compactLeading: {
                Image(systemName: compactIcon(context.state)).foregroundColor(accent)
            } compactTrailing: {
                CompactTrailing(state: context.state)
            } minimal: {
                Image(systemName: compactIcon(context.state)).foregroundColor(accent)
            }
            .widgetURL(context.state.message?.url ?? AlkuGramActivityLink.open.url)
        }
    }
}

@available(iOS 16.2, *)
@main
struct AlkuLiveActivityBundle: WidgetBundle {
    var body: some Widget {
        AlkuLiveActivityWidget()
    }
}
