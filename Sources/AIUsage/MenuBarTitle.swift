import AppKit
import AIUsageCore

/// Renders the whole menu bar title (favicon + value per segment) into one
/// template NSImage. A custom HStack inside `MenuBarExtra`'s label only drew
/// the first item at intrinsic size; a single image is exact and predictable.
@MainActor
enum MenuBarTitle {
    static func image(for segments: [BarSegment]) -> NSImage? {
        guard !segments.isEmpty else { return nil }
        let font = NSFont.monospacedDigitSystemFont(ofSize: 12.5, weight: .regular)
        let attributed = NSMutableAttributedString()
        for (index, segment) in segments.enumerated() {
            if index > 0 {
                attributed.append(NSAttributedString(string: "   ", attributes: [.font: font]))
            }
            if let icon = icon(for: segment.provider) {
                let attachment = NSTextAttachment()
                attachment.image = icon
                attachment.bounds = CGRect(x: 0, y: -2.5, width: 13, height: 13)
                attributed.append(NSAttributedString(attachment: attachment))
                attributed.append(NSAttributedString(string: " ", attributes: [.font: font]))
            }
            attributed.append(NSAttributedString(string: segment.value, attributes: [
                .font: font,
                .foregroundColor: NSColor.black,
            ]))
        }
        let bounds = attributed.boundingRect(
            with: NSSize(width: 2000, height: 20),
            options: [.usesLineFragmentOrigin, .usesFontLeading]
        )
        let size = NSSize(width: ceil(bounds.width) + 2, height: ceil(bounds.height) + 1)
        let image = NSImage(size: size, flipped: false) { _ in
            attributed.draw(at: NSPoint(x: 1, y: 0))
            return true
        }
        image.isTemplate = true
        return image
    }

    private static func icon(for provider: Provider) -> NSImage? {
        guard let url = providerAssetURL(provider),
              let source = NSImage(contentsOf: url) else { return nil }
        let resized = NSImage(size: NSSize(width: 13, height: 13))
        resized.lockFocus()
        source.draw(in: CGRect(x: 0, y: 0, width: 13, height: 13), from: .zero, operation: .sourceOver, fraction: 1)
        resized.unlockFocus()
        resized.isTemplate = true
        return resized
    }
}
