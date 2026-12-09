import FocusStackKit
import SwiftUI

/// Brush controls, in place of the stacking options while retouching.
struct RetouchPanel: View {
    @Bindable var model: RetouchModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text(localized("Brush", "Pincel")).font(.headline)
                Picker(localized("Brush", "Pincel"), selection: $model.brush.kind) {
                    Text(localized("Copy from source", "Copiar del origen")).tag(BrushKind.copy)
                    Text(localized("Clone", "Clonar")).tag(BrushKind.clone)
                    Text(localized("Erase", "Borrar")).tag(BrushKind.erase)
                }
                .pickerStyle(.radioGroup)
                .labelsHidden()

                if model.brush.kind == .clone {
                    Picker(localized("Mode", "Modo"), selection: $model.brush.cloneMode) {
                        Text(localized("Clone area", "Clonar zona")).tag(CloneMode.area)
                        Text(localized("Paint with pattern", "Pintar con patrón")).tag(CloneMode.pattern)
                    }
                    Text(localized("Option-click sets the source.", "⌥ clic fija el origen."))
                        .font(.caption).foregroundStyle(.secondary)
                }
                if model.brush.kind != .erase {
                    Toggle(localized("Texture only", "Solo textura"), isOn: $model.brush.textureOnly)
                }

                slider(localized("Size", "Tamaño"), $model.brush.size, Brush.sizeRange, "%.0f px")
                slider(localized("Hardness", "Dureza"), $model.brush.hardness, 0...1, "%.2f")
                slider(localized("Color tolerance", "Tolerancia de color"), $model.brush.tolerance, 0...1, "%.2f")
                if model.brush.kind != .erase {
                    slider(localized("Brightness", "Brillo"), $model.brush.brightness, Brush.brightnessRange, "%+.0f")
                }

                Divider()
                HStack {
                    Button(localized("Undo", "Deshacer"), systemImage: "arrow.uturn.backward") { model.undo() }
                        .disabled(!model.canUndo)
                    Button(localized("Redo", "Rehacer"), systemImage: "arrow.uturn.forward") { model.redo() }
                        .disabled(!model.canRedo)
                }
                .labelStyle(.iconOnly)

                Divider()
                Picker(localized("Show", "Mostrar"), selection: $model.overlay) {
                    Text(localized("Nothing", "Nada")).tag(RetouchOverlay.none)
                    Text(localized("Source map", "Mapa de origen")).tag(RetouchOverlay.sourceMap)
                    Text(localized("Depth map", "Mapa de profundidad")).tag(RetouchOverlay.depthMap)
                }
                Toggle(localized("Grid", "Cuadrícula"), isOn: $model.showGrid)

                Divider()
                VStack(alignment: .leading, spacing: 4) {
                    Text(localized("Source photo", "Foto de origen")).font(.headline)
                    Text(model.sourceFrame.map { model.frames[$0].lastPathComponent } ?? "—")
                        .monospacedDigit()
                    if model.isLoadingSource { ProgressView().controlSize(.small) }
                    Text(localized("Under the pointer: ", "Bajo el puntero: ") + (model.hoveredName ?? "—"))
                        .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                    Button(localized("Use as source (F9)", "Usar como origen (F9)")) { model.useHoveredAsSource() }
                        .disabled(model.hoveredName == nil)
                }
                Text(localized(
                    "Right button or H: hide changes. Page Up/Down: change photo. [ ] or ⌥ scroll: size. ⌘ scroll or pinch: zoom.",
                    "Botón derecho o H: ocultar cambios. Re Pág/Av Pág: cambiar de foto. [ ] o ⌥ rueda: tamaño. ⌘ rueda o pellizco: zoom."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            .padding()
        }
    }

    private func slider(_ title: String, _ value: Binding<Double>, _ range: ClosedRange<Double>, _ format: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(title)
                Spacer()
                Text(String(format: format, value.wrappedValue)).monospacedDigit().foregroundStyle(.secondary)
            }
            Slider(value: value, in: range)
        }
    }
}
