import Foundation
import UIKit
import Display
import AsyncDisplayKit
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import TelegramUIPreferences
import AccountContext

private let alkuRestoreDisposable = MetaDisposable()
private let alkuRestoreRunning = Atomic<Bool>(value: false)
private weak var alkuRestoreProgressController: RestoreProgressController?

private final class RestoreProgressController: ViewController {
    private let presentationData: PresentationData
    private var progress = EngineConversationRestoreProgress(fraction: 0.0, chats: 0, historyChats: 0, historyTotal: 0, foldersDone: 0, foldersTotal: 0, finished: false)

    init(presentationData: PresentationData) {
        self.presentationData = presentationData
        super.init(navigationBarPresentationData: nil)
        self.statusBar.statusBarStyle = .Ignore
    }

    required init(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private var progressNode: RestoreProgressNode {
        return self.displayNode as! RestoreProgressNode
    }

    override func loadDisplayNode() {
        self.displayNode = RestoreProgressNode(presentationData: self.presentationData)
        self.displayNode.isUserInteractionEnabled = false
        self.displayNodeDidLoad()
        self.displayNode.view.isUserInteractionEnabled = false
    }

    func apply(_ progress: EngineConversationRestoreProgress) {
        self.progress = progress
        if self.isNodeLoaded {
            self.progressNode.apply(progress)
        }
    }

    override func containerLayoutUpdated(_ layout: ContainerViewLayout, transition: ContainedViewLayoutTransition) {
        super.containerLayoutUpdated(layout, transition: transition)
        self.progressNode.layout(size: layout.size, insets: layout.intrinsicInsets, safeInsets: layout.safeInsets, transition: transition)
        self.progressNode.apply(self.progress)
    }
}

private final class RestoreProgressNode: ASDisplayNode {
    private let presentationData: PresentationData
    private let cardNode: ASDisplayNode
    private let trackNode: ASDisplayNode
    private let fillNode: ASDisplayNode
    private let titleLabel: UILabel
    private let detailLabel: UILabel
    private let percentLabel: UILabel
    private var fraction: CGFloat = 0.0

    init(presentationData: PresentationData) {
        self.presentationData = presentationData
        self.cardNode = ASDisplayNode()
        self.cardNode.backgroundColor = presentationData.theme.list.itemBlocksBackgroundColor
        self.cardNode.cornerRadius = 16.0
        self.cardNode.clipsToBounds = true
        self.trackNode = ASDisplayNode()
        self.trackNode.backgroundColor = presentationData.theme.list.itemPrimaryTextColor.withAlphaComponent(0.12)
        self.trackNode.cornerRadius = 2.0
        self.fillNode = ASDisplayNode()
        self.fillNode.backgroundColor = presentationData.theme.list.itemAccentColor
        self.fillNode.cornerRadius = 2.0
        self.titleLabel = UILabel()
        self.titleLabel.font = Font.semibold(15.0)
        self.titleLabel.textColor = presentationData.theme.list.itemPrimaryTextColor
        self.titleLabel.text = alkuL("Восстановление", "Restoring", "正在恢复", "جارٍ الاستعادة")
        self.detailLabel = UILabel()
        self.detailLabel.font = Font.regular(13.0)
        self.detailLabel.textColor = presentationData.theme.list.itemSecondaryTextColor
        self.percentLabel = UILabel()
        self.percentLabel.font = Font.semibold(15.0)
        self.percentLabel.textColor = presentationData.theme.list.itemAccentColor
        self.percentLabel.textAlignment = .right

        super.init()

        self.isUserInteractionEnabled = false
        self.backgroundColor = nil
        self.addSubnode(self.cardNode)
        self.cardNode.addSubnode(self.trackNode)
        self.cardNode.addSubnode(self.fillNode)
    }

    override func didLoad() {
        super.didLoad()
        self.view.isUserInteractionEnabled = false
        self.cardNode.view.addSubview(self.titleLabel)
        self.cardNode.view.addSubview(self.detailLabel)
        self.cardNode.view.addSubview(self.percentLabel)
    }

    func layout(size: CGSize, insets: UIEdgeInsets, safeInsets: UIEdgeInsets, transition: ContainedViewLayoutTransition) {
        let side = max(12.0, safeInsets.left)
        let bottom = max(insets.bottom, safeInsets.bottom) + 86.0
        let cardHeight: CGFloat = 62.0
        let cardFrame = CGRect(x: side, y: size.height - bottom - cardHeight, width: size.width - side * 2.0, height: cardHeight)
        transition.updateFrame(node: self.cardNode, frame: cardFrame)
        let trackFrame = CGRect(x: 14.0, y: cardHeight - 14.0, width: cardFrame.width - 28.0, height: 4.0)
        transition.updateFrame(node: self.trackNode, frame: trackFrame)
        let fillWidth = max(4.0, floor(trackFrame.width * self.fraction))
        transition.updateFrame(node: self.fillNode, frame: CGRect(x: trackFrame.minX, y: trackFrame.minY, width: fillWidth, height: trackFrame.height))
        self.titleLabel.frame = CGRect(x: 14.0, y: 8.0, width: cardFrame.width - 78.0, height: 18.0)
        self.detailLabel.frame = CGRect(x: 14.0, y: 26.0, width: cardFrame.width - 28.0, height: 16.0)
        self.percentLabel.frame = CGRect(x: cardFrame.width - 64.0, y: 8.0, width: 50.0, height: 18.0)
    }

    func apply(_ progress: EngineConversationRestoreProgress) {
        self.fraction = CGFloat(min(1.0, max(0.0, progress.fraction)))
        let percent = Int((self.fraction * 100.0).rounded())
        self.percentLabel.text = "\(percent)%"
        if progress.finished {
            self.detailLabel.text = alkuL("Готово · чатов \(progress.chats), сообщения у \(progress.historyChats)", "Done · \(progress.chats) chats, messages for \(progress.historyChats)", "完成 · \(progress.chats) 个聊天，\(progress.historyChats) 个聊天的消息", "تم · \(progress.chats) محادثة، رسائل لـ \(progress.historyChats)")
        } else if progress.historyTotal > 0 {
            self.detailLabel.text = alkuL("Сообщения \(progress.historyChats) из \(progress.historyTotal)", "Messages \(progress.historyChats) of \(progress.historyTotal)", "消息 \(progress.historyChats) / \(progress.historyTotal)", "الرسائل \(progress.historyChats) من \(progress.historyTotal)")
        } else if progress.foldersTotal > 0 {
            self.detailLabel.text = alkuL("Папки \(progress.foldersDone) из \(progress.foldersTotal) · чатов \(progress.chats)", "Folders \(progress.foldersDone) of \(progress.foldersTotal) · \(progress.chats) chats", "文件夹 \(progress.foldersDone) / \(progress.foldersTotal) · \(progress.chats) 个聊天", "المجلدات \(progress.foldersDone) من \(progress.foldersTotal) · \(progress.chats) محادثة")
        } else {
            self.detailLabel.text = alkuL("Чаты: \(progress.chats)", "Chats: \(progress.chats)", "聊天：\(progress.chats)", "الدردشات: \(progress.chats)")
        }
        let trackWidth = self.trackNode.bounds.width
        if trackWidth > 0.0 {
            let fillWidth = max(4.0, floor(trackWidth * self.fraction))
            let frame = CGRect(x: self.trackNode.frame.minX, y: self.trackNode.frame.minY, width: fillWidth, height: self.trackNode.frame.height)
            UIView.animate(withDuration: 0.25, delay: 0.0, options: [.beginFromCurrentState, .curveEaseOut], animations: {
                self.fillNode.frame = frame
            })
        }
    }
}

public func alkuGramRestoreConversations(context: AccountContext, controller: ViewController?) {
    let presentationData = context.sharedContext.currentPresentationData.with { $0 }
    if alkuRestoreRunning.with({ $0 }) {
        return
    }
    let _ = alkuRestoreRunning.swap(true)
    // Keeps the app running while minimized, like the other background jobs (AlkuGramBackgroundKeepAlive).
    alkuGramBulkTaskBegan()
    let progressController = RestoreProgressController(presentationData: presentationData)
    alkuRestoreProgressController = progressController
    controller?.present(progressController, in: .window(.root), blockInteraction: false)
    alkuRestoreDisposable.set((context.engine.messages.restoreConversations()
    |> deliverOnMainQueue).start(next: { progress in
        progressController.apply(progress)
        guard progress.finished else {
            return
        }
        let _ = alkuRestoreRunning.swap(false)
        alkuGramBulkTaskEnded()
        Queue.mainQueue().after(2.2, {
            progressController.dismiss()
        })
    }))
}
