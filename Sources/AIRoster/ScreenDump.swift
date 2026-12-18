import AppKit
import SwiftUI
import AIRosterCore

/// Offscreen screen renderer for design review:
/// `AIRoster --render-screens <dir>` writes PNGs for every screen and exits.
@MainActor
enum ScreenDump {
    static func requestedDirectory() -> URL? {
        let args = CommandLine.arguments
        guard let index = args.firstIndex(of: "--render-screens"), index + 1 < args.count else { return nil }
        return URL(fileURLWithPath: args[index + 1])
    }

    static func dump(to directory: URL, service: UsageService) async {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? service.addImported([
            ImportedAccount(
                account: Account(provider: .claude, label: "Personal", plan: "Ultra"),
                credential: Credential(accessToken: "at")
            ),
            ImportedAccount(
                account: Account(provider: .claude, label: "Work", plan: "Ultra"),
                credential: Credential(accessToken: "at")
            ),
            ImportedAccount(
                account: Account(provider: .chatgpt, label: "alex@example.com"),
                credential: Credential(accessToken: "at")
            ),
            ImportedAccount(
                account: Account(provider: .chatgpt, label: "Work"),
                credential: Credential(accessToken: "at")
            ),
            ImportedAccount(
                account: Account(provider: .lunaroute, label: "LunaRoute"),
                credential: Credential(accessToken: "lr_x")
            ),
        ])
        await service.refreshAll()
        let previewUpdates = UpdateController(
            checker: UpdateChecker(http: PreviewHTTP()),
            currentVersion: "0.2.1"
        )
        await render(
            PopoverView().environment(service).environment(previewUpdates),
            width: 340, height: nil, to: directory.appendingPathComponent("popover.png")
        )
        await render(
            SettingsView(reservesTitlebarSpace: false).environment(service).environment(previewUpdates),
            width: 580, height: 540, to: directory.appendingPathComponent("settings.png")
        )
        await render(AddAccountView(onDone: {}).environment(service), width: 360, height: 430, to: directory.appendingPathComponent("add-account.png"))
        if let bar = MenuBarTitle.image(for: service.barSegments()) {
            write2x(bar, to: directory.appendingPathComponent("menubar.png"))
        }
    }

    /// Renders a view at 2x. With `height: nil` the height is fitted to the
    /// content (no empty band under/above the view).
    private static func render<V: View>(
        _ view: V, width: CGFloat, height: CGFloat?, to url: URL
    ) async {
        let size = NSSize(width: width, height: height ?? 300)
        let hosting = NSHostingView(rootView: view.background(Color(nsColor: .windowBackgroundColor)))
        hosting.frame = NSRect(origin: .zero, size: size)
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless], backing: .buffered, defer: false
        )
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = hosting
        window.setFrameOrigin(NSPoint(x: -5000, y: -5000))
        window.orderFrontRegardless()
        hosting.layoutSubtreeIfNeeded()
        try? await Task.sleep(for: .milliseconds(200))
        hosting.layoutSubtreeIfNeeded()
        var finalSize = size
        if height == nil {
            let fitted = ceil(hosting.fittingSize.height)
            if fitted > 10 {
                finalSize = NSSize(width: width, height: fitted)
                hosting.frame = NSRect(origin: .zero, size: finalSize)
                window.setContentSize(finalSize)
                hosting.layoutSubtreeIfNeeded()
            }
        }
        window.displayIfNeeded()
        defer { window.orderOut(nil) }
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: Int(finalSize.width * 2), pixelsHigh: Int(finalSize.height * 2),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ) else { return }
        rep.size = finalSize
        hosting.cacheDisplay(in: hosting.bounds, to: rep)
        guard let png = rep.representation(using: .png, properties: [:]) else { return }
        try? png.write(to: url)
    }

    /// 2x PNG of a template image, drawn in its resolved (template) color.
    private static func write2x(_ image: NSImage, to url: URL) {
        let w = Int((image.size.width * 2).rounded()), h = Int((image.size.height * 2).rounded())
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ) else { return }
        rep.size = image.size
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        image.draw(in: NSRect(origin: .zero, size: image.size), from: .zero, operation: .sourceOver, fraction: 1)
        NSGraphicsContext.restoreGraphicsState()
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
    }
}

/// Preview plumbing so the dump exercises the real providers/services.
final class PreviewCredentials: CredentialStore, @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [UUID: Credential] = [:]

    func load(_ id: UUID) throws -> Credential? { lock.withLock { storage[id] } }
    func save(_ credential: Credential, _ id: UUID) throws { lock.withLock { storage[id] = credential } }
    func delete(_ id: UUID) throws { lock.withLock { _ = storage.removeValue(forKey: id) } }
}

struct PreviewHTTP: HTTPClient {
    static let claudeUsage = """
    {"five_hour":{"utilization":37.0,"resets_at":"2026-12-17T23:00:00+00:00"},
     "seven_day":{"utilization":62.4,"resets_at":"2026-12-21T00:00:00+00:00"}}
    """
    static let chatGPTUsage = """
    {"email":"alex@example.com","plan_type":"prolite",
     "rate_limit":{
       "primary_window":{"used_percent":40,"limit_window_seconds":604800,"reset_after_seconds":200000,"reset_at":1797898366},
       "secondary_window":{"used_percent":12.5,"limit_window_seconds":18000,"reset_after_seconds":5000,"reset_at":1797890000}}}
    """
    static let lrModels = """
    {"data":{"group_by":"model","groups":[
      {"key":"deepseek-4.1-flash-1214","requests":1543,"total_tokens":778110635},
      {"key":"deepseek-4.1-flash","requests":16384,"total_tokens":701232001},
      {"key":"muse-spark-open","requests":9898,"total_tokens":3832784}]}}
    """
    static let lrKeys = """
    {"data":{"group_by":"key","groups":[
      {"key":"k1","name":"laptop","requests":2342,"total_tokens":1150669520},
      {"key":"k2","name":"mini","requests":2537,"total_tokens":580409580}]}}
    """
    static let capacity = """
    {"data":{
      "capacity_for":"org",
      "config":{"background_lanes":30,"overflow_routing":"enabled","plan":"teams","priority_lanes":10},
      "history":{"as_of":"2026-12-16","last_7d":{"avg_lanes":0.2,"days_active":6,"days_covered":7,"lane_hours":30.263,"p95_lanes":9,"peak_lanes":7,"queued_pct":0.3}},
      "now":{"available":7,"background":{"available":30,"in_use":2,"limit":30,"saturated":false},"in_use":3,"ledger":"up","limit":10,"saturated":false}
    },"success":true}
    """

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let url = request.url?.absoluteString ?? ""
        let body: String
        switch true {
        case url.contains("api.anthropic.com"): body = Self.claudeUsage
        case url.contains("chatgpt.com"): body = Self.chatGPTUsage
        case url.contains("group_by=model"): body = Self.lrModels
        case url.contains("group_by=key"): body = Self.lrKeys
        case url.contains("/v1/capacity"): body = Self.capacity
        default: body = "{}"
        }
        let status = body == "{}" ? 404 : 200
        return (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
    }
}

@MainActor
enum Preview {
    static func service() -> UsageService {
        let store = AccountStore(
            fileURL: FileManager.default.temporaryDirectory
                .appendingPathComponent("airoster-preview-\(UUID().uuidString)/accounts.json")
        )
        return UsageService(
            store: store,
            credentials: PreviewCredentials(),
            http: PreviewHTTP(),
            providers: [ClaudeProvider(), ChatGPTProvider(), LunaRouteProvider()]
        )
    }
}
