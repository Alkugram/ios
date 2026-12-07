import Foundation
import SwiftSignalKit

/// AlkuGram: how hard uploads and downloads push, chosen in AlkuGram settings ("Transfer Speed"). Read straight from
/// UserDefaults (`alkugram.transferSpeed`: 0 — Normal, as in Telegram; 1 — Fast, the default; 2 — Maximum), because
/// TelegramCore can't depend on the settings module. Extensions don't see the app's defaults and run Normal.
public struct AlkuGramTransferProfile: Equatable {
    /// Media messages of one chat uploading at the same time. Above 1 they are still sent strictly in order.
    public let uploadFilesPerChat: Int
    /// Parts of one file uploading at the same time.
    public let uploadParallelParts: Int
    /// Parts of one file over 512 KB downloading at the same time.
    public let downloadParallelParts: Int
    /// Files of one chat the download manager fetches at the same time.
    public let downloadFilesPerChat: Int
    /// Main-datacenter file connections and requests in flight on each.
    public let mainWorkers: Int
    public let mainRequestsPerWorker: Int

    /// Whether uploads run side by side, which needs the ordered send gate.
    public var uploadsInParallel: Bool {
        return self.uploadFilesPerChat > 1
    }

    public static let normal = AlkuGramTransferProfile(uploadFilesPerChat: 1, uploadParallelParts: 3, downloadParallelParts: 8, downloadFilesPerChat: 1, mainWorkers: 4, mainRequestsPerWorker: 3)
    public static let fast = AlkuGramTransferProfile(uploadFilesPerChat: 3, uploadParallelParts: 6, downloadParallelParts: 12, downloadFilesPerChat: 2, mainWorkers: 6, mainRequestsPerWorker: 4)
    public static let maximum = AlkuGramTransferProfile(uploadFilesPerChat: 5, uploadParallelParts: 10, downloadParallelParts: 16, downloadFilesPerChat: 3, mainWorkers: 8, mainRequestsPerWorker: 5)
}

public func alkuGramTransferSpeed() -> Int {
    guard let value = UserDefaults.standard.object(forKey: "alkugram.transferSpeed") as? Int else {
        return Bundle.main.bundlePath.hasSuffix(".appex") ? 0 : 1
    }
    return value
}

public func alkuGramTransferProfile() -> AlkuGramTransferProfile {
    switch alkuGramTransferSpeed() {
    case 0:
        return .normal
    case 2:
        return .maximum
    default:
        return .fast
    }
}

private let alkuGramTransferFloodLock = NSLock()
private var alkuGramLastTransferFloodStepDown: Double = 0.0
private let alkuGramTransferSpeedLoweredPipe = ValuePipe<Int>()

/// AlkuGram: the speed level the app dropped to after the server limited file transfers (FLOOD_WAIT). The app
/// shows a popup and updates its settings from it.
public var alkuGramTransferSpeedLowered: Signal<Int, NoError> {
    return alkuGramTransferSpeedLoweredPipe.signal()
}

/// AlkuGram: called for a flood-wait error on a file part. A plain FLOOD_WAIT means the parallel transfer is pushing
/// too hard, so the speed steps down one level (at most once a minute, to let the lower level prove itself).
/// FLOOD_PREMIUM_WAIT is Telegram's speed cap without Premium and has nothing to do with parallelism.
func alkuGramReportTransferFloodWait(_ error: String) {
    guard error.hasPrefix("FLOOD_WAIT") else {
        return
    }
    let current = alkuGramTransferSpeed()
    guard current > 0 else {
        return
    }
    alkuGramTransferFloodLock.lock()
    let now = CFAbsoluteTimeGetCurrent()
    if now - alkuGramLastTransferFloodStepDown < 60.0 {
        alkuGramTransferFloodLock.unlock()
        return
    }
    alkuGramLastTransferFloodStepDown = now
    alkuGramTransferFloodLock.unlock()
    
    let lowered = current - 1
    UserDefaults.standard.set(lowered, forKey: "alkugram.transferSpeed")
    Logger.shared.log("AlkuGram", "transfer speed lowered to \(lowered) after \(error)")
    alkuGramTransferSpeedLoweredPipe.putNext(lowered)
}
