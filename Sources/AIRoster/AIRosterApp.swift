import AppKit
import SwiftUI
import AIRosterCore

@main
@MainActor
struct AIRosterApp: App {
    @State private var service: UsageService

    init() {
        Self.migrateLegacyDefaults()
        NSApplication.shared.setActivationPolicy(.accessory)
        if let directory = ScreenDump.requestedDirectory() {
            let preview = Preview.service()
            _service = State(initialValue: preview)
            Task { @MainActor in
                await ScreenDump.dump(to: directory, service: preview)
                exit(0)
            }
            return
        }
        let service = UsageService(
            store: AccountStore(),
            credentials: KeychainCredentialStore(),
            http: URLSessionClient(),
            providers: [ClaudeProvider(), ChatGPTProvider(), LunaRouteProvider()],
            throttle: FileThrottleStore()
        )
        _service = State(initialValue: service)
        service.onCycleComplete = { [weak service] in
            if let service { ThresholdNotifier.evaluate(service) }
        }
        Task { @MainActor in
            await AppBootstrap.run(service: service)
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(4))
                await UpdateController.shared.checkOnLaunch()
            }
            while !Task.isCancelled {
                let stored = UserDefaults.standard.integer(forKey: "refreshMinutes")
                let minutes = stored > 0 ? stored : 5
                try? await Task.sleep(for: .seconds(minutes * 60), tolerance: .seconds(60))
                await service.refreshAll()
            }
        }
    }

    /// The bundle id changed from com.joeysimhon.aiusage; carry the
    /// preferences (and the didAutoImport flag, so we don't import twice)
    /// over from the old defaults domain once.
    private static func migrateLegacyDefaults() {
        let defaults = UserDefaults.standard
        guard let legacy = UserDefaults(suiteName: "com.joeysimhon.aiusage") else { return }
        for key in ["didAutoImport", "sortMode"] where defaults.object(forKey: key) == nil {
            if let value = legacy.object(forKey: key) {
                defaults.set(value, forKey: key)
            }
        }
    }

    var body: some Scene {
        MenuBarExtra {
            PopoverView()
                .environment(service)
                .environment(UpdateController.shared)
        } label: {
            MenuBarLabel(service: service)
        }
        .menuBarExtraStyle(.window)
    }
}

private struct MenuBarLabel: View {
    let service: UsageService

    var body: some View {
        let segments = service.barSegments().filter { providerVisible($0.provider) }
        if let image = MenuBarTitle.image(for: segments) {
            Image(nsImage: image)
                .renderingMode(.template)
                .accessibilityLabel(service.barTitle())
        } else {
            Text("AI Roster")
        }
    }
}

private func providerVisible(_ provider: Provider) -> Bool {
    let defaults = UserDefaults.standard
    switch provider {
    case .claude: return defaults.object(forKey: "barShowClaude") as? Bool ?? true
    case .chatgpt: return defaults.object(forKey: "barShowChatGPT") as? Bool ?? true
    case .lunaroute: return defaults.object(forKey: "barShowLunaRoute") as? Bool ?? true
    }
}

@MainActor
enum AppBootstrap {
    static func run(service: UsageService) async {
        let defaults = UserDefaults.standard
        if !defaults.bool(forKey: "didAutoImport") {
            // Reading Claude Code's keychain item shells out to /usr/bin/security;
            // run it off the main actor so a slow keychain can't stall launch.
            let claudeBlob = await readClaudeBlob()
            let items = LocalImport.importAll(
                claudeBlob: claudeBlob,
                chatGPTBlob: readText(home(".codex/auth.json")),
                lunaRouteKey: readLunaRouteKey()
            )
            do {
                try service.addImported(items)
                defaults.set(true, forKey: "didAutoImport")
            } catch {
                // leave the flag false so the next launch retries
            }
        }
        await service.refreshAll()
    }

    static func readClaudeBlob() async -> String? {
        await Task.detached {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/security")
            process.arguments = ["find-generic-password", "-s", "Claude Code-credentials", "-w"]
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = FileHandle.nullDevice
            do {
                try process.run()
                process.waitUntilExit()
            } catch {
                return nil
            }
            guard process.terminationStatus == 0 else { return nil }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            return String(data: data, encoding: .utf8)
        }.value
    }

    static func readLunaRouteKey() -> String? {
        guard let text = readText(home(".pi/agent/auth.json")),
              let data = text.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let luna = root["lunaroute"] as? [String: Any]
        else { return nil }
        return luna["access"] as? String
    }

    static func readText(_ url: URL) -> String? {
        try? String(contentsOf: url, encoding: .utf8)
    }

    static func home(_ relative: String) -> URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(relative)
    }
}
