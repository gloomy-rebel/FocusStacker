import AppKit
import FocusStackKit
import SwiftUI

/// The format and quality choices shown at the bottom of the save panel.
struct SaveAccessory: View {
    @Bindable var settings: AppSettings
    let formatChanged: (OutputFormat) -> Void

    static func makeView(settings: AppSettings, formatChanged: @escaping (OutputFormat) -> Void) -> NSView {
        let view = NSHostingView(rootView: SaveAccessory(settings: settings, formatChanged: formatChanged))
        view.frame.size = view.fittingSize
        return view
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker(localized("Format:", "Formato:"), selection: $settings.saveFormat) {
                ForEach(OutputFormat.available, id: \.self) { Text($0.name).tag($0) }
            }
            .onChange(of: settings.saveFormat) { _, format in formatChanged(format) }

            HStack {
                Text(localized("Quality:", "Calidad:"))
                Slider(value: $settings.saveQuality, in: 0.1...1)
                Text("\(Int((settings.saveQuality * 100).rounded()))")
                    .monospacedDigit()
                    .frame(width: 30, alignment: .trailing)
            }
            .disabled(!settings.saveFormat.isLossy)

            // Always present, so that the panel does not change size.
            Text(note)
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, minHeight: 28, alignment: .topLeading)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .frame(width: 420)
    }

    private var note: String {
        let format = settings.saveFormat
        if !format.keepsMetadata && (settings.copyPhotoInformation || settings.copyLocation) {
            return localized("\(format.name) files cannot hold camera data or location.",
                             "Los archivos \(format.name) no pueden guardar datos de la cámara ni ubicación.")
        }
        return format.isLossy
            ? localized("Lossy compression. JPEG and JPEG 2000 keep 8 bits per channel, HEIC and AVIF 10.",
                        "Con pérdida. JPEG y JPEG 2000 guardan 8 bits por canal; HEIC y AVIF, 10.")
            : localized("Lossless.", "Sin pérdida.")
    }
}
