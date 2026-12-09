import FocusStackKit
import SwiftUI

struct ContentView: View {
    @Bindable var model: StackModel

    var body: some View {
        NavigationSplitView {
            FrameList(model: model)
                .navigationSplitViewColumnWidth(min: 170, ideal: 200, max: 320)
        } detail: {
            HStack(spacing: 0) {
                viewer
                Divider()
                if model.preview == .retouch, let retouch = model.retouch {
                    RetouchPanel(model: retouch)
                        .frame(width: 270)
                } else {
                    ParameterPanel(model: model)
                        .frame(width: 270)
                }
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            model.open(urls)
            return true
        }
        .alert(localized("Error", "Error"), isPresented: Binding(
            get: { model.errorMessage != nil || model.retouch?.message != nil },
            set: { if !$0 { model.errorMessage = nil; model.retouch?.message = nil } }
        )) {
            Button(localized("OK", "Aceptar")) {}
        } message: {
            Text(model.errorMessage ?? model.retouch?.message ?? "")
        }
    }

    private var viewer: some View {
        VStack(spacing: 0) {
            Picker(localized("View", "Vista"), selection: $model.preview) {
                Text(localized("Photo", "Foto")).tag(Preview.frame)
                if model.resultImage != nil {
                    Text(localized("Result", "Resultado")).tag(Preview.result)
                    Text(localized("Retouch", "Retoque")).tag(Preview.retouch)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .disabled(model.isProcessing)
            .padding(8)

            ZStack {
                if let snapshot = model.snapshot, model.frames.indices.contains(snapshot.frameIndex) {
                    ProcessingView(
                        snapshot: snapshot,
                        frameName: model.frames[snapshot.frameIndex].lastPathComponent,
                        frameCount: model.frames.count,
                        style: model.animation)
                } else if model.preview == .retouch {
                    if let retouch = model.retouch {
                        RetouchPanes(model: retouch)
                    } else {
                        ProgressView(localized("Preparing…", "Preparando…"))
                    }
                } else if let image = model.shownImage {
                    ZoomableImageView(image: image)
                } else if model.frames.isEmpty {
                    ContentUnavailableView {
                        VStack(spacing: 8) {
                            Image(nsImage: NSApp.applicationIconImage)
                                .resizable()
                                .frame(width: 128, height: 128)
                                .accessibilityHidden(true)
                            Text(localized("No images", "Sin imágenes"))
                        }
                    } description: {
                        Text(localized("Drag a folder of images here.", "Arrastra aquí una carpeta con imágenes."))
                    } actions: {
                        Button(localized("Open…", "Abrir…")) { model.showOpenPanel() }
                    }
                } else {
                    ProgressView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            Divider()
            Text(model.status())
                .font(.callout)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
        }
    }
}

private struct FrameList: View {
    @Bindable var model: StackModel

    /// The frame the engine is working on.
    private var activeFrame: URL? {
        model.snapshot.flatMap { model.frames.indices.contains($0.frameIndex) ? model.frames[$0.frameIndex] : nil }
    }

    var body: some View {
        ScrollViewReader { scroller in
            List(model.frames, id: \.self, selection: $model.selectedFrame) { url in
                HStack {
                    Text(url.lastPathComponent)
                        .monospacedDigit()
                        .lineLimit(1)
                        .fontWeight(url == activeFrame ? .bold : .regular)
                    if url == activeFrame {
                        Spacer()
                        Image(systemName: "square.stack.3d.up.fill")
                            .foregroundStyle(.tint)
                    }
                }
            }
            .onChange(of: activeFrame) { _, frame in
                if let frame { scroller.scrollTo(frame) }
            }
        }
        .toolbar {
            Button(localized("Open", "Abrir"), systemImage: "folder") { model.showOpenPanel() }
                .help(localized("Open a folder or images", "Abrir carpeta o imágenes"))
                .disabled(model.isProcessing)
            SettingsLink {
                Label(localized("Settings", "Configuración"), systemImage: "gearshape")
            }
            .help(localized("Settings", "Configuración"))
        }
    }
}

private struct ParameterPanel: View {
    @Bindable var model: StackModel

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Group {
                VStack(alignment: .leading, spacing: 6) {
                    Text(localized("Method", "Método")).font(.headline)
                    Picker(localized("Method", "Método"), selection: $model.options.method) {
                        Text(localized("A: weighted average", "A: media ponderada")).tag(StackMethod.weightedAverage)
                        Text(localized("B: depth map", "B: mapa de profundidad")).tag(StackMethod.depthMap)
                        Text(localized("C: pyramid", "C: pirámide")).tag(StackMethod.pyramid)
                    }
                    .pickerStyle(.radioGroup)
                    .labelsHidden()
                }

                ParameterSlider(
                    title: localized("Radius", "Radio"), value: $model.options.radius, range: StackOptions.radiusRange,
                    help: model.options.method == .pyramid
                        ? localized("Method C does not use it", "El método C no lo usa")
                        : localized("Area analyzed to measure sharpness", "Área que se analiza para medir la nitidez"))
                    .disabled(model.options.method == .pyramid)
                ParameterSlider(
                    title: localized("Smoothing", "Suavizado"), value: $model.options.smoothing, range: StackOptions.smoothingRange,
                    help: localized("Softens the transitions between photos", "Suaviza las transiciones entre fotos"))

                VStack(alignment: .leading, spacing: 6) {
                    Toggle(localized("Align images", "Alinear imágenes"), isOn: $model.options.align)
                    Toggle(localized("Crop to common area", "Recortar al área común"), isOn: $model.options.crop)
                        .disabled(!model.options.align)
                }
            }
            .disabled(model.isProcessing)

            if model.isProcessing {
                VStack(alignment: .leading, spacing: 6) {
                    // One bar for both states (indeterminate without progress),
                    // so that the cancel button does not move.
                    ProgressView(value: model.progress.map { Double($0.completed) / Double($0.total) }) {
                        Text(model.progress.map { "\($0.stage.name) \($0.completed)/\($0.total)" }
                             ?? localized("Preparing…", "Preparando…"))
                            .monospacedDigit()
                    }
                    .progressViewStyle(.linear)
                    Button(localized("Cancel", "Cancelar")) { model.cancel() }
                        .keyboardShortcut(.cancelAction)
                }
            } else {
                Button(localized("Process", "Procesar")) { model.process() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .keyboardShortcut(.return)
                    .disabled(model.frames.count < 2)
            }

            Divider()
            Button(localized("Save…", "Guardar…")) { model.showSavePanel() }
                .disabled(model.result == nil || model.isProcessing)

            Spacer()
        }
        .padding()
    }
}

private struct ParameterSlider: View {
    let title: String
    @Binding var value: Int
    let range: ClosedRange<Int>
    let help: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(title).font(.headline)
                Spacer()
                Text("\(value)").monospacedDigit().foregroundStyle(.secondary)
            }
            Slider(
                value: Binding(get: { Double(value) }, set: { value = Int($0.rounded()) }),
                in: Double(range.lowerBound)...Double(range.upperBound))
            Text(help).font(.caption).foregroundStyle(.secondary)
        }
    }
}
