import XCTest
import UIKit
import Display
import TabBarLayout

final class TabBarRailLayoutTests: XCTestCase {
    private func layout(size: CGSize, widthClass: ContainerViewLayoutSizeClass = .compact, deviceMetrics: DeviceMetrics = .iPhoneDuo, safeInsets: UIEdgeInsets, corners: ContainerViewLayoutCorners) -> ContainerViewLayout {
        return ContainerViewLayout(size: size, metrics: LayoutMetrics(widthClass: widthClass, heightClass: .regular, orientation: nil), deviceMetrics: deviceMetrics, intrinsicInsets: UIEdgeInsets(), safeInsets: safeInsets, reservedCorners: corners, division: nil, additionalInsets: UIEdgeInsets(), statusBarHeight: 82.0, inputHeight: nil, inputHeightIsInteractivellyChanging: false, inVoiceOver: false, presentedInFormSheet: false)
    }

    private var unfoldedPortrait: ContainerViewLayout {
        return self.layout(size: CGSize(width: 669.0, height: 951.0), safeInsets: UIEdgeInsets(top: 82.0, left: 0.0, bottom: 20.0, right: 0.0), corners: ContainerViewLayoutCorners(topLeft: nil, topRight: CGSize(width: 134.0, height: 82.0), bottomLeft: nil, bottomRight: nil))
    }

    private var unfoldedLandscapeMaster: ContainerViewLayout {
        return self.layout(size: CGSize(width: 475.0, height: 669.0), widthClass: .regular, safeInsets: UIEdgeInsets(top: 0.0, left: 0.0, bottom: 20.0, right: 0.0), corners: ContainerViewLayoutCorners(topLeft: nil, topRight: nil, bottomLeft: nil, bottomRight: nil))
    }

    func test_unfoldedPortrait_rightRailBelowTheIsland() {
        let rail = tabBarRailLayout(layout: self.unfoldedPortrait)
        XCTAssertEqual(rail?.safeInsets.right, 84.0)
        XCTAssertEqual(rail?.reservedCorners.topRight, CGSize(width: 84.0, height: 82.0))
        XCTAssertEqual(rail?.sideStrip(edge: .right), CGRect(x: 585.0, y: 82.0, width: 84.0, height: 869.0))
        // The headers start below the block again, as beside a strip.
        XCTAssertNil(rail?.topBarStatusIsland)
    }

    func test_unfoldedPortrait_tabBarInTheRail() {
        let rail = tabBarRailLayout(layout: self.unfoldedPortrait)!
        XCTAssertEqual(tabBarSidePlacement(layout: rail, itemCount: 4), TabBarSidePlacement(edge: .right, frame: CGRect(x: 599.0, y: 697.0, width: 48.0, height: 232.0)))
    }

    func test_unfoldedLandscapeMaster_leftRail() {
        let rail = tabBarRailLayout(layout: self.unfoldedLandscapeMaster)
        XCTAssertEqual(rail?.safeInsets.left, 84.0)
        XCTAssertEqual(rail?.sideStrip(edge: .left), CGRect(x: 0.0, y: 0.0, width: 84.0, height: 669.0))
        XCTAssertEqual(tabBarSidePlacement(layout: rail!, itemCount: 5), TabBarSidePlacement(edge: .left, frame: CGRect(x: 22.0, y: 359.0, width: 48.0, height: 288.0)))
    }

    func test_existingStrip_unchanged() {
        let coverPortrait = self.layout(size: CGSize(width: 466.0, height: 678.0), safeInsets: UIEdgeInsets(top: 0.0, left: 0.0, bottom: 34.0, right: 84.0), corners: ContainerViewLayoutCorners(topLeft: nil, topRight: CGSize(width: 84.0, height: 170.0), bottomLeft: nil, bottomRight: nil))
        XCTAssertNil(tabBarRailLayout(layout: coverPortrait))
        let unfoldedLandscape = self.layout(size: CGSize(width: 951.0, height: 669.0), widthClass: .regular, safeInsets: UIEdgeInsets(top: 0.0, left: 0.0, bottom: 20.0, right: 84.0), corners: ContainerViewLayoutCorners(topLeft: nil, topRight: CGSize(width: 84.0, height: 120.0), bottomLeft: nil, bottomRight: nil))
        XCTAssertNil(tabBarRailLayout(layout: unfoldedLandscape))
    }

    func test_otherDevices_unchanged() {
        let phone = self.layout(size: CGSize(width: 402.0, height: 874.0), deviceMetrics: .iPhone16Pro, safeInsets: UIEdgeInsets(top: 62.0, left: 0.0, bottom: 34.0, right: 0.0), corners: ContainerViewLayoutCorners(topLeft: nil, topRight: nil, bottomLeft: nil, bottomRight: nil))
        XCTAssertNil(tabBarRailLayout(layout: phone))
        let pad = self.layout(size: CGSize(width: 475.0, height: 669.0), widthClass: .regular, deviceMetrics: .iPadPro11Inch, safeInsets: UIEdgeInsets(), corners: ContainerViewLayoutCorners(topLeft: nil, topRight: nil, bottomLeft: nil, bottomRight: nil))
        XCTAssertNil(tabBarRailLayout(layout: pad))
    }
}
