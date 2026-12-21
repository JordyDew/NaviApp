import AVFoundation
import SwiftUI

struct SettingsView: View {
    @ObservedObject private var settings = NaviSettings.shared
    @ObservedObject private var guide = Guide.shared
    @State private var apiKey = ""
    @State private var hasKey = APIKeyStore.key != nil
    @State private var savedReports = IncidentLog.savedCount
    @State private var confirmDelete = false

    private func meters(_ value: Double) -> String {
        value == value.rounded() ? "\(Int(value)) meter" : String(format: "%.1f meter", value).replacingOccurrences(of: ".", with: ",")
    }

    private func percent(_ value: Double) -> String { "\(Int((value * 100).rounded())) procent" }

    var body: some View {
        Form {
            Section("Uitleg") {
                NavigationLink("Rondleiding starten") { TutorialView() }
            }

            Section("Navi") {
                Toggle("Altijd luisteren naar het wekwoord. Kan VoiceOver onhoorbaar maken", isOn: $settings.listenForWakeWord)
                    .onChange(of: settings.listenForWakeWord) { _ in guide.listeningSettingChanged() }
                Text("Altijd kan: tik twee keer met twee vingers, dan luistert Navi naar één opdracht, zonder wekwoord.")
                    .font(.footnote)
                TextField("Wekwoord", text: $settings.wakeWord)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .accessibilityLabel("Wekwoord, nu \(settings.wakeWord)")
                Toggle("Spaarstand: minder meekijken, langer batterij", isOn: $settings.saverMode)
                Stepper("Batterijwaarschuwing bij \(percent(settings.batteryWarningLevel))",
                        value: $settings.batteryWarningLevel, in: 0.05...0.5, step: 0.05)
            }

            Section("Uit zichzelf melden in Navi") {
                Toggle("Trappen en roltrappen", isOn: $settings.announceStairs)
                Toggle("Zebrapaden", isOn: $settings.announceCrosswalks)
                Toggle("Afgronden en randen naar beneden", isOn: $settings.announceDrops)
                Toggle("Obstakels op hoofdhoogte", isOn: $settings.announceHeadHeight)
                Toggle("Obstakels die te dichtbij komen", isOn: $settings.announceNearObstacles)
                Toggle("Liften", isOn: $settings.announceLifts)
                Toggle("Ook bij twijfel melden, als mogelijk", isOn: $settings.announceDoubt)
            }

            Section("Afstanden") {
                Stepper("Obstakel te dichtbij: \(meters(settings.nearObstacleDistance))",
                        value: $settings.nearObstacleDistance, in: 0.5...3, step: 0.25)
                Stepper("Hoofdhoogte vooruit kijken: \(meters(settings.headHeightDistance))",
                        value: $settings.headHeightDistance, in: 0.75...3, step: 0.25)
                Stepper("Afgrond vooruit kijken: \(meters(settings.dropDistance))",
                        value: $settings.dropDistance, in: 1...4, step: 0.5)
            }

            Section("Geluiden") {
                Toggle("Geluiden", isOn: $settings.sounds)
                Toggle("Richting in het geluid, links of rechts in je oor", isOn: $settings.stereoDirection)
                Toggle("Kort woord bij het geluid", isOn: $settings.wordWithSound)
                Stepper("Volume geluiden: \(percent(settings.soundVolume))",
                        value: $settings.soundVolume, in: 0.1...1, step: 0.1)
            }

            Section("Spraak") {
                Toggle("Stem en snelheid van VoiceOver gebruiken", isOn: $settings.useVoiceOverVoice)
                if !settings.useVoiceOverVoice {
                    Picker("Stem van Navi", selection: $settings.voiceIdentifier) {
                        Text("Standaard Vlaamse stem").tag("")
                        ForEach(Speaker.dutchVoices, id: \.identifier) { voice in
                            Text("\(voice.name), \(voice.language)").tag(voice.identifier)
                        }
                    }
                    Stepper("Spreeksnelheid: \(percent(settings.speechRate))",
                            value: $settings.speechRate, in: 0.2...1, step: 0.05)
                }
                Stepper("Tijdens begeleiden ten minste elke \(Int(settings.guidanceInterval)) seconden iets zeggen",
                        value: $settings.guidanceInterval, in: 3...20, step: 1)
                Toggle("Tijdens zoeken waarschuwen voor obstakels op hoofdhoogte", isOn: $guide.headWarnings)
            }

            Section("Lift") {
                Toggle("Knop onder je vinger meteen noemen", isOn: $settings.nameButtonUnderFinger)
            }

            Section("Beschrijven via Claude") {
                Toggle("Beschrijven via de cloud toestaan", isOn: $settings.cloudDescriptions)
                Text("Alleen als je het vraagt, met Navi beschrijf of de knop Beschrijf. Er wordt dan één foto naar Claude gestuurd.")
                    .font(.footnote)
                SecureField(hasKey ? "Sleutel ingevuld. Typ om te vervangen" : "API-sleutel van Claude", text: $apiKey)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button("Sleutel bewaren") {
                    APIKeyStore.save(apiKey)
                    apiKey = ""
                    hasKey = APIKeyStore.key != nil
                }
                .disabled(apiKey.isEmpty)
                if hasKey {
                    Button("Sleutel wissen", role: .destructive) {
                        APIKeyStore.save("")
                        hasKey = false
                    }
                }
            }

            Section("Foute meldingen") {
                Toggle("Navi foute melding bewaart dat moment", isOn: $settings.incidentReports)
                Text("Verder wordt niets bewaard. Bewaarde meldingen staan in de app Bestanden, bij NaviApp. Nu bewaard: \(savedReports).")
                    .font(.footnote)
                Button("Alle foute meldingen wissen", role: .destructive) { confirmDelete = true }
                    .disabled(savedReports == 0)
            }
        }
        .navigationTitle("Instellingen")
        .confirmationDialog("Alle bewaarde foute meldingen definitief wissen?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Wissen", role: .destructive) {
                IncidentLog.deleteAll()
                savedReports = IncidentLog.savedCount
            }
        }
        .onAppear { savedReports = IncidentLog.savedCount }
    }
}
