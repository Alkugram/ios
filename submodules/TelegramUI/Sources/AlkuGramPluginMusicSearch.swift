import Foundation
import UIKit
import AsyncDisplayKit
import SwiftSignalKit
import TelegramCore
import Display
import AccountContext
import TelegramPresentationData
import TelegramUIPreferences

/// AlkuGram: the bottom bar's icon for a plugin's music service (the bar has no music icon of its own).
func alkuGramMusicTabIcon() -> UIImage? {
    let configuration = UIImage.SymbolConfiguration(pointSize: 21.0, weight: .medium)
    guard let symbol = UIImage(systemName: "music.note", withConfiguration: configuration) else {
        return nil
    }
    let size = CGSize(width: 30.0, height: 30.0)
    let image = UIGraphicsImageRenderer(size: size).image { _ in
        symbol.draw(at: CGPoint(x: floor((size.width - symbol.size.width) / 2.0), y: floor((size.height - symbol.size.height) / 2.0)))
    }
    return image.withRenderingMode(.alwaysTemplate)
}

/// AlkuGram: search in a plugin's music service (`alkugram_player.open_search`, the "Services" button of the player).
/// The plugin answers the queries; a tap plays the results from that track in the Telegram player, the paper plane
/// sends one to a chat.
final class AlkuGramPluginMusicSearchController: ViewController, UITableViewDataSource, UITableViewDelegate, UISearchBarDelegate {
    private let context: AccountContext
    private let provider: AlkuGramPluginMusic.Provider
    private var presentationData: PresentationData

    private let searchBar = UISearchBar()
    private let tableView = UITableView(frame: .zero, style: .plain)
    private let statusLabel = UILabel()
    private let activity = UIActivityIndicatorView(style: .medium)

    private var tracks: [AlkuGramPluginTrack] = []
    private var query = ""
    private var page = 0
    private var hasMore = false
    private var isLoading = false
    private var requestId = 0
    private var debounceTimer: SwiftSignalKit.Timer?
    private var providersObserver: NSObjectProtocol?
    private let artworkCache = NSCache<NSString, UIImage>()
    /// A tab of the bottom bar: no Close button, no keyboard at once, and the service's start page (its answer to
    /// an empty query) while nothing is typed.
    let isTab: Bool

    init(context: AccountContext, provider: AlkuGramPluginMusic.Provider, initialQuery: String?, isTab: Bool = false) {
        self.context = context
        self.provider = provider
        self.isTab = isTab
        self.presentationData = context.sharedContext.currentPresentationData.with { $0 }
        self.query = initialQuery ?? ""

        super.init(navigationBarPresentationData: NavigationBarPresentationData(presentationData: self.presentationData))

        self.title = provider.name
        self.statusBar.statusBarStyle = self.presentationData.theme.rootController.statusBarStyle.style
        if !isTab {
            self.navigationPresentation = .modal
            self.navigationItem.leftBarButtonItem = UIBarButtonItem(title: self.presentationData.strings.Common_Close, style: .plain, target: self, action: #selector(self.closePressed))
        }

        // The plugin went away: its service is gone too.
        self.providersObserver = NotificationCenter.default.addObserver(forName: AlkuGramPluginMusic.didChangeNotification, object: nil, queue: .main, using: { [weak self] _ in
            guard let self else {
                return
            }
            // A tab is taken off the bar by the root controller instead.
            if !self.isTab && !AlkuGramPluginMusic.shared.providers.contains(where: { $0.key == self.provider.key }) {
                self.dismiss()
            }
        })
    }

    required init(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        if let providersObserver = self.providersObserver {
            NotificationCenter.default.removeObserver(providersObserver)
        }
        self.debounceTimer?.invalidate()
    }

    @objc private func closePressed() {
        self.dismiss()
    }

    override func loadDisplayNode() {
        self.displayNode = ASDisplayNode()
        self.displayNode.backgroundColor = self.presentationData.theme.list.plainBackgroundColor

        let theme = self.presentationData.theme
        self.searchBar.searchBarStyle = .minimal
        self.searchBar.placeholder = alkuL("Поиск: \(self.provider.name)", "Search \(self.provider.name)", "搜索 \(self.provider.name)", "بحث \(self.provider.name)")
        self.searchBar.text = self.query
        self.searchBar.delegate = self
        self.searchBar.keyboardAppearance = theme.rootController.keyboardColor.keyboardAppearance
        self.searchBar.searchTextField.textColor = theme.list.itemPrimaryTextColor
        self.searchBar.tintColor = theme.list.itemAccentColor
        self.displayNode.view.addSubview(self.searchBar)

        self.tableView.backgroundColor = .clear
        self.tableView.separatorColor = theme.list.itemPlainSeparatorColor
        self.tableView.dataSource = self
        self.tableView.delegate = self
        self.tableView.rowHeight = 64.0
        self.tableView.keyboardDismissMode = .onDrag
        self.tableView.register(AlkuGramPluginMusicTrackCell.self, forCellReuseIdentifier: "track")
        self.displayNode.view.addSubview(self.tableView)

        self.statusLabel.textColor = theme.list.itemSecondaryTextColor
        self.statusLabel.font = Font.regular(15.0)
        self.statusLabel.textAlignment = .center
        self.statusLabel.numberOfLines = 0
        self.displayNode.view.addSubview(self.statusLabel)
        self.activity.color = theme.list.itemSecondaryTextColor
        self.activity.hidesWhenStopped = true
        self.displayNode.view.addSubview(self.activity)

        self.displayNodeDidLoad()

        if self.query.isEmpty && !self.isTab {
            self.statusLabel.text = alkuL("Введите название трека или исполнителя", "Type a track or an artist", "输入曲目或艺人名称", "اكتب مقطعًا أو فنانًا")
        } else {
            self.load(reset: true)
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if self.query.isEmpty && !self.isTab {
            self.searchBar.becomeFirstResponder()
        }
    }

    override func containerLayoutUpdated(_ layout: ContainerViewLayout, transition: ContainedViewLayoutTransition) {
        super.containerLayoutUpdated(layout, transition: transition)
        let top = self.navigationLayout(layout: layout).navigationFrame.maxY
        let sideInset = max(layout.safeInsets.left, layout.safeInsets.right)
        self.searchBar.frame = CGRect(x: sideInset + 8.0, y: top + 4.0, width: layout.size.width - sideInset * 2.0 - 16.0, height: 44.0)
        let listTop = top + 52.0
        self.tableView.frame = CGRect(x: sideInset, y: listTop, width: layout.size.width - sideInset * 2.0, height: layout.size.height - listTop)
        let bottomInset = max(layout.insets(options: [.input]).bottom, layout.intrinsicInsets.bottom)
        self.tableView.contentInset.bottom = bottomInset
        self.tableView.verticalScrollIndicatorInsets.bottom = bottomInset
        self.statusLabel.frame = CGRect(x: 32.0, y: listTop + 60.0, width: layout.size.width - 64.0, height: 60.0)
        self.activity.center = CGPoint(x: layout.size.width / 2.0, y: listTop + 40.0)
    }

    // MARK: - Search

    func searchBar(_ searchBar: UISearchBar, textDidChange searchText: String) {
        self.debounceTimer?.invalidate()
        let timer = SwiftSignalKit.Timer(timeout: 0.45, repeat: false, completion: { [weak self] in
            guard let self else {
                return
            }
            self.query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
            self.load(reset: true)
        }, queue: Queue.mainQueue())
        self.debounceTimer = timer
        timer.start()
    }

    func searchBarSearchButtonClicked(_ searchBar: UISearchBar) {
        self.debounceTimer?.invalidate()
        searchBar.resignFirstResponder()
        self.query = (searchBar.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        self.load(reset: true)
    }

    private func load(reset: Bool) {
        if reset {
            self.page = 0
            self.hasMore = false
        }
        self.requestId += 1
        let requestId = self.requestId
        guard !self.query.isEmpty || self.isTab else {
            self.tracks = []
            self.tableView.reloadData()
            self.isLoading = false
            self.activity.stopAnimating()
            self.statusLabel.text = alkuL("Введите название трека или исполнителя", "Type a track or an artist", "输入曲目或艺人名称", "اكتب مقطعًا أو فنانًا")
            return
        }
        self.isLoading = true
        if reset {
            self.statusLabel.text = nil
            self.activity.startAnimating()
        }
        let page = self.page
        AlkuGramPluginMusic.shared.search(provider: self.provider, query: self.query, page: page, completion: { [weak self] tracks, error in
            guard let self, self.requestId == requestId else {
                return
            }
            self.isLoading = false
            self.activity.stopAnimating()
            if let tracks {
                self.tracks = reset ? tracks : self.tracks + tracks
                self.hasMore = !tracks.isEmpty
                self.page = page + 1
                if self.tracks.isEmpty {
                    self.statusLabel.text = self.query.isEmpty ? alkuL("Введите название трека или исполнителя", "Type a track or an artist", "输入曲目或艺人名称", "اكتب مقطعًا أو فنانًا") : alkuL("Ничего не найдено", "Nothing found", "未找到任何内容", "لم يُعثر على شيء")
                } else {
                    self.statusLabel.text = nil
                }
            } else if reset {
                self.tracks = []
                self.statusLabel.text = error ?? alkuL("Ошибка поиска", "Search failed", "搜索失败", "فشل البحث")
            }
            self.tableView.reloadData()
        })
    }

    // MARK: - List

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        return self.tracks.count
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "track", for: indexPath) as! AlkuGramPluginMusicTrackCell
        let track = self.tracks[indexPath.row]
        cell.update(track: track, theme: self.presentationData.theme)
        cell.send = { [weak self] in
            self?.send(track)
        }
        cell.artworkView.image = nil
        if let artwork = track.artwork {
            if let image = self.artworkCache.object(forKey: artwork as NSString) {
                cell.artworkView.image = image
            } else if let url = URL(string: artwork) {
                let trackId = track.id
                URLSession.shared.dataTask(with: url, completionHandler: { [weak self, weak cell] data, _, _ in
                    guard let data, let image = UIImage(data: data) else {
                        return
                    }
                    DispatchQueue.main.async {
                        self?.artworkCache.setObject(image, forKey: artwork as NSString)
                        if let cell, cell.trackId == trackId {
                            cell.artworkView.image = image
                        }
                    }
                }).resume()
            }
        }
        if indexPath.row >= self.tracks.count - 3, self.hasMore, !self.isLoading {
            self.load(reset: false)
        }
        return cell
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        self.searchBar.resignFirstResponder()
        AlkuGramPluginMusic.shared.play(owner: self.provider.owner, providerId: self.provider.id, tracks: self.tracks, start: indexPath.row, openPlayer: true)
    }

    private func send(_ track: AlkuGramPluginTrack) {
        AlkuGramPluginMusic.shared.send(owner: self.provider.owner, providerId: self.provider.id, track: track, dialogId: nil, completion: { _ in })
    }
}

private final class AlkuGramPluginMusicTrackCell: UITableViewCell {
    let artworkView = UIImageView()
    private let titleLabel = UILabel()
    private let subtitleLabel = UILabel()
    private let sendButton = UIButton(type: .system)
    private(set) var trackId: String?
    var send: (() -> Void)?

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        self.backgroundColor = .clear
        self.artworkView.contentMode = .scaleAspectFill
        self.artworkView.clipsToBounds = true
        self.artworkView.layer.cornerRadius = 6.0
        self.contentView.addSubview(self.artworkView)
        self.titleLabel.font = Font.medium(16.0)
        self.contentView.addSubview(self.titleLabel)
        self.subtitleLabel.font = Font.regular(14.0)
        self.contentView.addSubview(self.subtitleLabel)
        self.sendButton.setImage(UIImage(systemName: "paperplane", withConfiguration: UIImage.SymbolConfiguration(pointSize: 18.0, weight: .regular)), for: .normal)
        self.sendButton.accessibilityLabel = alkuL("Отправить в чат", "Send to a chat", "发送到聊天", "الإرسال إلى محادثة")
        self.sendButton.addTarget(self, action: #selector(self.sendPressed), for: .touchUpInside)
        self.contentView.addSubview(self.sendButton)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func update(track: AlkuGramPluginTrack, theme: PresentationTheme) {
        self.trackId = track.id
        self.titleLabel.text = track.title
        self.titleLabel.textColor = theme.list.itemPrimaryTextColor
        var subtitle = track.performer
        if track.duration > 0 {
            let duration = String(format: "%d:%02d", track.duration / 60, track.duration % 60)
            subtitle = subtitle.isEmpty ? duration : "\(subtitle) · \(duration)"
        }
        self.subtitleLabel.text = subtitle
        self.subtitleLabel.textColor = theme.list.itemSecondaryTextColor
        self.artworkView.backgroundColor = theme.list.itemPrimaryTextColor.withAlphaComponent(0.08)
        self.sendButton.tintColor = theme.list.itemAccentColor
        let selection = UIView()
        selection.backgroundColor = theme.list.itemHighlightedBackgroundColor
        self.selectedBackgroundView = selection
        self.accessibilityLabel = track.performer.isEmpty ? track.title : "\(track.performer), \(track.title)"
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let bounds = self.contentView.bounds
        self.artworkView.frame = CGRect(x: 16.0, y: 8.0, width: 48.0, height: 48.0)
        self.sendButton.frame = CGRect(x: bounds.width - 52.0, y: 10.0, width: 44.0, height: 44.0)
        let textX: CGFloat = 76.0
        let textWidth = bounds.width - textX - 56.0
        self.titleLabel.frame = CGRect(x: textX, y: 12.0, width: textWidth, height: 20.0)
        self.subtitleLabel.frame = CGRect(x: textX, y: 34.0, width: textWidth, height: 18.0)
    }

    @objc private func sendPressed() {
        self.send?()
    }
}
