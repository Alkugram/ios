import Foundation
import TelegramUIPreferences
import UIKit
import Display
import TelegramPresentationData
import ComponentFlow
import AccountContext
import ViewControllerComponent
import MultilineTextComponent
import BalancedTextComponent
import ButtonComponent
import BundleIconComponent
import Markdown
import ResizableSheetComponent
import GlassBarButtonComponent

/// AlkuGram: one-time welcome sheet shown after the first sign-in, styled like the profile rating sheet.
private final class AlkuGramWelcomeSheetContent: Component {
    typealias EnvironmentType = ViewControllerComponentContainer.Environment

    let openChannel: () -> Void

    init(openChannel: @escaping () -> Void) {
        self.openChannel = openChannel
    }

    static func ==(lhs: AlkuGramWelcomeSheetContent, rhs: AlkuGramWelcomeSheetContent) -> Bool {
        return true
    }

    final class View: UIView {
        private let title = ComponentView<Empty>()
        private let descriptionText = ComponentView<Empty>()
        private var items: [ComponentView<Empty>] = []
        private let footerText = ComponentView<Empty>()

        private var component: AlkuGramWelcomeSheetContent?

        override init(frame: CGRect) {
            super.init(frame: frame)
        }

        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        func update(component: AlkuGramWelcomeSheetContent, availableSize: CGSize, state: EmptyComponentState, environment: Environment<ViewControllerComponentContainer.Environment>, transition: ComponentTransition) -> CGSize {
            self.component = component
            let environment = environment[ViewControllerComponentContainer.Environment.self].value
            let theme = environment.theme
            let sideInset: CGFloat = 16.0 + environment.safeInsets.left
            let textWidth = availableSize.width - sideInset * 2.0

            var contentHeight: CGFloat = 76.0

            let titleSize = self.title.update(
                transition: .immediate,
                component: AnyComponent(MultilineTextComponent(
                    text: .plain(NSAttributedString(string: alkuL("Добро пожаловать\nв AlkuGram", "Welcome\nto AlkuGram", "欢迎使用\nAlkuGram", "مرحبًا بك\nفي AlkuGram"), font: Font.bold(26.0), textColor: theme.list.itemPrimaryTextColor)),
                    horizontalAlignment: .center,
                    maximumNumberOfLines: 0
                )),
                environment: {},
                containerSize: CGSize(width: textWidth, height: 1000.0)
            )
            if let titleView = self.title.view {
                if titleView.superview == nil {
                    self.addSubview(titleView)
                }
                titleView.frame = CGRect(origin: CGPoint(x: floor((availableSize.width - titleSize.width) * 0.5), y: contentHeight), size: titleSize)
            }
            contentHeight += titleSize.height + 12.0

            let descriptionSize = self.descriptionText.update(
                transition: .immediate,
                component: AnyComponent(BalancedTextComponent(
                    text: .plain(NSAttributedString(string: alkuL("Привычный Telegram — и то, чего в нём не хватает.", "The Telegram you know — plus what it’s missing.", "你所熟悉的 Telegram——以及它所缺少的功能。", "Telegram الذي تعرفه — وما ينقصه."), font: Font.regular(15.0), textColor: theme.list.itemPrimaryTextColor)),
                    horizontalAlignment: .center,
                    maximumNumberOfLines: 0,
                    lineSpacing: 0.2
                )),
                environment: {},
                containerSize: CGSize(width: textWidth, height: 1000.0)
            )
            if let descriptionView = self.descriptionText.view {
                if descriptionView.superview == nil {
                    self.addSubview(descriptionView)
                }
                descriptionView.frame = CGRect(origin: CGPoint(x: floor((availableSize.width - descriptionSize.width) * 0.5), y: contentHeight), size: descriptionSize)
            }
            contentHeight += descriptionSize.height + 28.0

            struct Item {
                let title: String
                let text: String
                let icon: String
            }
            #if ALKUGRAM_APPSTORE
            let items: [Item] = [
                Item(title: alkuL("Цены подарков", "Gift Prices", "礼物价格", "أسعار الهدايا"), text: alkuL("Цены коллекционных подарков с маркетов Portals и MRKT.", "Collectible gift prices from the Portals and MRKT marketplaces.", "来自 Portals 和 MRKT 市场的收藏礼物价格。", "أسعار الهدايا القابلة للجمع من سوقي Portals وMRKT."), icon: "Chat/Context Menu/Forward"),
                Item(title: alkuL("Звук и видео", "Sound and Video", "声音和视频", "الصوت والفيديو"), text: alkuL("Эквалайзер, шумоподавление голосовых, длинные видеосообщения.", "Equalizer, voice message noise reduction, long video messages.", "均衡器、语音消息降噪、长视频消息。", "معادل الصوت، تقليل ضوضاء الرسائل الصوتية، رسائل فيديو طويلة."), icon: "Chat/Context Menu/Customize"),
                Item(title: alkuL("Оформление под себя", "Your Own Look", "个性化外观", "مظهرك الخاص"), text: alkuL("Жидкое стекло, прозрачность пузырей, секунды во времени, точные просмотры.", "Liquid glass, bubble transparency, seconds in time, exact view counts.", "液态玻璃、气泡透明度、时间精确到秒、精确浏览次数。", "زجاج سائل، شفافية الفقاعات، الثواني في الوقت، وأعداد المشاهدات الدقيقة."), icon: "Chat/Context Menu/Customize")
            ]
            #else
            let items: [Item] = [
                Item(title: alkuL("Невидимость", "Invisibility", "隐身", "الاختفاء"), text: alkuL("Читайте без галочек и не светитесь «в сети».", "Read without read receipts and without showing “online”.", "阅读时不显示已读回执，也不显示「在线」。", "اقرأ دون إشعارات القراءة ودون إظهار «متصل»."), icon: "Chat/Context Menu/EyeLocked"),
                Item(title: alkuL("Ничего не пропадёт", "Nothing Disappears", "内容不丢失", "لا يختفي شيء"), text: alkuL("Удалённые и исчезающие сообщения, прежние версии правок остаются у вас.", "Deleted and disappearing messages and previous edit versions stay with you.", "已删除和消失的消息以及先前的编辑版本会保留在你这里。", "تبقى الرسائل المحذوفة والختامية وإصدارات التعديل السابقة لديك."), icon: "Chat/Context Menu/Delete"),
                Item(title: alkuL("Больше в чатах", "More in Chats", "更多聊天", "المزيد في المحادثات"), text: alkuL("Повтор отправки, вечная активность, переход к оригиналу пересланного, авторы у треков.", "Repeat sending, endless activity, jump to the original of forwards, track artists.", "重复发送、持续活动、跳转到转发原文、曲目作者。", "تكرار الإرسال، النشاط الدائم، الانتقال إلى أصل إعادة التوجيه، فنانو المقطع."), icon: "Chat/Context Menu/Forward"),
                Item(title: alkuL("Оформление под себя", "Your Own Look", "个性化外观", "مظهرك الخاص"), text: alkuL("Жидкое стекло, прозрачность пузырей, секунды во времени, точные просмотры.", "Liquid glass, bubble transparency, seconds in time, exact view counts.", "液态玻璃、气泡透明度、时间精确到秒、精确浏览次数。", "زجاج سائل، شفافية الفقاعات، الثواني في الوقت، وأعداد المشاهدات الدقيقة."), icon: "Chat/Context Menu/Customize")
            ]
            #endif

            for i in 0 ..< items.count {
                if i != 0 {
                    contentHeight += 22.0
                }
                let item = items[i]
                let itemView: ComponentView<Empty>
                if self.items.count > i {
                    itemView = self.items[i]
                } else {
                    itemView = ComponentView()
                    self.items.append(itemView)
                }
                let itemSize = itemView.update(
                    transition: .immediate,
                    component: AnyComponent(ItemComponent(
                        theme: theme,
                        title: item.title,
                        text: item.text,
                        badge: "",
                        isBadgeAccent: true,
                        icon: item.icon
                    )),
                    environment: {},
                    containerSize: CGSize(width: textWidth, height: 10000.0)
                )
                if let itemComponentView = itemView.view {
                    if itemComponentView.superview == nil {
                        self.addSubview(itemComponentView)
                    }
                    itemComponentView.frame = CGRect(origin: CGPoint(x: sideInset, y: contentHeight), size: itemSize)
                }
                contentHeight += itemSize.height
            }

            contentHeight += 26.0

            let footerSize = self.footerText.update(
                transition: .immediate,
                component: AnyComponent(BalancedTextComponent(
                    text: .markdown(
                        text: alkuL("Настройки — значок глаза в шапке списка чатов.\nНовости и обновления — [@Alkugram](alkugram)", "Settings — the eye icon at the top of the chat list.\nNews and updates — [@Alkugram](alkugram)", "设置 — 聊天列表顶部的眼睛图标。\n新闻与更新 — [@Alkugram](alkugram)", "الإعدادات — أيقونة العين أعلى قائمة المحادثات.\nالأخبار والتحديثات — [@Alkugram](alkugram)"),
                        attributes: MarkdownAttributes(
                            body: MarkdownAttributeSet(font: Font.regular(14.0), textColor: theme.list.itemSecondaryTextColor),
                            bold: MarkdownAttributeSet(font: Font.semibold(14.0), textColor: theme.list.itemSecondaryTextColor),
                            link: MarkdownAttributeSet(font: Font.semibold(14.0), textColor: theme.list.itemAccentColor),
                            linkAttribute: { url in
                                return ("URL", url)
                            }
                        )
                    ),
                    horizontalAlignment: .center,
                    maximumNumberOfLines: 0,
                    lineSpacing: 0.2,
                    highlightColor: theme.list.itemAccentColor.withMultipliedAlpha(0.1),
                    highlightAction: { attributes in
                        if let _ = attributes[NSAttributedString.Key(rawValue: "URL")] {
                            return NSAttributedString.Key(rawValue: "URL")
                        } else {
                            return nil
                        }
                    },
                    tapAction: { [weak self] _, _ in
                        self?.component?.openChannel()
                    }
                )),
                environment: {},
                containerSize: CGSize(width: textWidth, height: 1000.0)
            )
            if let footerView = self.footerText.view {
                if footerView.superview == nil {
                    self.addSubview(footerView)
                }
                footerView.frame = CGRect(origin: CGPoint(x: floor((availableSize.width - footerSize.width) * 0.5), y: contentHeight), size: footerSize)
            }
            contentHeight += footerSize.height

            contentHeight += 113.0
            return CGSize(width: availableSize.width, height: contentHeight)
        }
    }

    func makeView() -> View {
        return View(frame: CGRect())
    }

    func update(view: View, availableSize: CGSize, state: EmptyComponentState, environment: Environment<ViewControllerComponentContainer.Environment>, transition: ComponentTransition) -> CGSize {
        return view.update(component: self, availableSize: availableSize, state: state, environment: environment, transition: transition)
    }
}

private final class AlkuGramWelcomeSheetComponent: CombinedComponent {
    typealias EnvironmentType = ViewControllerComponentContainer.Environment

    let openChannel: () -> Void

    init(openChannel: @escaping () -> Void) {
        self.openChannel = openChannel
    }

    static func ==(lhs: AlkuGramWelcomeSheetComponent, rhs: AlkuGramWelcomeSheetComponent) -> Bool {
        return true
    }

    static var body: Body {
        let sheet = Child(ResizableSheetComponent<(EnvironmentType)>.self)
        let animateOut = StoredActionSlot(Action<Void>.self)

        return { context in
            let environment = context.environment[EnvironmentType.self]
            let controller = environment.controller

            let dismiss: (Bool) -> Void = { animated in
                if animated {
                    animateOut.invoke(Action { _ in
                        controller()?.dismiss(completion: nil)
                    })
                } else {
                    controller()?.dismiss(completion: nil)
                }
            }

            let theme = environment.theme.withModalBlocksBackground()
            let openChannel = context.component.openChannel

            let sheet = sheet.update(
                component: ResizableSheetComponent<EnvironmentType>(
                    content: AnyComponent<EnvironmentType>(AlkuGramWelcomeSheetContent(
                        openChannel: {
                            dismiss(true)
                            openChannel()
                        }
                    )),
                    titleItem: nil,
                    leftItem: AnyComponent(
                        GlassBarButtonComponent(
                            size: CGSize(width: 44.0, height: 44.0),
                            backgroundColor: nil,
                            isDark: theme.overallDarkAppearance,
                            state: .glass,
                            component: AnyComponentWithIdentity(id: "close", component: AnyComponent(
                                BundleIconComponent(
                                    name: "Navigation/Close",
                                    tintColor: theme.chat.inputPanel.panelControlColor
                                )
                            )),
                            action: { _ in
                                dismiss(true)
                            }
                        )
                    ),
                    hasTopEdgeEffect: false,
                    bottomItem: AnyComponent(
                        ButtonComponent(
                            background: ButtonComponent.Background(
                                style: .glass,
                                color: environment.theme.list.itemCheckColors.fillColor,
                                foreground: environment.theme.list.itemCheckColors.foregroundColor,
                                pressedColor: environment.theme.list.itemCheckColors.fillColor.withMultipliedAlpha(0.9)
                            ),
                            content: AnyComponentWithIdentity(
                                id: AnyHashable(0),
                                component: AnyComponent(ButtonTextContentComponent(
                                    text: alkuL("Начать", "Start", "开始", "ابدأ"),
                                    badge: 0,
                                    textColor: environment.theme.list.itemCheckColors.foregroundColor,
                                    badgeBackground: environment.theme.list.itemCheckColors.foregroundColor,
                                    badgeForeground: environment.theme.list.itemCheckColors.fillColor
                                ))
                            ),
                            action: {
                                dismiss(true)
                            }
                        )
                    ),
                    backgroundColor: .color(theme.actionSheet.opaqueItemBackgroundColor),
                    animateOut: animateOut
                ),
                environment: {
                    environment
                    ResizableSheetComponentEnvironment(
                        theme: theme,
                        statusBarHeight: environment.statusBarHeight,
                        safeInsets: environment.safeInsets,
                        inputHeight: 0.0,
                        metrics: environment.metrics,
                        deviceMetrics: environment.deviceMetrics,
                        isDisplaying: environment.value.isVisible,
                        isCentered: environment.metrics.widthClass == .regular,
                        screenSize: context.availableSize,
                        regularMetricsSize: CGSize(width: 430.0, height: 900.0),
                        dismiss: { animated in
                            dismiss(animated)
                        }
                    )
                },
                availableSize: context.availableSize,
                transition: context.transition
            )

            context.add(sheet
                .position(CGPoint(x: context.availableSize.width / 2.0, y: context.availableSize.height / 2.0))
            )

            return context.availableSize
        }
    }
}

public final class AlkuGramWelcomeScreen: ViewControllerComponentContainer {
    private static let shownKey = "alkugram.welcomeShown"

    /// True until the sheet has been presented once on this device.
    public static var shouldShow: Bool {
        return !UserDefaults.standard.bool(forKey: AlkuGramWelcomeScreen.shownKey)
    }

    public static func markShown() {
        UserDefaults.standard.set(true, forKey: AlkuGramWelcomeScreen.shownKey)
    }

    public init(context: AccountContext, openChannel: @escaping () -> Void) {
        super.init(
            context: context,
            component: AlkuGramWelcomeSheetComponent(openChannel: openChannel),
            navigationBarAppearance: .none,
            statusBarStyle: .ignore,
            theme: .default
        )

        self.statusBar.statusBarStyle = .Ignore
        self.navigationPresentation = .flatModal
        self.blocksBackgroundWhenInOverlay = true
    }

    required public init(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}
