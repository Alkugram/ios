import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import TelegramUIPreferences
import AccountContext

/// AlkuGram: a long job (mass block, answering join requests) that runs on its own, independent of the screen
/// that started it. Progress "N of M" with a Cancel button stays at the bottom of the window until it finishes,
/// and the app is kept awake in the background meanwhile (see alkuGramBulkTasksRunning).
public enum AlkuGramBackgroundTaskEvent {
    case progress(fraction: Double, text: String)
    case finished(text: String, actionTitle: String?, action: (() -> Void)?)
    case failed(text: String)
}

public final class AlkuGramBulkTask {
    private static var running: [AlkuGramBulkTask] = []

    private let disposable = MetaDisposable()
    private weak var overlay: UndoOverlayController?
    private var cancelled = false
    private var finished = false

    private init() {
    }

    /// Runs `step(i)` for i in 0..<count one after another, with `pause` seconds between steps.
    public static func run(context: AccountContext, title: String, count: Int, pause: Double, step: @escaping (Int) -> Signal<Never, NoError>, doneText: @escaping (Int) -> String) {
        let task = AlkuGramBulkTask()
        AlkuGramBulkTask.running.append(task)
        alkuGramBulkTaskBegan()

        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
        let progressText: (Int) -> String = { done in
            return alkuL("\(done) из \(count)", "\(done) of \(count)", "\(done) / \(count)", "\(done) من \(count)")
        }
        let overlay = UndoOverlayController(presentationData: presentationData, content: .progress(progress: 0.0, title: title, text: progressText(0), undoText: alkuL("Отмена", "Cancel", "取消", "إلغاء")), elevatedLayout: false, action: { [weak task] action in
            if case .undo = action {
                task?.cancel(context: context, title: title, done: nil)
            }
            return false
        })
        overlay.alkuGramPersistent = true
        task.overlay = overlay
        context.sharedContext.mainWindow?.present(overlay, on: .root)

        var done = 0
        func next(_ index: Int) -> Signal<Never, NoError> {
            if index >= count {
                return .complete()
            }
            var signal = step(index)
            |> then(Signal<Never, NoError>.complete() |> deliverOnMainQueue |> afterCompleted {
                done = index + 1
                task.overlay?.content = .progress(progress: CGFloat(done) / CGFloat(max(1, count)), title: title, text: progressText(done), undoText: alkuL("Отмена", "Cancel", "取消", "إلغاء"))
            })
            if pause > 0.0 && index + 1 < count {
                signal = signal |> then(Signal<Never, NoError>.complete() |> delay(pause, queue: Queue.concurrentDefaultQueue()))
            }
            return signal |> then(deferred { next(index + 1) })
        }

        task.disposable.set((next(0) |> deliverOnMainQueue).start(completed: { [weak task] in
            guard let task, !task.cancelled else {
                return
            }
            task.finish()
            if let overlay = task.overlay {
                overlay.content = .actionSucceeded(title: title, text: doneText(done), cancel: nil, destructive: false)
            } else {
                context.sharedContext.mainWindow?.present(UndoOverlayController(presentationData: presentationData, content: .succeed(text: doneText(done), timeout: nil, customUndoText: nil), elevatedLayout: false, action: { _ in return false }), on: .root)
            }
        }))
        task.cancelDone = { done }
    }

    /// One request that does the whole job on the server: shows an indeterminate progress and the result.
    public static func runSingle(context: AccountContext, title: String, text: String, signal: Signal<Never, NoError>, doneText: String) {
        self.run(context: context, title: title, count: 1, pause: 0.0, step: { _ in signal }, doneText: { _ in doneText })
        if let task = AlkuGramBulkTask.running.last {
            task.overlay?.content = .progress(progress: 0.0, title: title, text: text, undoText: nil)
        }
    }

    /// A long job with its own progress (chat export, restore): the bar shows `progress` events, and the last event
    /// says how it ended. A finished job can leave a button (Share, Open) that stays on screen for a while.
    public static func runBackground(context: AccountContext, title: String, initialText: String, signal: Signal<AlkuGramBackgroundTaskEvent, NoError>) {
        let task = AlkuGramBulkTask()
        AlkuGramBulkTask.running.append(task)
        alkuGramBulkTaskBegan()

        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
        let cancelText = alkuL("Отмена", "Cancel", "取消", "إلغاء")
        let overlay = UndoOverlayController(presentationData: presentationData, content: .progress(progress: 0.0, title: title, text: initialText, undoText: cancelText), elevatedLayout: false, action: { [weak task] action in
            guard let task, case .undo = action else {
                return false
            }
            if task.finished {
                task.doneAction?()
                task.doneAction = nil
                return true
            }
            task.cancelled = true
            task.disposable.set(nil)
            task.finish()
            context.sharedContext.mainWindow?.present(UndoOverlayController(presentationData: presentationData, content: .info(title: title, text: alkuL("Остановлено", "Stopped", "已停止", "متوقف"), timeout: nil, customUndoText: nil), elevatedLayout: false, action: { _ in return false }), on: .root)
            return false
        })
        overlay.alkuGramPersistent = true
        task.overlay = overlay
        context.sharedContext.mainWindow?.present(overlay, on: .root)

        task.disposable.set((signal |> deliverOnMainQueue).start(next: { [weak task] event in
            guard let task, !task.cancelled, !task.finished else {
                return
            }
            switch event {
            case let .progress(fraction, text):
                task.overlay?.content = .progress(progress: CGFloat(min(1.0, max(0.0, fraction))), title: title, text: text, undoText: cancelText)
            case let .finished(text, actionTitle, action):
                task.finish()
                task.doneAction = action
                let content: UndoOverlayContent = .info(title: title, text: text, timeout: action != nil ? 20.0 : nil, customUndoText: action != nil ? actionTitle : nil)
                if let overlay = task.overlay {
                    overlay.content = content
                } else {
                    // The bar was swiped away meanwhile: say it once more.
                    context.sharedContext.mainWindow?.present(UndoOverlayController(presentationData: presentationData, content: content, elevatedLayout: false, action: { action in
                        if case .undo = action {
                            task.doneAction?()
                            task.doneAction = nil
                            return true
                        }
                        return false
                    }), on: .root)
                }
            case let .failed(text):
                task.finish()
                let content: UndoOverlayContent = .info(title: title, text: text, timeout: nil, customUndoText: nil)
                if let overlay = task.overlay {
                    overlay.content = content
                } else {
                    context.sharedContext.mainWindow?.present(UndoOverlayController(presentationData: presentationData, content: content, elevatedLayout: false, action: { _ in return false }), on: .root)
                }
            }
        }))
    }

    private var doneAction: (() -> Void)?
    private var cancelDone: (() -> Int)?

    private func cancel(context: AccountContext, title: String, done: Int?) {
        if self.cancelled || self.finished {
            return
        }
        self.cancelled = true
        self.disposable.set(nil)
        let done = self.cancelDone?() ?? 0
        self.finish()
        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
        context.sharedContext.mainWindow?.present(UndoOverlayController(presentationData: presentationData, content: .info(title: title, text: alkuL("Остановлено: выполнено \(done)", "Stopped: \(done) done", "已停止：完成 \(done)", "توقف: اكتمل \(done)"), timeout: nil, customUndoText: nil), elevatedLayout: false, action: { _ in return false }), on: .root)
    }

    private func finish() {
        if self.finished {
            return
        }
        self.finished = true
        self.overlay?.alkuGramPersistent = false
        alkuGramBulkTaskEnded()
        AlkuGramBulkTask.running.removeAll(where: { $0 === self })
    }
}
