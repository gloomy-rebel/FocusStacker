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
                SettingsPanel(model: model)
                    .frame(width: 270)
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            model.open(urls)
            return true
        }
        .alert("Error", isPresented: Binding(
            get: { model.errorMessage != nil },
            set: { if !$0 { model.errorMessage = nil } }
        )) {
            Button("Aceptar") {}
        } message: {
            Text(model.errorMessage ?? "")
        }
    }

    private var viewer: some View {
        VStack(spacing: 0) {
            Picker("Vista", selection: $model.preview) {
                Text("Foto").tag(Preview.frame)
                if model.resultImage != nil { Text("Resultado").tag(Preview.result) }
                if model.depthImage != nil { Text("Profundidad").tag(Preview.depthMap) }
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
                        frameCount: model.frames.count)
                } else if let image = model.shownImage {
                    ZoomableImageView(image: image)
                } else if model.frames.isEmpty {
                    ContentUnavailableView {
                        Label("Sin imágenes", systemImage: "square.stack.3d.up")
                    } description: {
                        Text("Arrastra aquí una carpeta con imágenes PNG.")
                    } actions: {
                        Button("Abrir…") { model.showOpenPanel() }
                    }
                } else {
                    ProgressView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            Divider()
            Text(model.status)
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
            Button("Abrir", systemImage: "folder") { model.showOpenPanel() }
                .help("Abrir carpeta o imágenes PNG")
                .disabled(model.isProcessing)
        }
    }
}

private struct SettingsPanel: View {
    @Bindable var model: StackModel

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Group {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Método").font(.headline)
                    Picker("Método", selection: $model.options.method) {
                        Text("A: media ponderada").tag(StackMethod.weightedAverage)
                        Text("B: mapa de profundidad").tag(StackMethod.depthMap)
                    }
                    .pickerStyle(.radioGroup)
                    .labelsHidden()
                }

                ParameterSlider(
                    title: "Radio", value: $model.options.radius, range: StackOptions.radiusRange,
                    help: "Área que se analiza para medir la nitidez")
                ParameterSlider(
                    title: "Suavizado", value: $model.options.smoothing, range: StackOptions.smoothingRange,
                    help: "Suaviza las transiciones entre fotos")

                VStack(alignment: .leading, spacing: 6) {
                    Toggle("Alinear imágenes", isOn: $model.options.align)
                    Toggle("Recortar al área común", isOn: $model.options.crop)
                        .disabled(!model.options.align)
                }
            }
            .disabled(model.isProcessing)

            if model.isProcessing {
                VStack(alignment: .leading, spacing: 6) {
                    // One bar for both states (indeterminate without progress),
                    // so that the cancel button does not move.
                    ProgressView(value: model.progress.map { Double($0.completed) / Double($0.total) }) {
                        Text(model.progress.map { "\($0.stage.rawValue) \($0.completed)/\($0.total)" } ?? "Preparando…")
                            .monospacedDigit()
                    }
                    .progressViewStyle(.linear)
                    Button("Cancelar") { model.cancel() }
                        .keyboardShortcut(.cancelAction)
                }
            } else {
                Button("Procesar") { model.process() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .keyboardShortcut(.return)
                    .disabled(model.frames.count < 2)
            }

            Divider()
            VStack(alignment: .leading, spacing: 8) {
                Button("Guardar PNG…") { model.showSavePanel(depthMap: false) }
                    .disabled(model.result == nil)
                Button("Guardar mapa de profundidad…") { model.showSavePanel(depthMap: true) }
                    .disabled(model.depthMap == nil)
            }
            .disabled(model.isProcessing)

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
