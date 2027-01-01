import XCTest
import Postbox
import TelegramApi
@testable import TelegramCore

/// A video message with a shape of its own or with both cameras: what is sent says how to show it.
final class VideoMessageDisplaySendTests: XCTestCase {
    private let display = VideoMessageDisplayMetadata(events: [
        VideoMessageDisplayMetadata.Event(isInstant: true, pts: 0, data: .trackMap(primary: VideoMessageDisplayMetadata.TrackRect(x: 0, y: 2400, width: 4800, height: 4800), secondary: VideoMessageDisplayMetadata.TrackRect(x: 0, y: 0, width: 2400, height: 2400))),
        VideoMessageDisplayMetadata.Event(isInstant: true, pts: 0, data: .layout(isSwapped: true, isPip: true)),
        VideoMessageDisplayMetadata.Event(isInstant: false, pts: 600, data: .shape(.heart)),
        VideoMessageDisplayMetadata.Event(isInstant: false, pts: 700, data: .pipMove(x: 1234, y: 567)),
        VideoMessageDisplayMetadata.Event(isInstant: false, pts: 800, data: .pipCorner(isLeft: true, isBottom: false)),
        VideoMessageDisplayMetadata.Event(isInstant: true, pts: 900, data: .trackMap(primary: VideoMessageDisplayMetadata.TrackRect(x: 0, y: 2400, width: 4800, height: 4800), secondary: nil)),
        VideoMessageDisplayMetadata.Event(isInstant: false, pts: 5_000_000_000, data: .layout(isSwapped: false, isPip: false))
    ])
    
    private func file(flags: TelegramMediaVideoFlags, display: VideoMessageDisplayMetadata?) -> TelegramMediaFile {
        return TelegramMediaFile(
            fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: 1),
            partialReference: nil,
            resource: LocalFileMediaResource(fileId: 1),
            previewRepresentations: [],
            videoThumbnails: [],
            immediateThumbnailData: nil,
            mimeType: "video/mp4",
            size: nil,
            attributes: [.Video(duration: 9.0, size: PixelDimensions(width: 480, height: 720), flags: flags, preloadSize: nil, coverTime: nil, videoCodec: nil)],
            alternativeRepresentations: [],
            videoMessageDisplay: display
        )
    }
    
    private func sent(_ file: TelegramMediaFile) throws -> (flags: Int32, display: Api.VideoMessageDisplayMetadata?) {
        let attributes = inputDocumentAttributes(file: file)
        guard attributes.count == 1, case let .documentAttributeVideo(video) = attributes[0] else {
            throw NSError(domain: "not a video", code: 0)
        }
        return (video.flags, video.displayMetadata)
    }
    
    func testAReceiverReadsWhatWasSent() throws {
        let sent = try self.sent(self.file(flags: [.instantRoundVideo], display: self.display))
        XCTAssertEqual(sent.flags, (1 << 0) | (1 << 6))
        XCTAssertEqual(VideoMessageDisplayMetadata(apiMetadata: try XCTUnwrap(sent.display)), self.display)
    }
    
    func testAnOrdinaryCircleSaysNothing() throws {
        let sent = try self.sent(self.file(flags: [.instantRoundVideo], display: nil))
        XCTAssertEqual(sent.flags, 1 << 0)
        XCTAssertNil(sent.display)
    }
    
    func testARegularVideoHasNoShape() throws {
        let sent = try self.sent(self.file(flags: [], display: self.display))
        XCTAssertEqual(sent.flags & (1 << 6), 0)
        XCTAssertNil(sent.display)
    }
}
