import Foundation
import UIKit
import SwiftSignalKit
import TelegramCore
import Display
import AccountContext
import PresentationDataUtils
import TelegramUIPreferences
import ImageCompression

/// AlkuGram: photos and plugins. A photo sent from a chat passes through the plugins' photo hooks before it is
/// queued; an incoming one is read when a plugin asks for it (`AlkuGram.getPhoto`).
struct AlkuGramHookPhoto {
    var image: UIImage
    var caption: String
    /// Place among the photos sent together.
    var index: Int
    var count: Int
    var isImageChanged = false
}

enum AlkuGramPhotoHookOutcome {
    case send(AlkuGramHookPhoto)
    /// A plugin decided that this photo must not go out.
    case cancel
    /// A plugin failed: the user decides whether the photos go out as they were.
    case failure(String)
}

/// Reads and encodes the photos. Serial: on a concurrent queue a signal's completion can overtake its value and lose it.
let alkuGramPhotoQueue = Queue(name: "AlkuGramPhotos", qos: .userInitiated)

/// The photo a plugin may read. Not a self-destructing one, and not one from a chat that forbids saving.
func alkuGramReadablePhoto(in message: EngineMessage) -> TelegramMediaImage? {
    let rawMessage = message._asMessage()
    if rawMessage.containsSecretMedia || rawMessage.isCopyProtected() {
        return nil
    }
    return rawMessage.media.first(where: { $0 is TelegramMediaImage }) as? TelegramMediaImage
}

/// Main queue. Completes with nil when the photo can't be read within `seconds`.
func alkuGramLoadPhoto(context: AccountContext, reference: AnyMediaReference, image: TelegramMediaImage, seconds: Double) -> Signal<UIImage?, NoError> {
    guard let representation = largestImageRepresentation(image.representations) else {
        return .single(nil)
    }
    let load = Signal<UIImage?, NoError> { subscriber in
        let fetch = context.engine.resources.fetch(reference: reference.resourceReference(representation.resource), userLocation: .other, userContentType: .image).start(error: { _ in
            subscriber.putNext(nil)
            subscriber.putCompletion()
        })
        let data = (context.engine.resources.data(resource: EngineMediaResource(representation.resource))
        |> filter { $0.isComplete }
        |> take(1)
        |> deliverOn(alkuGramPhotoQueue)).start(next: { data in
            subscriber.putNext(data.read().flatMap { AlkuGramPhotoEdits.image(data: $0) })
            subscriber.putCompletion()
        })
        return ActionDisposable {
            fetch.dispose()
            data.dispose()
        }
    }
    return load
    |> take(1)
    |> timeout(seconds, queue: Queue.concurrentDefaultQueue(), alternate: .single(nil))
    |> deliverOnMainQueue
}

/// A local photo with this picture in place of the original one.
private func alkuGramPhotoMedia(context: AccountContext, image: UIImage, replacing original: TelegramMediaImage) -> TelegramMediaImage? {
    // Encoded and sized as Telegram's own photos are. The server makes another file of any other JPEG, while the chat goes
    // on reading the one on the device by the server's byte counts, and shows it cut off.
    let originalSide = original.representations.map { max($0.dimensions.width, $0.dimensions.height) }.max() ?? 1280
    let image = AlkuGramPhotoEdits.resized(image, maxSide: originalSide > 1280 ? 2560.0 : 1280.0)
    let tempFile = EngineTempBox.shared.tempFile(fileName: "file")
    defer {
        EngineTempBox.shared.dispose(tempFile)
    }
    guard let data = compressImageToJPEG(image, quality: 0.6, tempFilePath: tempFile.path), let previewData = AlkuGramPhotoEdits.jpeg(image, maxSide: 320.0, quality: 0.6) else {
        return nil
    }
    let previewSize = AlkuGramPhotoEdits.resized(image, maxSide: 320.0).size
    var representations: [TelegramMediaImageRepresentation] = []
    for (data, size) in [(previewData, previewSize), (data, image.size)] {
        let resource = LocalFileMediaResource(fileId: Int64.random(in: Int64.min ... Int64.max), size: Int64(data.count))
        context.engine.resources.storeResourceData(id: EngineMediaResource(resource).id, data: data, synchronous: true)
        representations.append(TelegramMediaImageRepresentation(dimensions: PixelDimensions(size), resource: resource, progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false))
    }
    // The moving part of a live photo still shows the original.
    var flags = original.flags
    flags.remove(.isLivePhoto)
    return TelegramMediaImage(imageId: EngineMedia.Id(namespace: Namespaces.Media.LocalImage, id: Int64.random(in: Int64.min ... Int64.max)), representations: representations, immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: flags)
}

private func alkuGramOutgoingPhoto(_ message: EnqueueMessage) -> (reference: AnyMediaReference, image: TelegramMediaImage)? {
    guard case let .message(_, _, _, mediaReference, _, _, _, _, _, _) = message, let mediaReference, let image = mediaReference.media as? TelegramMediaImage, image.imageId.namespace == Namespaces.Media.LocalImage else {
        return nil
    }
    return (mediaReference, image)
}

/// Runs the photos of one send through the plugins, one after another. Main queue; alive until it completes.
private final class AlkuGramPhotoHookRun {
    enum Result {
        /// What to send; empty when plugins cancelled everything.
        case messages([EnqueueMessage])
        case failure(String)
    }

    private let context: AccountContext
    private let chatId: Int64
    private let chatTitle: String
    private let messages: [EnqueueMessage]
    private let photoIndices: [Int]
    private var results: [EnqueueMessage?]
    private let completion: (Result) -> Void

    init(context: AccountContext, chatId: Int64, chatTitle: String, messages: [EnqueueMessage], completion: @escaping (Result) -> Void) {
        self.context = context
        self.chatId = chatId
        self.chatTitle = chatTitle
        self.messages = messages
        self.photoIndices = messages.indices.filter { alkuGramOutgoingPhoto(messages[$0]) != nil }
        self.results = messages
        self.completion = completion
    }

    func run(position: Int = 0) {
        guard position < self.photoIndices.count else {
            self.completion(.messages(self.results.compactMap { $0 }))
            return
        }
        let index = self.photoIndices[position]
        // `results`, not `messages`: a cancelled photo may have handed its caption over.
        guard let message = self.results[index], case let .message(text, _, _, _, _, _, _, _, _, _) = message, let (reference, image) = alkuGramOutgoingPhoto(message) else {
            self.run(position: position + 1)
            return
        }
        let _ = alkuGramLoadPhoto(context: self.context, reference: reference, image: image, seconds: 20.0).start(next: { loaded in
            guard let loaded else {
                self.completion(.failure(alkuL("Не удалось прочитать фото.", "The photo can't be read.", "无法读取照片。", "تعذّرت قراءة الصورة.")))
                return
            }
            let photo = AlkuGramHookPhoto(image: loaded, caption: text, index: position, count: self.photoIndices.count)
            AlkuGramPluginManager.shared.processOutgoingPhoto(photo, chatId: self.chatId, chatTitle: self.chatTitle, completion: { outcome in
                switch outcome {
                case let .send(updated):
                    guard let updatedMessage = self.message(message, updated: updated, image: image) else {
                        self.completion(.failure(alkuL("Не удалось сохранить изменённое фото.", "The edited photo can't be saved.", "无法保存编辑后的照片。", "تعذّر حفظ الصورة المعدّلة.")))
                        return
                    }
                    self.results[index] = updatedMessage
                case .cancel:
                    self.results[index] = nil
                    self.handOverCaption(of: message, position: position)
                case let .failure(text):
                    self.completion(.failure(text))
                    return
                }
                self.run(position: position + 1)
            })
        })
    }

    private func message(_ message: EnqueueMessage, updated: AlkuGramHookPhoto, image: TelegramMediaImage) -> EnqueueMessage? {
        guard case let .message(text, attributes, inlineStickers, mediaReference, threadId, replyToMessageId, replyToStoryId, localGroupingKey, correlationId, bubbleUpEmojiOrStickersets) = message else {
            return message
        }
        var updatedReference = mediaReference
        if updated.isImageChanged {
            guard let media = alkuGramPhotoMedia(context: self.context, image: updated.image, replacing: image) else {
                return nil
            }
            updatedReference = .standalone(media: media)
        }
        var updatedAttributes = attributes
        if updated.caption != text {
            // The old formatting points into the old caption.
            updatedAttributes.removeAll(where: { $0 is TextEntitiesMessageAttribute })
        }
        return .message(text: updated.caption, attributes: updatedAttributes, inlineStickers: inlineStickers, mediaReference: updatedReference, threadId: threadId, replyToMessageId: replyToMessageId, replyToStoryId: replyToStoryId, localGroupingKey: localGroupingKey, correlationId: correlationId, bubbleUpEmojiOrStickersets: bubbleUpEmojiOrStickersets)
    }

    /// An album's caption is on one of its photos. When a plugin drops that photo, the next one gets the caption.
    private func handOverCaption(of message: EnqueueMessage, position: Int) {
        guard case let .message(text, attributes, _, _, _, _, _, groupingKey, _, _) = message, !text.isEmpty, let groupingKey, position + 1 < self.photoIndices.count else {
            return
        }
        let nextIndex = self.photoIndices[position + 1]
        guard case let .message(nextText, nextAttributes, inlineStickers, mediaReference, threadId, replyToMessageId, replyToStoryId, nextGroupingKey, correlationId, bubbleUpEmojiOrStickersets) = self.messages[nextIndex], nextText.isEmpty, nextGroupingKey == groupingKey else {
            return
        }
        let updatedAttributes = nextAttributes + attributes.filter { $0 is TextEntitiesMessageAttribute }
        self.results[nextIndex] = .message(text: text, attributes: updatedAttributes, inlineStickers: inlineStickers, mediaReference: mediaReference, threadId: threadId, replyToMessageId: replyToMessageId, replyToStoryId: replyToStoryId, localGroupingKey: nextGroupingKey, correlationId: correlationId, bubbleUpEmojiOrStickersets: bubbleUpEmojiOrStickersets)
    }
}

extension ChatControllerImpl {
    /// Passes the photos among `messages` through the plugins and hands the result to `enqueue`. Returns nil when no
    /// plugin has a photo hook or there is no photo: the caller sends at once, as without plugins. The chat is kept until
    /// the photos are sent, so that leaving it while a plugin works loses nothing.
    func alkuGramPhotoHooks(messages: [EnqueueMessage], peerId: EnginePeer.Id, enqueue: @escaping ([EnqueueMessage]) -> Signal<[EngineMessage.Id?], NoError>) -> Signal<[EngineMessage.Id?], NoError>? {
        guard messages.contains(where: { alkuGramOutgoingPhoto($0) != nil }), AlkuGramPluginManager.shared.hasPhotoHooks else {
            return nil
        }
        let context = self.context
        let chatTitle = self.presentationInterfaceState.renderedPeer?.peer.flatMap { EnginePeer($0).debugDisplayTitle } ?? ""
        // The composer empties when the sent message shows up. When something isn't sent, that must not wait for
        // somebody else's message.
        let cancelComposerUpdate: () -> Void = {
            self.layoutActionOnViewTransitionAction = nil
            self.chatDisplayNode.historyNode.layoutActionOnViewTransition = nil
            self.chatDisplayNode.messageTransitionNode.alkuGramCancelPendingItems()
        }
        let processed = Signal<[EnqueueMessage], NoError> { subscriber in
            var isFinished = false
            Queue.mainQueue().after(1.0) {
                if !isFinished {
                    AlkuGramPluginManager.shared.showPhotoProgress()
                }
            }
            let finish: ([EnqueueMessage]) -> Void = { result in
                if result.count != messages.count {
                    cancelComposerUpdate()
                }
                subscriber.putNext(result)
                subscriber.putCompletion()
            }
            AlkuGramPhotoHookRun(context: context, chatId: peerId.toInt64(), chatTitle: chatTitle, messages: messages, completion: { result in
                isFinished = true
                switch result {
                case let .messages(updated):
                    finish(updated)
                case let .failure(text):
                    let presentationData = self.presentationData
                    context.sharedContext.presentGlobalController(textAlertController(context: context, title: alkuL("Плагин не обработал фото", "The Plugin Didn’t Process the Photo", "插件未处理照片", "لم يعالج المكوّن الإضافي الصورة"), text: text + "\n\n" + alkuL("Отправить без обработки?", "Send without processing?", "不处理直接发送？", "هل تريد الإرسال دون معالجة؟"), actions: [
                        TextAlertAction(type: .genericAction, title: presentationData.strings.Common_Cancel, action: { finish([]) }),
                        TextAlertAction(type: .defaultAction, title: alkuL("Отправить", "Send", "发送", "إرسال"), action: { finish(messages) })
                    ], dismissOnOutsideTap: false), nil)
                }
            }).run()
            return EmptyDisposable
        }
        return processed
        |> runOn(Queue.mainQueue())
        |> mapToSignal { messages -> Signal<[EngineMessage.Id?], NoError> in
            if messages.isEmpty {
                return .single([])
            }
            return enqueue(messages)
        }
    }
}
