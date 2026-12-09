import FocusStackKit
import SwiftUI

/// The Settings window.
struct PreferencesView: View {
    @Bindable var settings: AppSettings

    var body: some View {
        Form {
            Section {
                Picker(localized("Language", "Idioma"), selection: $settings.language) {
                    Text(localized("System default", "Del sistema")).tag(Language?.none)
                    Divider()
                    // Each language is named in itself.
                    Text("English").tag(Language?.some(.english))
                    Text("Español").tag(Language?.some(.spanish))
                }
            } footer: {
                if Language.current != settings.launchLanguage {
                    footnote(localized(
                        "The menus and dialogs provided by macOS will change when you restart Focus Stacker.",
                        "Los menús y diálogos propios de macOS cambiarán al reiniciar Focus Stacker."))
                }
            }

            Section {
                Picker(localized("Processing animation", "Animación al procesar"), selection: $settings.animation) {
                    Text(localized("Image being built", "Resultado en curso")).tag(PreviewStyle.composite)
                    Text(localized("Depth map", "Mapa de profundidad")).tag(PreviewStyle.depthMap)
                }
                .pickerStyle(.radioGroup)
            } footer: {
                footnote(localized(
                    "Applies from the next time you process. The final image is shown at the end.",
                    "Se aplica desde el siguiente proceso. Al terminar se muestra la imagen final."))
            }

            Section {
                Toggle(localized("Sort photos by focus", "Ordenar las fotos por enfoque"), isOn: $settings.sortByFocus)
            } footer: {
                footnote(localized(
                    "For photos whose names do not follow the focus order. Takes a few seconds more the first time.",
                    "Para fotos cuyos nombres no siguen el orden de enfoque. Tarda unos segundos más la primera vez."))
            }

            Section {
                Toggle(localized("Copy photo information", "Copiar datos de la foto"),
                       isOn: $settings.copyPhotoInformation)
                Toggle(localized("Copy location (GPS)", "Copiar ubicación (GPS)"),
                       isOn: $settings.copyLocation)
            } footer: {
                footnote(localized(
                    "Camera, lens, exposure and date come from the middle photo of the series. JPEG 2000 and OpenEXR files cannot hold them.",
                    "La cámara, el objetivo, la exposición y la fecha salen de la foto central de la serie. Los archivos JPEG 2000 y OpenEXR no pueden guardarlos."))
            }
        }
        .formStyle(.grouped)
        .frame(width: 480, height: 520)
    }

    private func footnote(_ text: String) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}
