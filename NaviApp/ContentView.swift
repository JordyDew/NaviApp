import SwiftUI

struct ContentView: View {
    @ObservedObject private var guide = Guide.shared

    var body: some View {
        ScrollView {
        VStack(spacing: 16) {
            Text(guide.status)
                .font(.title2)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity, minHeight: 100)
                .accessibilityLabel("Status: \(guide.status)")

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

            bigButton(guide.watchMode ? "Obstakelwacht uit" : "Obstakelwacht aan") { guide.toggleWatchMode() }

            bigButton("Stop", role: .destructive) { guide.stop() }
                .disabled(guide.phase == .idle)

            Toggle("Waarschuw ook tijdens zoeken voor obstakels op hoofdhoogte", isOn: $guide.headWarnings)
        }
        .padding()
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
