import Foundation
import UIKit
import SwiftSignalKit
import Display
import TelegramCore

extension TelegramMediaFile {
    /// Where the main camera's picture is in the first frame of a video message recorded with two cameras, in pixels of
    /// the frame. nil when the frame is one picture, as in every other video.
    var roundVideoPreviewRect: CGRect? {
        guard self.isInstantVideo, let size = self.dimensions?.cgSize, let events = self.videoMessageDisplay?.events else {
            return nil
        }
        var primary: VideoMessageDisplayMetadata.TrackRect?
        var secondary: VideoMessageDisplayMetadata.TrackRect?
        var isSwapped = false
        for event in events where event.pts <= 0 {
            switch event.data {
            case let .trackMap(primaryRect, secondaryRect):
                primary = primaryRect
                secondary = secondaryRect
            case let .layout(isSwappedValue, _):
                isSwapped = isSwappedValue
            case .shape, .pipMove, .pipCorner:
                break
            }
        }
        guard let shown = isSwapped ? (secondary ?? primary) : primary else {
            return nil
        }
        let frame = CGRect(origin: CGPoint(), size: size)
        let rect = CGRect(x: CGFloat(shown.x) / 10.0, y: CGFloat(shown.y) / 10.0, width: CGFloat(shown.width) / 10.0, height: CGFloat(shown.height) / 10.0).intersection(frame)
        if rect.isNull || rect.width < 1.0 || rect.height < 1.0 || rect == frame {
            return nil
        }
        return rect
    }
}

/// Small pictures of a video message with two cameras show its main one, not the whole frame with both of them. Any
/// other file's `signal` comes back as it is.
func roundVideoPreview(file: TelegramMediaFile?, signal: Signal<(TransformImageArguments) -> DrawingContext?, NoError>) -> Signal<(TransformImageArguments) -> DrawingContext?, NoError> {
    guard let file, let rect = file.roundVideoPreviewRect, let size = file.dimensions?.cgSize else {
        return signal
    }
    return signal
    |> map { generator in
        return { arguments in
            let scale = max(arguments.boundingSize.width / rect.width, arguments.boundingSize.height / rect.height)
            let frameSize = CGSize(width: ceil(size.width * scale), height: ceil(size.height * scale))
            var frameArguments = arguments
            frameArguments.corners = ImageCorners()
            frameArguments.imageSize = frameSize
            frameArguments.boundingSize = frameSize
            frameArguments.intrinsicInsets = UIEdgeInsets()
            guard let image = generator(frameArguments)?.generateImage()?.cgImage else {
                return nil
            }
            guard let context = DrawingContext(size: arguments.drawingSize, scale: arguments.scale ?? 0.0, clear: true) else {
                return nil
            }
            let drawingRect = arguments.drawingRect
            context.withFlippedContext { c in
                // Counted from the bottom, as the context is.
                let bottom = arguments.drawingSize.height - drawingRect.midY - (size.height - rect.midY) * scale
                c.clip(to: CGRect(x: drawingRect.minX, y: arguments.drawingSize.height - drawingRect.maxY, width: drawingRect.width, height: drawingRect.height))
                c.interpolationQuality = .medium
                c.draw(image, in: CGRect(x: drawingRect.midX - rect.midX * scale, y: bottom, width: frameSize.width, height: frameSize.height))
            }
            addCorners(context, arguments: arguments)
            return context
        }
    }
}
