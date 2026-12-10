import AppKit

/// Where the island sits on a screen.
///
/// On a MacBook with a notch the collapsed island hugs the notch, with a
/// "wing" on each side. On other screens it sits at the top center of the
/// menu bar.
struct IslandGeometry: Equatable {
    var screenFrame: CGRect
    var hasNotch: Bool
    var notchWidth: CGFloat
    /// Height of the menu bar (or of the notch area).
    var barHeight: CGFloat

    static let wingWidth: CGFloat = 74
    static let plainCollapsedWidth: CGFloat = 236
    static let expandedWidth: CGFloat = 468

    // The open island's layout, top to bottom. The view uses the same
    // numbers, so the panel is exactly as tall as its content.
    static let summaryHeight: CGFloat = 24.5   // summary line, padding, divider
    static let progressHeight: CGFloat = 34
    static let listPadding: CGFloat = 6
    static let rowHeight: CGFloat = 46
    static let rowSpacing: CGFloat = 2
    static let emptyListHeight: CGFloat = 92
    static let footerHeight: CGFloat = 30
    static let maxVisibleRows = 7

    init(screenFrame: CGRect, hasNotch: Bool, notchWidth: CGFloat, barHeight: CGFloat) {
        self.screenFrame = screenFrame
        self.hasNotch = hasNotch
        self.notchWidth = notchWidth
        self.barHeight = barHeight
    }

    init(screen: NSScreen) {
        let frame = screen.frame
        let topInset = screen.safeAreaInsets.top
        var notch: CGFloat = 0
        if topInset > 0, let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea {
            notch = max(0, frame.width - left.width - right.width)
        }
        let menuBar = frame.maxY - screen.visibleFrame.maxY
        self.init(
            screenFrame: frame,
            hasNotch: topInset > 0 && notch > 0,
            notchWidth: notch,
            barHeight: topInset > 0 ? topInset : (menuBar > 4 ? menuBar : 24)
        )
    }

    /// The screen with a notch if there is one, else the main screen.
    static func preferredScreen() -> NSScreen? {
        NSScreen.screens.first { $0.safeAreaInsets.top > 0 } ?? NSScreen.main ?? NSScreen.screens.first
    }

    var collapsedSize: CGSize {
        if hasNotch {
            return CGSize(width: notchWidth + 2 * Self.wingWidth, height: barHeight)
        }
        return CGSize(width: Self.plainCollapsedWidth, height: max(22, barHeight - 2))
    }

    /// Height of the open island's header (it sits beside the notch when there is one).
    var expandedHeaderHeight: CGFloat { hasNotch ? barHeight + 6 : 40 }

    /// Height of the session list: rows up to `maxVisibleRows`, then it scrolls.
    static func listHeight(rows: Int) -> CGFloat {
        let visible = min(max(rows, 0), maxVisibleRows)
        guard visible > 0 else { return emptyListHeight }
        return 2 * listPadding + CGFloat(visible) * rowHeight + CGFloat(visible - 1) * rowSpacing
    }

    func expandedSize(rows: Int, showsProgress: Bool = false) -> CGSize {
        let height = expandedHeaderHeight + Self.summaryHeight
            + (showsProgress ? Self.progressHeight : 0)
            + Self.listHeight(rows: rows) + Self.footerHeight
        return CGSize(width: max(Self.expandedWidth, collapsedSize.width + 40), height: height)
    }

    /// A frame of `size` centered at the top of the screen.
    func topCenteredFrame(size: CGSize) -> CGRect {
        CGRect(
            x: (screenFrame.midX - size.width / 2).rounded(),
            y: screenFrame.maxY - size.height,
            width: size.width,
            height: size.height
        )
    }
}
