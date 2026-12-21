import SwiftUI

/// A step-by-step introduction to NaviApp, started from the settings screen. Each step
/// has a short text and, where it helps, buttons to hear an example: a sound, a direction
/// or a guidance sentence.
struct TutorialView: View {
    private struct Demo: Identifiable {
        let id = UUID()
        let label: String
        let action: () -> Void
    }

    private struct Step {
        let title: String
        let text: String
        var demos: [Demo] = []
    }

    @ObservedObject private var guide = Guide.shared
    @Environment(\.dismiss) private var dismiss
    @State private var index = 0
    @AccessibilityFocusState private var titleFocused: Bool

    private var wake: String { NaviSettings.shared.wakeWord }

    private var steps: [Step] {
        [
            Step(title: "Welkom bij NaviApp",
                 text: "NaviApp helpt je iets te vinden en brengt je erheen: een deur, een zitplaats, een vuilbak, een trap, een roltrap, een zebrapad of een lift. Je stok blijft je eerste hulp: die vangt obstakels op, de app wijst het doel aan. De app zegt nooit of iets veilig is. Met de knoppen Vorige en Volgende onderaan ga je door deze rondleiding."),
            Step(title: "De telefoon dragen",
                 text: "Draag de iPhone rechtop op je borst, in een borsthouder, borstzakje of aan een koord, met de camera naar voren. Links en rechts gaan uit van de richting van je borst. Een hoofdtelefoon met open oren, zoals beengeleiding, is het fijnst: dan hoor je het verkeer en ook links of rechts in de geluiden."),
            Step(title: "Iets zoeken",
                 text: "Druk op een zoekknop, bijvoorbeeld Zoek deur, of zeg tegen Siri: NaviApp zoek een deur. De app zegt: Ik zoek een deur, draai langzaam rond. Ziet hij er een, dan hoor je hoe ver en in welke richting. Zijn er meer, dan kiest hij de dichtstbijzijnde; met Volgende ga je naar een andere. Onderweg zegt hij alleen iets als de richting verandert of je dichterbij komt. Bij aankomst: recht voor je, op armlengte.",
                 demos: [
                    Demo(label: "Voorbeeld: gevonden") { guide.demoSay("Deur gevonden, 3 meter, iets naar links.") },
                    Demo(label: "Voorbeeld: onderweg") { guide.demoSay("2 meter, recht voor je.") },
                    Demo(label: "Voorbeeld: aangekomen") { guide.demoSay("Deur recht voor je, op armlengte.") },
                 ]),
            Step(title: "De Navi-stand",
                 text: "Met de knop Navi aan, of via Siri met NaviApp Navi, kijkt de app voortdurend mee. Uit zichzelf meldt hij alleen wat belangrijk is: trappen, zebrapaden, liften, randen naar beneden, obstakels op hoofdhoogte en obstakels die te dichtbij komen. Twijfelt hij, dan zegt hij mogelijk, zoals mogelijk trap. Camera en LiDAR samen gebruiken veel batterij; bij weinig batterij waarschuwt hij."),
            Step(title: "De geluiden",
                 text: "Elke soort melding heeft een eigen geluid. Probeer ze hieronder. Met een hoofdtelefoon hoor je ook de richting: links of rechts in je oor.",
                 demos: [
                    Demo(label: "Trap omhoog: drie stijgende tonen") { guide.demoSound(.stairsUp) },
                    Demo(label: "Trap omlaag: drie dalende tonen") { guide.demoSound(.stairsDown) },
                    Demo(label: "Trap, richting onbekend: twee gelijke tonen") { guide.demoSound(.stairsUnknown) },
                    Demo(label: "Zebrapad: drie klikjes") { guide.demoSound(.crosswalk) },
                    Demo(label: "Lift: zacht belletje") { guide.demoSound(.lift) },
                    Demo(label: "Rand naar beneden: dalende fluittoon") { guide.demoSound(.drop) },
                    Demo(label: "Obstakel op hoofdhoogte: hoge piep") { guide.demoSound(.headHeight) },
                    Demo(label: "Obstakel te dichtbij: lage piep") { guide.demoSound(.nearObstacle) },
                    Demo(label: "Richting: links") { guide.demoSound(.lift, pan: -1) },
                    Demo(label: "Richting: rechts") { guide.demoSound(.lift, pan: 1) },
                 ]),
            Step(title: "Navi iets vragen",
                 text: "Tik twee keer met twee vingers op het scherm, het magische tikgebaar. Navi zegt Ja? en luistert naar één opdracht, zonder wekwoord. Staat in de instellingen altijd luisteren aan, dan kan je ook gewoon \(wake) zeggen en meteen je opdracht. Voorbeelden: zoek een deur, breng me naar de lift, volgende, waar is het, lees bordje, omweg, knoppen, knop 3, beschrijf, foute melding, zuinig, stop, en Navi uit.",
                 demos: [
                    Demo(label: "Probeer het nu: luister naar één opdracht") { guide.listenOnce() },
                 ]),
            Step(title: "Bordjes en omweg",
                 text: "Zeg lees bordje, of druk op Lees bordje. De app leest de grootste bordjes in beeld voor, met waar ze hangen en de pijl ernaast, bijvoorbeeld: bordje 4 meter, iets naar links, hoog: perron 5 tot 8, pijl naar rechts. Staat er iets groots voor je, zeg dan omweg. De app zoekt een vrije doorgang, brengt je erlangs en zegt daarna je oude richting.",
                 demos: [
                    Demo(label: "Voorbeeld: bordje") { guide.demoSay("Bordje 4 meter, iets naar links, hoog: Perron 5 tot 8, pijl naar rechts.") },
                    Demo(label: "Voorbeeld: omweg") { guide.demoSay("Omweg: iets naar rechts, 1,5 meter.") },
                 ]),
            Step(title: "In de lift",
                 text: "Zeg knoppen. Navi leest de knoppen voor van boven naar onder, en noemt daarna meteen de knop waar je vinger op staat. Wil je naar een bepaalde knop, zeg dan bijvoorbeeld knop 3. De app volgt je wijsvinger en zegt naar rechts of iets hoger, tot je vinger op de knop staat. Een knop met E of G telt als 0, min 1 is de kelder.",
                 demos: [
                    Demo(label: "Voorbeeld: knoppen voorlezen") { guide.demoSay("Liftknoppen van boven naar onder: 3 en 4, 1 en 2, 0 en min 1.") },
                    Demo(label: "Voorbeeld: vinger naar knop") { guide.demoSay("Iets naar rechts en hoger.") },
                 ]),
            Step(title: "Privacy en foute meldingen",
                 text: "Alles wat met veiligheid te maken heeft, werkt op de iPhone zelf, ook zonder internet. Niets wordt bewaard. Alleen als je foute melding zegt, bewaart de app dat moment, met één foto, zodat de app beter kan worden; je vindt het in de app Bestanden bij NaviApp. Beschrijf stuurt één foto naar Claude, maar alleen als je dat in de instellingen toestaat en een sleutel invult."),
            Step(title: "Klaar",
                 text: "Alles uit deze rondleiding kan je aanpassen in de instellingen: wat Navi meldt, de afstanden, de geluiden, de stem en de snelheid. Begin thuis met zoek zitplaats in een vertrouwde kamer, en neem de app pas daarna mee naar buiten. Je kan deze rondleiding altijd opnieuw starten vanuit de instellingen."),
        ]
    }

    var body: some View {
        let all = steps
        let step = all[index]
        VStack(spacing: 16) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("Stap \(index + 1) van \(all.count)")
                        .font(.subheadline)
                    Text(step.title)
                        .font(.title.bold())
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityFocused($titleFocused)
                    Text(step.text)
                        .font(.body)
                    ForEach(step.demos) { demo in
                        Button(action: demo.action) {
                            Text(demo.label)
                                .frame(maxWidth: .infinity, minHeight: 48)
                        }
                        .buttonStyle(.bordered)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
            }

            HStack(spacing: 16) {
                Button {
                    index -= 1
                } label: {
                    Text("Vorige").frame(maxWidth: .infinity, minHeight: 56)
                }
                .buttonStyle(.bordered)
                .disabled(index == 0)

                Button {
                    if index < all.count - 1 { index += 1 } else { dismiss() }
                } label: {
                    Text(index < all.count - 1 ? "Volgende" : "Afsluiten").frame(maxWidth: .infinity, minHeight: 56)
                }
                .buttonStyle(.borderedProminent)
            }
            .padding(.horizontal)
            .padding(.bottom)
        }
        .navigationTitle("Rondleiding")
        .onChange(of: index) { _ in
            // Bring VoiceOver to the new step's title, so it reads the step from the top.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { titleFocused = true }
        }
        .onAppear { titleFocused = true }
    }
}
