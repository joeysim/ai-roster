import AppKit
import AIRosterCore

/// Renders the whole menu bar title (favicon + value per segment) into one
/// template NSImage. A custom HStack inside `MenuBarExtra`'s label only drew
/// the first item at intrinsic size; a single image is exact and predictable.
@MainActor
enum MenuBarTitle {
    /// Menu bar metrics per HIG: 16x16 pt template icons, 13 pt system font.
    static let iconSize: CGFloat = 16
    private static var iconCache: [Provider: NSImage] = [:]
    private static var cached: (segments: [BarSegment], image: NSImage)?

    static func image(for segments: [BarSegment]) -> NSImage? {
        guard !segments.isEmpty else { return nil }
        if let cached, cached.segments == segments { return cached.image }
        let font = NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .regular)
        let attributed = NSMutableAttributedString()
        for (index, segment) in segments.enumerated() {
            if index > 0 {
                attributed.append(NSAttributedString(string: "   ", attributes: [.font: font]))
            }
            if let icon = icon(for: segment.provider) {
                let attachment = NSTextAttachment()
                attachment.image = icon
                // Center the icon on the text's cap height.
                attachment.bounds = CGRect(
                    x: 0,
                    y: font.capHeight / 2 - iconSize / 2,
                    width: iconSize,
                    height: iconSize
                )
                attributed.append(NSAttributedString(attachment: attachment))
                attributed.append(NSAttributedString(string: " ", attributes: [.font: font]))
            }
            attributed.append(NSAttributedString(string: segment.value, attributes: [
                .font: font,
                .foregroundColor: NSColor.black,
            ]))
        }
        let bounds = attributed.boundingRect(
            with: NSSize(width: 2000, height: 24),
            options: [.usesLineFragmentOrigin, .usesFontLeading]
        )
        let size = NSSize(width: ceil(bounds.width) + 2, height: ceil(bounds.height) + 1)
        let image = NSImage(size: size, flipped: false) { _ in
            attributed.draw(at: NSPoint(x: 1, y: 0))
            return true
        }
        image.isTemplate = true
        cached = (segments, image)
        return image
    }

    private static func icon(for provider: Provider) -> NSImage? {
        if let cached = iconCache[provider] { return cached }
        guard let source = providerNSImage(provider) else { return nil }
        let resized = NSImage(size: NSSize(width: iconSize, height: iconSize))
        resized.lockFocus()
        source.draw(
            in: CGRect(x: 0, y: 0, width: iconSize, height: iconSize),
            from: .zero, operation: .sourceOver, fraction: 1
        )
        resized.unlockFocus()
        resized.isTemplate = true
        iconCache[provider] = resized
        return resized
    }
}
