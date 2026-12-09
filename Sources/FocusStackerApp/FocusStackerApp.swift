import AppKit
import FocusStackKit
import SwiftUI

@main
struct FocusStackerApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var model = StackModel()

    var body: some Scene {
        Window("FocusStacker", id: "main") {
            ContentView(model: model)
                // Rebuilds the texts when the language changes.
                .id(model.settings.language)
                .frame(minWidth: 940, minHeight: 600)
                .task {
                    // `open FocusStacker.app --args <folder>` loads a folder at launch.
                    let paths = CommandLine.arguments.dropFirst().filter { $0.hasPrefix("/") }
                    if !paths.isEmpty { model.open(paths.map { URL(fileURLWithPath: $0) }) }
                }
        }
        .defaultSize(width: 1280, height: 780)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button(localized("Open…", "Abrir…")) { model.showOpenPanel() }
                    .keyboardShortcut("o")
                    .disabled(model.isProcessing)
            }
            CommandGroup(replacing: .saveItem) {
                Button(localized("Save PNG…", "Guardar PNG…")) { model.showSavePanel(depthMap: false) }
                    .keyboardShortcut("s")
                    .disabled(model.result == nil || model.isProcessing)
                Button(localized("Save Depth Map…", "Guardar mapa de profundidad…")) { model.showSavePanel(depthMap: true) }
                    .disabled(model.depthMap == nil || model.isProcessing)
            }
        }

        Settings {
            PreferencesView(settings: model.settings)
                .id(model.settings.language)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Needed when launched with `swift run`, without an app bundle.
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}
