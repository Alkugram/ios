import Foundation
import UIKit
import Display

/// The width of the side rail the root screens give up on iPhone Duo where the system leaves no side strip: as wide
/// as the strip the system reserves in the other postures, so the vertical tab bar and the side column sit the same
/// distance from the screen edge everywhere.
public let tabBarRailWidth: CGFloat = 84.0

/// AlkuGram, iPhone Duo: the layout the tab bar controller and its root screens use, with a side rail added where the
/// system reserves no side strip, so the vertical tab bar (`tabBarSidePlacement`) and the header's side column
/// (`sideColumnRegion`) have one in every posture:
/// - unfolded portrait: a right rail below the status island. The island's 134pt block becomes the rail's own
///   84pt-wide block of the island's height, so the headers start below it, as beside the folded screen's strip;
/// - unfolded landscape's master pane (the split view's left pane, which the system gives no strip): a left rail
///   along the screen's left edge.
/// The rail is a side strip as `ContainerViewLayout.sideStrip(edge:)` defines one (a side inset as wide as a corner
/// block on that side), so everything that keeps clear of a strip keeps clear of the rail.
///
/// Nil (the layout unchanged) on every other device and posture, and where a strip already exists.
public func tabBarRailLayout(layout: ContainerViewLayout) -> ContainerViewLayout? {
    guard case .iPhoneDuo = layout.deviceMetrics else {
        return nil
    }
    if layout.sideStrip(edge: .left) != nil || layout.sideStrip(edge: .right) != nil {
        return nil
    }
    if layout.safeInsets.left > 0.0 || layout.safeInsets.right > 0.0 {
        return nil
    }
    let size = layout.size
    if layout.deviceMetrics.isIPhoneDuoInnerScreen(size: size) && size.height > size.width {
        guard let island = layout.reservedCorners.topRight, island.width >= tabBarRailWidth else {
            return nil
        }
        var result = layout
        result.safeInsets.right = tabBarRailWidth
        result.reservedCorners.topRight = CGSize(width: tabBarRailWidth, height: island.height)
        return result
    }
    if layout.metrics.widthClass == .regular && size.width < size.height && abs(size.height - 669.0) <= 1.0 && size.width >= 320.0 {
        // The unfolded screen's master pane in landscape (669pt tall, the screen's short side): its left edge is the
        // screen's, with no corner block.
        if layout.reservedCorners.topLeft != nil || layout.reservedCorners.bottomLeft != nil {
            return nil
        }
        var result = layout
        result.safeInsets.left = tabBarRailWidth
        // A zero-height block names the inset as a strip that runs the pane's full height.
        result.reservedCorners.topLeft = CGSize(width: tabBarRailWidth, height: 0.0)
        return result
    }
    return nil
}
