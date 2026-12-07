import Foundation
import SwiftSignalKit

/// AlkuGram: Spy Mode for stories. With it on, a story is marked read on this device only (`stories.readStories` and
/// `stories.incrementStoryViews` are not sent), so the author does not see the view. The mode itself is the
/// "alkugram.spyMode" UserDefaults flag of `AlkuGramSettingsStore`, read here directly because TelegramCore cannot
/// depend on TelegramUIPreferences.
///
/// While the story viewer asks "watch secretly?", the views it produces are held and then sent or dropped by the answer,
/// so a story that is already showing behind the question is not reported before the user has chosen.
public enum AlkuGramStorySpy {
    private static let lock = NSLock()
    private static var asking = false
    private static var held: [(Bool) -> Void] = []

    public static var isSpyModeOn: Bool {
        return UserDefaults.standard.bool(forKey: "alkugram.spyMode")
    }

    /// The viewer starts asking: views are held until `finishAsking`.
    public static func beginAsking() {
        self.lock.lock()
        self.asking = true
        self.lock.unlock()
    }

    /// The question is answered (or was never needed): held views go out unless `spy`.
    public static func finishAsking(spy: Bool) {
        self.lock.lock()
        self.asking = false
        let pending = self.held
        self.held = []
        self.lock.unlock()
        for perform in pending {
            perform(!spy)
        }
    }

    /// Runs `perform` with whether the view is to be reported: now unless a question is pending, then after its answer.
    static func perform(_ perform: @escaping (Bool) -> Void) {
        self.lock.lock()
        if self.asking {
            self.held.append(perform)
            self.lock.unlock()
            return
        }
        self.lock.unlock()
        perform(!self.isSpyModeOn)
    }
}
