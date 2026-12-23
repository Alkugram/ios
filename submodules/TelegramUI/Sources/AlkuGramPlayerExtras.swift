import Foundation
import UIKit
import AVFoundation
import Display
import SwiftSignalKit
import Postbox
import TelegramCore
import TelegramPresentationData
import TelegramUIPreferences
import AccountContext
import UniversalMediaPlayer
import MusicAlbumArtResources
import PhotoResources

/// AlkuGram: the parts of the full-screen music player that Telegram's player has no notion of — a sleep timer,
/// lyrics read from the audio file itself, and the row of buttons that reaches them.

// MARK: - Sleep timer

/// Pauses music after a set time or at the end of the current track. One per app: it outlives the player screen,
/// so closing the player does not cancel it.
final class AlkuGramSleepTimer {
    static let shared = AlkuGramSleepTimer()

    private var timer: SwiftSignalKit.Timer?
    private(set) var fireDate: Date?
    private(set) var isEndOfTrack = false
    private var endOfTrackPause: (() -> Void)?
    /// Bumped on every change, for the button that shows the time left.
    let changes = ValuePromise<Int>(0, ignoreRepeated: false)
    private var changeCount = 0

    var isActive: Bool {
        return self.fireDate != nil
    }

    func start(after seconds: Double, pause: @escaping () -> Void) {
        self.timer?.invalidate()
        let interval = max(1.0, seconds)
        self.fireDate = Date().addingTimeInterval(interval)
        self.isEndOfTrack = false
        self.endOfTrackPause = nil
        let timer = SwiftSignalKit.Timer(timeout: interval, repeat: false, completion: { [weak self] in
            pause()
            self?.cancel()
        }, queue: Queue.mainQueue())
        self.timer = timer
        timer.start()
        self.notify()
    }

    /// Pauses when the playing track plays to its end, whatever its speed, pauses and seeks. After a skip it waits for
    /// the end of the track skipped to.
    func startAtEndOfTrack(pause: @escaping () -> Void) {
        self.timer?.invalidate()
        self.timer = nil
        self.fireDate = Date.distantFuture
        self.isEndOfTrack = true
        self.endOfTrackPause = pause
        self.notify()
    }

    /// The player went past the end of a track. Returns whether the timer stopped the music.
    func trackEnded() -> Bool {
        guard self.isEndOfTrack, let pause = self.endOfTrackPause else {
            return false
        }
        pause()
        self.cancel()
        return true
    }

    func cancel() {
        self.timer?.invalidate()
        self.timer = nil
        self.endOfTrackPause = nil
        self.fireDate = nil
        self.isEndOfTrack = false
        self.notify()
    }

    /// "23:41 left" style text for the button, or nil when no timer runs.
    func remainingText() -> String? {
        guard let fireDate = self.fireDate else {
            return nil
        }
        if self.isEndOfTrack {
            return alkuL("До конца трека", "End of track", "曲目结束", "نهاية المقطع")
        }
        let seconds = max(0, Int(fireDate.timeIntervalSinceNow.rounded(.up)))
        let minutes = seconds / 60
        if minutes >= 1 {
            return alkuL("\(minutes) мин", "\(minutes) min", "\(minutes) 分钟", "\(minutes) د")
        }
        return alkuL("\(seconds) с", "\(seconds) s", "\(seconds) 秒", "\(seconds) ث")
    }

    private func notify() {
        self.changeCount += 1
        self.changes.set(self.changeCount)
    }
}

// MARK: - Play next

/// "Play next" from the queue's menu: when the playing track ends (or is skipped), the chosen tracks play in the
/// order they were picked, then the list carries on from there. Fed by MediaManager with the music player's state,
/// so it keeps working after the player screen is closed. Forgotten when the music player closes.
final class AlkuGramPlayNext {
    static let shared = AlkuGramPlayNext()

    private struct Entry {
        let fileId: EngineMedia.Id
        let open: () -> Void
    }

    private var pending: [Entry] = []
    private var playingFileId: EngineMedia.Id?
    /// A track the user started by hand: its start is not the end of the one before it.
    private var expectedFileId: EngineMedia.Id?
    private var lastStatus: MediaPlayerStatus?
    private var lastPreviousFileId: EngineMedia.Id?
    private var lastNextFileId: EngineMedia.Id?

    var pendingFileIds: [EngineMedia.Id] {
        return self.pending.map(\.fileId)
    }

    func enqueue(fileId: EngineMedia.Id, open: @escaping () -> Void) {
        self.pending.removeAll(where: { $0.fileId == fileId })
        self.pending.append(Entry(fileId: fileId, open: open))
    }

    /// Call before opening a track the user picked: the queue waits until that track ends.
    func expectManual(fileId: EngineMedia.Id) {
        if fileId != self.playingFileId {
            self.expectedFileId = fileId
        }
    }

    private static func fileId(_ item: SharedMediaPlaylistItem?) -> EngineMedia.Id? {
        guard let source = item?.playbackData?.source, case let .telegramFile(reference, _, _) = source else {
            return nil
        }
        return reference.media.fileId
    }

    /// Whether the last known status had played to within a few seconds of the track's end by now.
    private var lastTrackReachedEnd: Bool {
        guard let status = self.lastStatus, status.duration > 0.0 else {
            return false
        }
        var position = status.timestamp
        if case .playing = status.status {
            position += (CACurrentMediaTime() - status.generationTimestamp) * status.baseRate
        }
        return status.duration - position < 3.0
    }

    func remove(fileId: EngineMedia.Id) {
        self.pending.removeAll(where: { $0.fileId == fileId })
    }

    func update(with stateAndType: (Account, SharedMediaPlayerItemPlaybackStateOrLoading, MediaManagerPlayerType)?) {
        guard let (_, stateOrLoading, type) = stateAndType, type == .music else {
            self.pending.removeAll()
            self.playingFileId = nil
            self.expectedFileId = nil
            self.lastStatus = nil
            self.lastPreviousFileId = nil
            self.lastNextFileId = nil
            return
        }
        guard case let .state(state) = stateOrLoading, let source = state.item.playbackData?.source, case let .telegramFile(reference, _, _) = source else {
            return
        }
        let fileId = reference.media.fileId
        let reachedEnd = self.lastTrackReachedEnd
        let wentBack = fileId == self.lastPreviousFileId && fileId != self.lastNextFileId && !reachedEnd
        defer {
            self.lastStatus = state.status
            self.lastPreviousFileId = AlkuGramPlayNext.fileId(state.previousItem)
            self.lastNextFileId = AlkuGramPlayNext.fileId(state.nextItem)
        }
        guard fileId != self.playingFileId else {
            // One track on repeat starts over without another one coming in between.
            if reachedEnd, let lastStatus = self.lastStatus, state.status.timestamp < 2.0, lastStatus.timestamp > state.status.timestamp, state.status.seekId == lastStatus.seekId {
                let _ = AlkuGramSleepTimer.shared.trackEnded()
            }
            return
        }
        let previous = self.playingFileId
        self.playingFileId = fileId
        let isExpected = fileId == self.expectedFileId
        self.expectedFileId = nil
        if previous != nil, reachedEnd, !isExpected, AlkuGramSleepTimer.shared.trackEnded() {
            return
        }
        if isExpected || wentBack {
            self.pending.removeAll(where: { $0.fileId == fileId })
            return
        }
        if let index = self.pending.firstIndex(where: { $0.fileId == fileId }) {
            // The chosen track is playing (picked by hand or opened by us).
            self.pending.remove(at: index)
            return
        }
        if previous != nil, !self.pending.isEmpty {
            let next = self.pending.removeFirst()
            self.playingFileId = next.fileId
            next.open()
        }
    }
}

// MARK: - Lyrics embedded in the audio file

/// Telegram has nowhere to keep lyrics, but the files people share often carry them: an ID3 `USLT` frame in MP3,
/// `©lyr` in M4A. They are read from the downloaded file; nothing is fetched or stored. Completes with nil when
/// the file is not downloaded yet or has no lyrics.
func alkuGramEmbeddedLyrics(account: Account, file: TelegramMediaFile) -> Signal<String?, NoError> {
    return account.postbox.mediaBox.resourceData(file.resource, option: .complete(waitUntilFetchStatus: false))
    |> filter { $0.complete }
    |> take(1)
    |> mapToSignal { data -> Signal<String?, NoError> in
        return Signal { subscriber in
            // AVFoundation picks the parser by the file extension, which Telegram's cache files do not have.
            let ext = alkuGramAudioExtension(file)
            let link = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("alkugram-lyrics-\(file.fileId.id).\(ext)")
            try? FileManager.default.removeItem(at: link)
            do {
                try FileManager.default.linkItem(atPath: data.path, toPath: link.path)
            } catch {
                try? FileManager.default.copyItem(atPath: data.path, toPath: link.path)
            }
            let task = Task {
                let lyrics = await alkuGramReadLyrics(url: link)
                try? FileManager.default.removeItem(at: link)
                subscriber.putNext(lyrics)
                subscriber.putCompletion()
            }
            return ActionDisposable {
                task.cancel()
            }
        }
    }
}

private func alkuGramAudioExtension(_ file: TelegramMediaFile) -> String {
    if let name = file.fileName, let dot = name.lastIndex(of: "."), name.index(after: dot) < name.endIndex {
        let ext = String(name[name.index(after: dot)...]).lowercased()
        if ext.count <= 5 {
            return ext
        }
    }
    switch file.mimeType.lowercased() {
    case "audio/mp4", "audio/x-m4a", "audio/m4a", "audio/aac":
        return "m4a"
    case "audio/flac", "audio/x-flac":
        return "flac"
    case "audio/ogg", "audio/opus":
        return "ogg"
    case "audio/wav", "audio/x-wav":
        return "wav"
    default:
        return "mp3"
    }
}

private func alkuGramReadLyrics(url: URL) async -> String? {
    let asset = AVURLAsset(url: url)
    if let lyrics = try? await asset.load(.lyrics), let cleaned = alkuGramCleanLyrics(lyrics) {
        return cleaned
    }
    let identifiers: [AVMetadataIdentifier] = [.id3MetadataUnsynchronizedLyric, .iTunesMetadataLyrics]
    guard let formats = try? await asset.load(.availableMetadataFormats) else {
        return nil
    }
    for format in formats {
        guard let items = try? await asset.loadMetadata(for: format) else {
            continue
        }
        for item in AVMetadataItem.metadataItems(from: items, filteredByIdentifier: .id3MetadataUnsynchronizedLyric) + AVMetadataItem.metadataItems(from: items, filteredByIdentifier: .iTunesMetadataLyrics) {
            if let value = try? await item.load(.stringValue), let cleaned = alkuGramCleanLyrics(value) {
                return cleaned
            }
        }
        for item in items where item.identifier.map({ identifiers.contains($0) }) ?? false {
            if let value = try? await item.load(.stringValue), let cleaned = alkuGramCleanLyrics(value) {
                return cleaned
            }
        }
    }
    return nil
}

/// Drops LRC time stamps (`[01:23.45]`) so a synced lyrics block still reads as text.
private func alkuGramCleanLyrics(_ text: String) -> String? {
    let lines = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n").components(separatedBy: "\n")
    let stamp = try? NSRegularExpression(pattern: #"^\s*(\[[0-9:.]+\]\s*)+"#)
    let cleaned = lines.map { line -> String in
        guard let stamp else {
            return line
        }
        return stamp.stringByReplacingMatches(in: line, range: NSRange(line.startIndex..., in: line), withTemplate: "")
    }.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    return cleaned.isEmpty ? nil : cleaned
}

// MARK: - Cover colour

/// The average colour of the cover, darkened a little, tints the full-screen player's backdrop.
func alkuGramCoverTint(_ image: UIImage?) -> UIColor? {
    guard let cgImage = image?.cgImage else {
        return nil
    }
    var pixel = [UInt8](repeating: 0, count: 4)
    guard let context = CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
        return nil
    }
    context.interpolationQuality = .medium
    context.draw(cgImage, in: CGRect(x: 0.0, y: 0.0, width: 1.0, height: 1.0))
    let alpha = CGFloat(pixel[3]) / 255.0
    guard alpha > 0.05 else {
        return nil
    }
    var hue: CGFloat = 0.0
    var saturation: CGFloat = 0.0
    var brightness: CGFloat = 0.0
    var a: CGFloat = 0.0
    let color = UIColor(red: CGFloat(pixel[0]) / 255.0 / alpha, green: CGFloat(pixel[1]) / 255.0 / alpha, blue: CGFloat(pixel[2]) / 255.0 / alpha, alpha: 1.0)
    guard color.getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: &a) else {
        return color
    }
    return UIColor(hue: hue, saturation: min(1.0, saturation * 1.2), brightness: min(brightness, 0.55), alpha: 1.0)
}

// MARK: - Buttons under the cover

final class AlkuGramPlayerChipsView: UIView {
    enum Chip: Equatable {
        case lyrics
        case queue
        case equalizer
        case sleep
        /// AlkuGram plugins: their music services.
        case services
        /// A plugin's own button, by `owner/id`.
        case plugin(String)
    }

    var action: ((Chip) -> Void)?

    /// Scrolls sideways once plugins' buttons no longer fit in the row.
    private let scrollView = UIScrollView()
    private var buttons: [(Chip, UIButton)] = []
    private var textColor: UIColor = .white
    private var fillColor: UIColor = UIColor(white: 1.0, alpha: 0.12)

    override init(frame: CGRect) {
        super.init(frame: frame)
        self.scrollView.showsHorizontalScrollIndicator = false
        self.scrollView.alwaysBounceHorizontal = false
        self.scrollView.clipsToBounds = false
        self.addSubview(self.scrollView)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    #if ALKUGRAM_APPSTORE
    func update(hasLyrics: Bool, lyricsShown: Bool, queueShown: Bool, equalizerActive: Bool, sleepText: String?, theme: PresentationTheme, style: AlkuGramPlayerStyle? = nil) {
        self.update(hasLyrics: hasLyrics, lyricsShown: lyricsShown, queueShown: queueShown, equalizerActive: equalizerActive, sleepText: sleepText, theme: theme, extraChips: [], style: style)
    }
    #else
    func update(hasLyrics: Bool, lyricsShown: Bool, queueShown: Bool, equalizerActive: Bool, sleepText: String?, theme: PresentationTheme, hasServices: Bool = false, pluginButtons: [AlkuGramPluginMusic.Button] = [], style: AlkuGramPlayerStyle? = nil) {
        var extraChips: [(Chip, String, String, Bool)] = []
        if hasServices {
            extraChips.append((.services, "music.note.list", alkuL("Сервисы", "Services", "服务", "الخدمات"), false))
        }
        for button in pluginButtons {
            let icon = button.icon.flatMap { UIImage(systemName: $0) != nil ? $0 : nil } ?? "puzzlepiece.extension"
            extraChips.append((.plugin(button.owner + "/" + button.id), icon, button.title, false))
        }
        self.update(hasLyrics: hasLyrics, lyricsShown: lyricsShown, queueShown: queueShown, equalizerActive: equalizerActive, sleepText: sleepText, theme: theme, extraChips: extraChips, style: style)
    }
    #endif

    private func update(hasLyrics: Bool, lyricsShown: Bool, queueShown: Bool, equalizerActive: Bool, sleepText: String?, theme: PresentationTheme, extraChips: [(Chip, String, String, Bool)], style: AlkuGramPlayerStyle?) {
        self.textColor = style?.textColor ?? theme.list.itemPrimaryTextColor
        let accent = style?.accent ?? self.textColor
        let buttonStyle = style?.buttonStyle ?? .default
        self.fillColor = buttonStyle == .filled ? accent.withAlphaComponent(0.28) : self.textColor.withAlphaComponent(0.1)

        var chips: [(Chip, String, String, Bool)] = []
        if hasLyrics {
            chips.append((.lyrics, "quote.bubble", alkuL("Текст", "Lyrics", "歌词", "كلمات الأغنية"), lyricsShown))
        }
        chips.append((.queue, "list.bullet", alkuL("Очередь", "Queue", "队列", "قائمة الانتظار"), queueShown))
        chips.append((.equalizer, "slider.vertical.3", alkuL("Эквалайзер", "Equalizer", "均衡器", "المعادل"), equalizerActive))
        chips.append((.sleep, "moon.zzz", sleepText ?? alkuL("Таймер", "Sleep", "睡眠", "نوم"), sleepText != nil))
        chips.append(contentsOf: extraChips)

        if self.buttons.map({ $0.0 }) != chips.map({ $0.0 }) {
            for (_, button) in self.buttons {
                button.removeFromSuperview()
            }
            self.buttons = chips.map { chip in
                let button = UIButton(type: .system)
                button.layer.cornerRadius = 15.0
                button.layer.cornerCurve = .continuous
                button.titleLabel?.font = Font.medium(13.0)
                button.contentEdgeInsets = UIEdgeInsets(top: 0.0, left: 10.0, bottom: 0.0, right: 12.0)
                button.titleEdgeInsets = UIEdgeInsets(top: 0.0, left: 5.0, bottom: 0.0, right: -5.0)
                button.addTarget(self, action: #selector(self.buttonPressed(_:)), for: .touchUpInside)
                self.scrollView.addSubview(button)
                return (chip.0, button)
            }
        }
        for (index, chip) in chips.enumerated() {
            let button = self.buttons[index].1
            button.setTitle(chip.2, for: .normal)
            button.setImage(UIImage(systemName: chip.1, withConfiguration: UIImage.SymbolConfiguration(pointSize: 13.0, weight: .semibold)), for: .normal)
            let activeColor = buttonStyle == .default ? self.textColor.withAlphaComponent(0.24) : accent.withAlphaComponent(0.55)
            switch buttonStyle {
            case .outline:
                button.backgroundColor = chip.3 ? activeColor : .clear
                button.layer.borderWidth = 1.0
                button.layer.borderColor = accent.withAlphaComponent(0.7).cgColor
            case .minimal:
                button.backgroundColor = chip.3 ? activeColor : .clear
                button.layer.borderWidth = 0.0
            default:
                button.backgroundColor = chip.3 ? activeColor : self.fillColor
                button.layer.borderWidth = 0.0
            }
            let contentColor = (buttonStyle == .outline || buttonStyle == .minimal) && !chip.3 ? accent : self.textColor
            button.tintColor = contentColor
            button.setTitleColor(contentColor, for: .normal)
        }
        self.setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        self.scrollView.frame = self.bounds
        let spacing: CGFloat = 8.0
        let sizes = self.buttons.map { $0.1.sizeThatFits(CGSize(width: 200.0, height: 30.0)).width + 6.0 }
        let total = sizes.reduce(0.0, +) + spacing * CGFloat(max(0, sizes.count - 1))
        // Four buttons fit squeezed a little, as before; more than that scroll.
        var scale: CGFloat = 1.0
        if total > self.bounds.width, total > 0.0, self.buttons.count <= 4 {
            scale = self.bounds.width / total
        }
        let scaledTotal = total * scale
        var x = max(0.0, floor((self.bounds.width - scaledTotal) / 2.0))
        for (index, (_, button)) in self.buttons.enumerated() {
            let width = floor(sizes[index] * scale)
            button.frame = CGRect(x: x, y: floor((self.bounds.height - 30.0) / 2.0), width: width, height: 30.0)
            x += width + spacing * scale
        }
        self.scrollView.contentSize = CGSize(width: max(self.bounds.width, scaledTotal), height: self.bounds.height)
    }

    @objc private func buttonPressed(_ sender: UIButton) {
        if let chip = self.buttons.first(where: { $0.1 === sender })?.0 {
            self.action?(chip)
        }
    }
}

// MARK: - Lyrics panel

/// Lyrics shown in place of the cover, scrollable, on the player's backdrop.
final class AlkuGramLyricsView: UIView {
    private let textView = UITextView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        self.textView.isEditable = false
        self.textView.backgroundColor = .clear
        self.textView.showsVerticalScrollIndicator = false
        self.textView.textContainerInset = UIEdgeInsets(top: 12.0, left: 4.0, bottom: 24.0, right: 4.0)
        self.addSubview(self.textView)
        // The edges fade out so long lyrics do not end in a hard line against the cover area.
        let mask = CAGradientLayer()
        mask.colors = [UIColor.clear.cgColor, UIColor.black.cgColor, UIColor.black.cgColor, UIColor.clear.cgColor]
        mask.locations = [0.0, 0.06, 0.9, 1.0]
        self.layer.mask = mask
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func update(text: String, theme: PresentationTheme) {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 6.0
        paragraph.paragraphSpacing = 10.0
        self.textView.attributedText = NSAttributedString(string: text, attributes: [
            .font: Font.semibold(22.0),
            .foregroundColor: theme.list.itemPrimaryTextColor,
            .paragraphStyle: paragraph
        ])
        self.textView.setContentOffset(.zero, animated: false)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        self.textView.frame = self.bounds
        self.layer.mask?.frame = self.bounds
    }
}

// MARK: - Queue

/// One track of the queue shown in the full-screen player.
struct AlkuGramQueueTrack: Equatable {
    let messageId: EngineMessage.Id
    let file: FileMediaReference
    let title: String
    let performer: String
    let albumArt: SharedMediaPlaybackAlbumArt?

    static func ==(lhs: AlkuGramQueueTrack, rhs: AlkuGramQueueTrack) -> Bool {
        return lhs.messageId == rhs.messageId && lhs.file.media.fileId == rhs.file.media.fileId
    }

    init?(message: Message) {
        guard let file = message.media.first(where: { $0 is TelegramMediaFile }) as? TelegramMediaFile, file.isMusic || file.isVoice == false && file.attributes.contains(where: { if case .Audio = $0 { return true } else { return false } }), !file.isVoice else {
            return nil
        }
        var title = ""
        var performer = ""
        for attribute in file.attributes {
            if case let .Audio(_, _, audioTitle, audioPerformer, _) = attribute {
                title = audioTitle ?? ""
                performer = audioPerformer ?? ""
            }
        }
        if title.isEmpty {
            title = file.fileName ?? alkuL("Без названия", "Untitled", "无标题", "بلا عنوان")
        }
        let reference = FileMediaReference.message(message: MessageReference(message), media: file)
        self.messageId = message.id
        self.file = reference
        self.title = title
        self.performer = performer
        if file.fileName?.lowercased().hasSuffix(".ogg") == true {
            self.albumArt = nil
        } else {
            self.albumArt = SharedMediaPlaybackAlbumArt(
                thumbnailResource: ExternalMusicAlbumArtResource(file: reference, title: title, performer: performer, isThumbnail: true),
                fullSizeResource: ExternalMusicAlbumArtResource(file: reference, title: title, performer: performer, isThumbnail: false)
            )
        }
    }
}

/// One track row of the queue. Pressing and holding it lifts the row out over a blurred player, with the track's
/// actions under it, the way a member row of a group does.
final class AlkuGramQueueRowView: ContextControllerSourceView {
    let track: AlkuGramQueueTrack
    let containerView = ContextExtractedContentContainingView()
    private let backgroundView = UIView()
    let artNode = TransformImageNode()
    let titleLabel = UILabel()
    let subtitleLabel = UILabel()
    let playingView = UIImageView(image: UIImage(systemName: "waveform", withConfiguration: UIImage.SymbolConfiguration(pointSize: 15.0, weight: .semibold)))
    private var isCurrent = false
    private var isExtracted = false
    private var theme: PresentationTheme?

    init(engine: TelegramEngine, track: AlkuGramQueueTrack) {
        self.track = track
        super.init(frame: CGRect())

        self.animateScale = true
        self.addSubview(self.containerView)
        self.targetViewForActivationProgress = self.containerView.contentView

        self.backgroundView.layer.cornerRadius = 12.0
        self.backgroundView.clipsToBounds = true
        self.containerView.contentView.addSubview(self.backgroundView)

        self.artNode.isUserInteractionEnabled = false
        self.artNode.setSignal(playerAlbumArt(engine: engine, fileReference: track.file, albumArt: track.albumArt, thumbnail: true))
        self.containerView.contentView.addSubview(self.artNode.view)
        self.titleLabel.font = Font.medium(16.0)
        self.titleLabel.text = track.title
        self.containerView.contentView.addSubview(self.titleLabel)
        self.subtitleLabel.font = Font.regular(14.0)
        self.subtitleLabel.text = track.performer
        self.containerView.contentView.addSubview(self.subtitleLabel)
        self.playingView.contentMode = .center
        self.containerView.contentView.addSubview(self.playingView)

        self.containerView.willUpdateIsExtractedToContextPreview = { [weak self] isExtracted, transition in
            guard let self else {
                return
            }
            self.isExtracted = isExtracted
            transition.updateBackgroundColor(layer: self.backgroundView.layer, color: self.backgroundColor(isExtracted: isExtracted))
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func backgroundColor(isExtracted: Bool) -> UIColor {
        guard let theme = self.theme else {
            return .clear
        }
        if isExtracted {
            return theme.list.itemBlocksBackgroundColor
        }
        return self.isCurrent ? theme.list.itemPrimaryTextColor.withAlphaComponent(0.08) : .clear
    }

    func update(isCurrent: Bool, isPlaying: Bool, theme: PresentationTheme) {
        self.isCurrent = isCurrent
        self.theme = theme
        // A plugin's player style (`set_style(accent=…)`) colours the playing row like the rest of the player.
        let accent = AlkuGramPlayerStyleStore.shared.current?.accent ?? theme.list.itemAccentColor
        self.titleLabel.textColor = isCurrent ? accent : theme.list.itemPrimaryTextColor
        self.subtitleLabel.textColor = theme.list.itemSecondaryTextColor
        self.playingView.tintColor = accent
        self.playingView.isHidden = !isCurrent
        self.backgroundView.backgroundColor = self.backgroundColor(isExtracted: self.isExtracted)
        self.updatePlayingAnimation(isCurrent && isPlaying)
    }

    private var isAnimatingPlaying = false

    /// The bars ripple while the track plays and hold still while it is paused.
    private func updatePlayingAnimation(_ animate: Bool) {
        guard animate != self.isAnimatingPlaying else {
            return
        }
        self.isAnimatingPlaying = animate
        if #available(iOS 17.0, *) {
            if animate {
                self.playingView.addSymbolEffect(.variableColor.iterative.dimInactiveLayers, options: .repeating)
            } else {
                self.playingView.removeAllSymbolEffects()
            }
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let bounds = self.bounds
        self.containerView.frame = bounds
        self.containerView.contentView.frame = bounds
        self.containerView.contentRect = bounds
        self.backgroundView.frame = bounds
        let artSize = CGSize(width: 44.0, height: 44.0)
        let artFrame = CGRect(origin: CGPoint(x: 6.0, y: floor((bounds.height - artSize.height) / 2.0)), size: artSize)
        self.artNode.frame = artFrame
        let apply = self.artNode.asyncLayout()(TransformImageArguments(corners: ImageCorners(radius: 8.0), imageSize: artSize, boundingSize: artSize, intrinsicInsets: UIEdgeInsets()))
        apply()
        let textX = artFrame.maxX + 12.0
        let textWidth = bounds.width - textX - 40.0
        self.titleLabel.frame = CGRect(x: textX, y: self.subtitleLabel.text?.isEmpty == false ? 9.0 : 18.0, width: textWidth, height: 21.0)
        self.subtitleLabel.frame = CGRect(x: textX, y: 30.0, width: textWidth, height: 18.0)
        self.playingView.frame = CGRect(x: bounds.width - 36.0, y: 0.0, width: 28.0, height: bounds.height)
    }
}

/// The tracks of the playing list, shown in place of the cover. The playing one is marked and scrolled into view;
/// a tap plays a track without leaving the full-screen player.
final class AlkuGramQueueView: UIView {
    var play: ((AlkuGramQueueTrack) -> Void)?
    /// Press and hold on a track: play next, show in the profile, … The row is lifted into a context menu.
    var menu: ((AlkuGramQueueRowView, ContextGesture?) -> Void)?

    private let scrollView = UIScrollView()
    private let headerLabel = UILabel()
    private var rows: [AlkuGramQueueRowView] = []
    private var currentId: EngineMessage.Id?
    private var tracks: [AlkuGramQueueTrack] = []
    private var theme: PresentationTheme?
    private let rowHeight: CGFloat = 58.0
    private let headerHeight: CGFloat = 34.0
    private var needsScrollToCurrent = true
    private var isPlaying = true

    func setPlaying(_ isPlaying: Bool) {
        guard isPlaying != self.isPlaying else {
            return
        }
        self.isPlaying = isPlaying
        if let theme = self.theme {
            for row in self.rows {
                row.update(isCurrent: row.track.messageId == self.currentId, isPlaying: isPlaying, theme: theme)
            }
        }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        self.scrollView.showsVerticalScrollIndicator = false
        self.scrollView.alwaysBounceVertical = true
        self.addSubview(self.scrollView)
        self.headerLabel.font = Font.semibold(15.0)
        self.scrollView.addSubview(self.headerLabel)
        let mask = CAGradientLayer()
        mask.colors = [UIColor.black.cgColor, UIColor.black.cgColor, UIColor.clear.cgColor]
        mask.locations = [0.0, 0.92, 1.0]
        self.layer.mask = mask
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func scrollToCurrentOnNextLayout() {
        self.needsScrollToCurrent = true
        self.setNeedsLayout()
    }

    func update(engine: TelegramEngine, tracks: [AlkuGramQueueTrack], currentId: EngineMessage.Id?, theme: PresentationTheme) {
        self.theme = theme
        self.headerLabel.textColor = theme.list.itemSecondaryTextColor
        self.headerLabel.text = tracks.isEmpty ? alkuL("Очередь пуста", "Queue is empty", "队列为空", "الطابور فارغ") : alkuL("Очередь · \(tracks.count)", "Queue · \(tracks.count)", "队列 · \(tracks.count)", "الطابور · \(tracks.count)")
        if tracks != self.tracks {
            self.tracks = tracks
            for row in self.rows {
                row.removeFromSuperview()
            }
            self.rows = tracks.map { track in
                let row = AlkuGramQueueRowView(engine: engine, track: track)
                row.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(self.rowTapped(_:))))
                row.activated = { [weak self, weak row] gesture, _ in
                    guard let self, let row else {
                        gesture.cancel()
                        return
                    }
                    self.menu?(row, gesture)
                }
                self.scrollView.addSubview(row)
                return row
            }
            self.needsScrollToCurrent = true
        }
        self.currentId = currentId
        for row in self.rows {
            row.update(isCurrent: row.track.messageId == currentId, isPlaying: self.isPlaying, theme: theme)
        }
        self.setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        self.scrollView.frame = self.bounds
        self.layer.mask?.frame = self.bounds
        let width = self.bounds.width
        self.headerLabel.frame = CGRect(x: 4.0, y: 4.0, width: width - 8.0, height: 22.0)
        for (index, row) in self.rows.enumerated() {
            row.frame = CGRect(x: 0.0, y: self.headerHeight + CGFloat(index) * self.rowHeight, width: width, height: self.rowHeight)
        }
        self.scrollView.contentSize = CGSize(width: width, height: self.headerHeight + CGFloat(self.rows.count) * self.rowHeight + 24.0)
        if self.needsScrollToCurrent, self.bounds.height > 0.0, let index = self.rows.firstIndex(where: { $0.track.messageId == self.currentId }) {
            self.needsScrollToCurrent = false
            let maxOffset = max(0.0, self.scrollView.contentSize.height - self.bounds.height)
            let offset = min(maxOffset, max(0.0, self.headerHeight + CGFloat(index) * self.rowHeight - self.rowHeight))
            self.scrollView.setContentOffset(CGPoint(x: 0.0, y: offset), animated: false)
        }
    }

    @objc private func rowTapped(_ recognizer: UITapGestureRecognizer) {
        guard let row = recognizer.view as? AlkuGramQueueRowView else {
            return
        }
        self.play?(row.track)
    }
}
