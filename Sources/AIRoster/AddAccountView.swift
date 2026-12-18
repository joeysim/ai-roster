import SwiftUI
import AIRosterCore

struct AddAccountView: View {
    @Environment(UsageService.self) private var service
    let onDone: () -> Void

    @State private var provider: Provider = .claude
    @State private var pasted = ""
    @State private var label = ""
    @State private var errorMessage: String?
    @State private var busy = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Add account").font(.headline)
            Picker("Provider", selection: $provider) {
                Text("Claude").tag(Provider.claude)
                Text("ChatGPT").tag(Provider.chatgpt)
                Text("LunaRoute").tag(Provider.lunaroute)
            }
            if provider == .claude {
                Button {
                    connectWithBrowser()
                } label: {
                    Label("Connect with browser…", systemImage: "globe")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(busy)
            } else if provider == .chatgpt {
                Button {
                    connectChatGPT()
                } label: {
                    Label("Connect with browser…", systemImage: "globe")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(busy)
            }
            Text(hint)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            TextEditor(text: $pasted)
                .font(.system(.caption, design: .monospaced))
                .frame(height: 90)
                .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(.quaternary))
            TextField("Label (optional)", text: $label)
                .textFieldStyle(.roundedBorder)
            if let errorMessage {
                Text(errorMessage).font(.caption).foregroundStyle(.red)
            }
            HStack {
                Button("Cancel") { onDone() }
                Spacer()
                Button(busy ? "Adding…" : "Add") {
                    Task { await add() }
                }
                .disabled(busy || pasted.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(12)
    }

    private var hint: String {
        switch provider {
        case .claude:
            "Recommended: Connect with browser — sign in to claude.ai once and the app saves the session cookie automatically (separate rate limit from Claude Code's OAuth endpoint).\nOr paste a Claude Code credential JSON: security find-generic-password -s \"Claude Code-credentials\" -w"
        case .chatgpt:
            "Recommended: Connect with browser — signs in with codex login in an isolated profile and imports the session automatically (opens your browser; needs the codex CLI).\nOr paste the contents of ~/.codex/auth.json (or $CODEX_HOME/auth.json from another account)."
        case .lunaroute:
            "Paste your lr_… key (lunaroute.access in ~/.pi/agent/auth.json)."
        }
    }

    private func connectChatGPT() {
        errorMessage = nil
        busy = true
        Task { @MainActor in
            do {
                let authJSON = try await CodexLogin.signIn()
                let trimmed = label.trimmingCharacters(in: .whitespacesAndNewlines)
                try await service.addAccount(
                    provider: .chatgpt,
                    pasted: authJSON,
                    label: trimmed.isEmpty ? nil : trimmed
                )
                onDone()
            } catch {
                errorMessage = error.localizedDescription
            }
            busy = false
        }
    }

    private func connectWithBrowser() {
        errorMessage = nil
        ClaudeWebLoginController.shared.connect { sessionKey, orgID, email in
            Task { @MainActor in
                busy = true
                do {
                    let trimmed = label.trimmingCharacters(in: .whitespacesAndNewlines)
                    let effectiveLabel = trimmed.isEmpty ? email : trimmed
                    try await service.connectClaude(
                        sessionKey: sessionKey, orgID: orgID,
                        label: effectiveLabel
                    )
                    onDone()
                } catch {
                    errorMessage = error.localizedDescription
                }
                busy = false
            }
        }
    }

    private func add() async {
        busy = true
        errorMessage = nil
        do {
            try await service.addAccount(
                provider: provider, pasted: pasted,
                label: label.isEmpty ? nil : label
            )
            onDone()
        } catch {
            errorMessage = error.localizedDescription
        }
        busy = false
    }
}
