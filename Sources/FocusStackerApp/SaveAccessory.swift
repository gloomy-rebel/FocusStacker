import AppKit
import FocusStackKit

/// The format and quality choices shown at the bottom of the save panel. Plain
/// AppKit: it is what NSSavePanel lays out reliably.
@MainActor
final class SaveAccessory: NSView {
    private let settings: AppSettings
    private let formatChanged: (OutputFormat) -> Void
    private let popUp = NSPopUpButton(frame: .zero, pullsDown: false)
    private let slider = NSSlider(value: 0.9, minValue: 0.1, maxValue: 1, target: nil, action: nil)
    private let value = NSTextField(labelWithString: "")
    private let note = NSTextField(wrappingLabelWithString: "")
    private let qualityLabel = NSTextField(labelWithString: localized("Quality:", "Calidad:"))

    static func makeView(settings: AppSettings, formatChanged: @escaping (OutputFormat) -> Void) -> NSView {
        SaveAccessory(settings: settings, formatChanged: formatChanged)
    }

    private init(settings: AppSettings, formatChanged: @escaping (OutputFormat) -> Void) {
        self.settings = settings
        self.formatChanged = formatChanged
        super.init(frame: .zero)

        for format in OutputFormat.available { popUp.addItem(withTitle: format.name) }
        popUp.selectItem(at: OutputFormat.available.firstIndex(of: settings.saveFormat) ?? 0)
        popUp.target = self
        popUp.action = #selector(formatPicked)

        slider.doubleValue = settings.saveQuality
        slider.target = self
        slider.action = #selector(qualityMoved)
        slider.widthAnchor.constraint(equalToConstant: 200).isActive = true
        value.alignment = .right
        value.widthAnchor.constraint(equalToConstant: 32).isActive = true

        note.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        note.textColor = .secondaryLabelColor
        note.preferredMaxLayoutWidth = 360

        let formatRow = NSStackView(views: [NSTextField(labelWithString: localized("Format:", "Formato:")), popUp])
        let qualityRow = NSStackView(views: [qualityLabel, slider, value])
        for row in [formatRow, qualityRow] { row.orientation = .horizontal; row.spacing = 8 }
        let column = NSStackView(views: [formatRow, qualityRow, note])
        column.orientation = .vertical
        column.alignment = .leading
        column.spacing = 10
        column.edgeInsets = NSEdgeInsets(top: 12, left: 20, bottom: 12, right: 20)
        column.translatesAutoresizingMaskIntoConstraints = false
        addSubview(column)
        NSLayoutConstraint.activate([
            column.leadingAnchor.constraint(equalTo: leadingAnchor),
            column.trailingAnchor.constraint(equalTo: trailingAnchor),
            column.topAnchor.constraint(equalTo: topAnchor),
            column.bottomAnchor.constraint(equalTo: bottomAnchor),
            widthAnchor.constraint(equalToConstant: 420),
        ])
        refresh()
        layoutSubtreeIfNeeded()
        setFrameSize(fittingSize)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    private var format: OutputFormat { OutputFormat.available[max(0, popUp.indexOfSelectedItem)] }

    @objc private func formatPicked() {
        settings.saveFormat = format
        refresh()
        formatChanged(format)
    }

    @objc private func qualityMoved() {
        settings.saveQuality = slider.doubleValue
        refresh()
    }

    private func refresh() {
        let format = format
        slider.isEnabled = format.isLossy
        qualityLabel.textColor = format.isLossy ? .labelColor : .disabledControlTextColor
        value.stringValue = "\(Int((slider.doubleValue * 100).rounded()))"
        value.textColor = format.isLossy ? .labelColor : .disabledControlTextColor
        if !format.keepsMetadata && (settings.copyPhotoInformation || settings.copyLocation) {
            note.stringValue = localized("\(format.name) files cannot hold camera data or location.",
                                         "Los archivos \(format.name) no pueden guardar datos de la cámara ni ubicación.")
        } else if format.isLossy {
            note.stringValue = localized(
                "Lossy compression. JPEG and JPEG 2000 keep 8 bits per channel, HEIC and AVIF 10.",
                "Con pérdida. JPEG y JPEG 2000 guardan 8 bits por canal; HEIC y AVIF, 10.")
        } else {
            note.stringValue = localized("Lossless.", "Sin pérdida.")
        }
    }
}
