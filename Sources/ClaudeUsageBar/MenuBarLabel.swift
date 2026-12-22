import AppKit

/// The menu bar item's image: plan percentage above today's output tokens. Stacked because the two side
/// by side are wide enough that macOS hides the item beside a MacBook's notch. Drawn as an image
/// because menu bar labels only show text on one line.
enum MenuBarLabel {
    static func image(percent: String, tokens: String) -> NSImage {
        let top = line(percent, weight: .semibold)
        let bottom = line(tokens, weight: .medium)
        let symbol = NSImage(systemSymbolName: "sparkle", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 12, weight: .regular))
        let symbolSize = symbol?.size ?? .zero
        let textX = symbolSize.width + 3
        let textWidth = ceil(max(top.size().width, bottom.size().width))
        let lineHeight: CGFloat = 10
        let size = NSSize(width: textX + textWidth, height: lineHeight * 2)

        let image = NSImage(size: size, flipped: false) { _ in
            symbol?.draw(in: NSRect(x: 0, y: (size.height - symbolSize.height) / 2,
                                    width: symbolSize.width, height: symbolSize.height))
            top.draw(at: NSPoint(x: textX, y: lineHeight - 1))
            bottom.draw(at: NSPoint(x: textX, y: -1))
            return true
        }
        image.isTemplate = true // follows the menu bar's light or dark appearance
        image.accessibilityDescription = "\(percent) of plan limit, \(tokens) output tokens today"
        return image
    }

    private static func line(_ text: String, weight: NSFont.Weight) -> NSAttributedString {
        NSAttributedString(string: text, attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 9, weight: weight),
            .foregroundColor: NSColor.black,
        ])
    }
}
