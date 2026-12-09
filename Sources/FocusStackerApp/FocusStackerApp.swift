import AppKit
import FocusStackKit
import SwiftUI

@main
struct FocusStackerApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var model = StackModel()

    var body: some Scene {
        Window("Focus Stacker", id: "main") {
            ContentView(model: model)
                // Rebuilds the texts when the language changes.
                .id(model.settings.language)
                .frame(minWidth: 940, minHeight: 600)
                .task {
                    // `open "Focus Stacker.app" --args <folder>` loads a folder at launch.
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
            CommandGroup(replacing: .undoRedo) {
                Button(localized("Undo", "Deshacer")) { model.retouch?.undo() }
                    .keyboardShortcut("z")
                    .disabled(model.preview != .retouch || model.retouch?.canUndo != true)
                Button(localized("Redo", "Rehacer")) { model.retouch?.redo() }
                    .keyboardShortcut("z", modifiers: [.command, .shift])
                    .disabled(model.preview != .retouch || model.retouch?.canRedo != true)
                Button(localized("Undo whole operation", "Deshacer operación completa")) { model.retouch?.undo(wholeOperation: true) }
                    .keyboardShortcut("z", modifiers: [.command, .option])
                    .disabled(model.preview != .retouch || model.retouch?.canUndo != true)
                Button(localized("Redo whole operation", "Rehacer operación completa")) { model.retouch?.redo(wholeOperation: true) }
                    .keyboardShortcut("z", modifiers: [.command, .option, .shift])
                    .disabled(model.preview != .retouch || model.retouch?.canRedo != true)
            }
            CommandMenu(localized("Retouch", "Retoque")) {
                Button(localized("Use photo under pointer as source", "Usar la foto bajo el puntero como origen")) {
                    model.retouch?.useHoveredAsSource()
                }
                .keyboardShortcut("u")
                .disabled(model.preview != .retouch)
                Button(localized("Show or hide grid", "Mostrar u ocultar cuadrícula")) {
                    model.retouch?.showGrid.toggle()
                }
                .keyboardShortcut("g")
                .disabled(model.preview != .retouch)
            }
            CommandGroup(after: .newItem) {
                Button(localized("Open Project…", "Abrir proyecto…")) { model.showOpenProjectPanel() }
                    .keyboardShortcut("o", modifiers: [.command, .shift])
                    .disabled(model.isProcessing)
            }
            CommandGroup(replacing: .saveItem) {
                Button(localized("Save…", "Guardar…")) { model.showSavePanel() }
                    .keyboardShortcut("s")
                    .disabled(model.result == nil || model.isProcessing)
                Button(localized("Save Project…", "Guardar proyecto…")) { model.saveProject() }
                    .keyboardShortcut("s", modifiers: [.command, .shift])
                    .disabled(model.result == nil || model.isProcessing)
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
