import SwiftUI

struct ContentView: View {
    @ObservedObject private var guide = Guide.shared
    @State private var liftFloor = 0

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    Text(guide.status)
                        .font(.title2)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity, minHeight: 100)
                        .accessibilityLabel("Status: \(guide.status)")

                    bigButton(guide.naviMode ? "Navi uit" : "Navi aan") { guide.toggleNaviMode() }

                    ForEach(ObjectKind.allCases) { kind in
                        bigButton("Zoek \(kind.singular)") { guide.startSearch(kind) }
                    }

                    HStack(spacing: 16) {
                        bigButton("Waar is het?") { guide.repeatStatus() }
                        bigButton("Volgende") { guide.next() }
                            .disabled(guide.phase != .guiding)
                    }

                    HStack(spacing: 16) {
                        bigButton("Lees bordje") { guide.readSigns() }
                        bigButton("Omweg") { guide.findDetour() }
                    }

                    HStack(spacing: 16) {
                        bigButton("Liftknoppen") { guide.startPanel() }
                        bigButton("Zoek knop \(LiftPanel.spoken(liftFloor))") { guide.findLiftButton(liftFloor) }
                    }
                    Stepper("Liftknop: \(LiftPanel.spoken(liftFloor))", value: $liftFloor, in: -3...10)

                    HStack(spacing: 16) {
                        bigButton("Beschrijf") { guide.describeScene() }
                        bigButton("Foute melding") { guide.reportIncident() }
                    }

                    bigButton(guide.watchMode ? "Obstakelwacht uit" : "Obstakelwacht aan") { guide.toggleWatchMode() }

                    bigButton("Stop", role: .destructive) { guide.stop() }
                        .disabled(guide.phase == .idle)

                    NavigationLink {
                        SettingsView()
                    } label: {
                        Text("Instellingen")
                            .font(.title3.bold())
                            .frame(maxWidth: .infinity, minHeight: 56)
                    }
                    .buttonStyle(.bordered)
                }
                .padding()
            }
            // VoiceOver's two-finger double tap: listen for one command.
            .accessibilityAction(.magicTap) { guide.listenOnce() }
        }
    }

    private func bigButton(_ title: String, role: ButtonRole? = nil, action: @escaping () -> Void) -> some View {
        Button(role: role, action: action) {
            Text(title)
                .font(.title3.bold())
                .frame(maxWidth: .infinity, minHeight: 56)
        }
        .buttonStyle(.borderedProminent)
    }
}
