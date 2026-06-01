import SwiftUI
import AppKit

@main
struct PasswordPromptAgentApp: App {
    @StateObject private var manager = PasswordPromptManager()

    init() {
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--error"), i + 1 < args.count {
            PasswordPromptManager.initialError = args[i + 1]
        }
    }

    var body: some Scene {
        WindowGroup("Senha do Certificado") {
            PasswordPromptView(manager: manager)
                .onAppear {
                    NSApp.activate(ignoringOtherApps: true)
                    DispatchQueue.main.async {
                        NSApp.windows.first?.makeKeyAndOrderFront(nil)
                        NSApp.windows.first?.center()
                    }
                }
        }
        .windowResizability(.contentSize)
    }
}
