import Foundation
import Display
import SwiftSignalKit
import TelegramPresentationData
import AccountContext

/// Runs `signal` (`saveToCameraRoll`) and shows what becomes of it. A save that takes a moment gets the progress screen, with
/// Cancel, so nobody taps "Save" again while a video is still on its way; a quick one goes straight to `saved`. Nothing is
/// reported as saved unless it is: the signal explains a failure itself.
public func startSaveWithProgress(context: AccountContext, signal: Signal<Float, NoError>, present: @escaping (ViewController) -> Void, saved: @escaping () -> Void) {
    let strings = context.sharedContext.currentPresentationData.with { $0 }.strings
    let disposable = MetaDisposable()
    var progress: Float = 0.0
    var isFinished = false
    // Held by the presentation, like every controller on screen.
    weak var screen: SaveProgressScreen?

    disposable.set((signal
    |> deliverOnMainQueue).start(next: { value in
        progress = value
        if value < 1.0 {
            screen?.content = .progress(strings.Story_TooltipSaving, value)
        }
    }, completed: {
        isFinished = true
        if progress >= 1.0 {
            if let screen {
                screen.content = .completion(strings.Story_TooltipSaved)
            } else {
                saved()
            }
        } else {
            screen?.dismiss()
        }
    }))
    Queue.mainQueue().after(0.5, {
        if isFinished {
            return
        }
        let progressScreen = SaveProgressScreen(context: context, content: .progress(strings.Story_TooltipSaving, progress))
        progressScreen.cancelled = {
            isFinished = true
            disposable.dispose()
        }
        screen = progressScreen
        present(progressScreen)
    })
}
