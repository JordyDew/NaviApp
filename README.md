# NaviApp

Een iPhone-app die blinde en slechtziende mensen naar een object begeleidt: een deur, een zitplaats, een vuilbak, een trap, een roltrap, een zebrapad of een lift, en naar de juiste liftknop. De app herkent het object met de camera, bepaalt met LiDAR waar het in de ruimte staat, en zegt dan hoe ver het is en of het links of rechts ligt.

De app vervangt de witte stok niet. De stok vangt obstakels op, de app helpt je enkel het doel te vinden. Gebruik ze niet om over te steken.

## Navi-stand

Zet de Navi-stand aan met de knop Navi aan, of met "NaviApp Navi" via Siri of de actieknop. Navi kijkt dan voortdurend mee en luistert naar je, zonder Siri. Zeg "Navi" en meteen daarna wat je wil:

- "Navi, zoek een deur", "Navi, breng me naar de lift"
- "Navi, volgende", "Navi, waar is het"
- "Navi, lees bordje", "Navi, omweg"
- "Navi, knoppen": leest de liftknoppen voor en noemt daarna meteen de knop waar je vinger op staat. "Navi, knop 3" brengt je vinger naar knop 3.
- "Navi, beschrijf": stuurt één foto naar Claude voor een korte beschrijving. Alleen als je dat in de instellingen toestaat en een sleutel invult.
- "Navi, foute melding": bewaart dat moment (de meldingen van de laatste minuut en één foto) om de app te verbeteren. Verder wordt niets bewaard.
- "Navi, zuinig": spaarstand aan of uit.
- "Navi, stop" stopt wat Navi aan het doen is; nog eens "stop", of "Navi uit", zet Navi uit.

Uit zichzelf meldt Navi alleen trappen, zebrapaden, liften, randen naar beneden, obstakels op hoofdhoogte en obstakels die te dichtbij komen. Elk heeft een eigen geluid, en met een hoofdtelefoon hoor je het links of rechts:

- trap omhoog: drie stijgende tonen; trap omlaag: drie dalende tonen; trap, richting onbekend: twee gelijke tonen;
- zebrapad: drie korte klikjes; lift: een zacht belletje;
- rand naar beneden: een dalende fluittoon, met "Opgelet, rand naar beneden";
- hoofdhoogte: een hoge piep; te dichtbij: een lage piep. Hoe dichter, hoe sneller.

Twijfelt Navi, dan zegt hij "mogelijk trap". Bij weinig batterij waarschuwt hij en kan je de spaarstand aanzetten.

**Luisteren en VoiceOver.** Zolang de microfoon aan staat, kan iOS het geluid van VoiceOver naar het oorluidsprekertje sturen, waardoor VoiceOver bijna onhoorbaar wordt. De app zet het geluid dan terug naar de luidspreker. Lukt dat bij jou niet, zet dan in Instellingen "Altijd luisteren naar het wekwoord" uit. Je vraagt Navi dan iets door twee keer met twee vingers op het scherm te tikken, het magische tikgebaar van VoiceOver: Navi zegt "Ja?" en luistert naar één opdracht, zonder wekwoord. Daarna gaat de microfoon weer uit. Die opdracht kan je ook op de actieknop zetten, met de actie "Luister naar één opdracht" in de app Opdrachten.

Navi luistert alleen zolang de app open staat. Camera, LiDAR en microfoon samen gebruiken veel batterij: reken op een uur of twee.

## Instellingen

Bovenaan de instellingen staat "Rondleiding starten": een uitleg in tien stappen, met knoppen om de geluiden, links en rechts, en voorbeeldzinnen te horen, en om meteen een spraakopdracht te proberen.

Alles hierboven is in te stellen in Instellingen, onderaan het hoofdscherm: het wekwoord, wat Navi uit zichzelf meldt, de afstanden, de geluiden en de richting, een kort woord bij het geluid, een eigen stem of de stem van VoiceOver, de spreeksnelheid, de spaarstand en de batterijwaarschuwing, beschrijven via Claude met je sleutel, en het bewaren van foute meldingen.

## Hoe het werkt

1. Je vraagt een object: met Siri, met de actieknop, of met een knop in de app.
2. De app zegt "Ik zoek een deur. Draai langzaam rond."
3. Zodra hij iets ziet, zegt hij bijvoorbeeld "3 deuren gevonden. Dichtstbijzijnde 4 meter, iets naar rechts." Hij kiest de dichtstbijzijnde. Met "Volgende" ga je naar een andere.
4. Onderweg hoor je alleen iets als de richting verandert, als de afstand een of twee meter kleiner wordt, of na zes seconden stilte.
5. Als je er bent: "Deur recht voor je, op armlengte." De app stopt dan.

Een zitplaats waar iemand op zit, telt als bezet en wordt overgeslagen.

## Obstakels op hoofdhoogte

De app piept bij obstakels op borst- of hoofdhoogte die je stok mist, zoals takken, borden of de open deur van een bestelwagen. Hoe dichter het obstakel, hoe sneller het piepen. Bij de eerste piep tikt de telefoon ook even.

Iets wat tot op de grond komt, zoals een muur of een persoon, telt niet: dat vindt je stok. Het bereik is ongeveer anderhalve meter, in een strook zo breed als je schouders.

Zet de obstakelwacht aan met de knop of met "NaviApp obstakelwacht". Ze blijft dan aan, ook tussen het zoeken door. Tijdens het zoeken staan de waarschuwingen standaard ook aan; dat zet je uit met de schakelaar in de app.

Dit is een hulpmiddel, geen garantie. Dunne takken en glas ziet de LiDAR niet altijd.

## Trappen, roltrappen en zebrapaden

Zoek ze zoals een deur: "NaviApp zoek een trap", "zoek een roltrap", "zoek een zebrapad".

- **Trap:** de app zegt of de trap naar boven of naar beneden gaat, met de LiDAR. Bij een trap naar beneden stopt de begeleiding al op ongeveer 1 meter, met "Opgelet: trap naar beneden".
- **Roltrap:** het model kent geen roltrappen; het ziet ze als trap. Bewegen de treden, dan is het een roltrap, en de app zegt of hij van je weg beweegt of naar je toe komt. Een roltrap die stilstaat, telt als trap. Of de richting juist is, moet nog op een echte roltrap getest worden.
- **Zebrapad:** de app zoekt het patroon van witte strepen op de grond. Hij brengt je tot ongeveer 1 meter ervoor. Hij zegt nooit of oversteken veilig is: luister zelf naar het verkeer.

Gebruik bij trappen en zebrapaden altijd je stok. De app vindt ze, maar kan zich vergissen.

## Lift en liftknoppen

- **Lift zoeken:** "NaviApp zoek een lift". Het model kent geen liften. De app zoekt een deur zonder klink, met verdiepingsnummers of het woord "lift" ernaast of erboven. Dat lukt niet bij elke lift.
- **Liftknoppen voorlezen:** "NaviApp liftknoppen". De app leest de knoppen van boven naar onder: "5 en 6, 3 en 4, 1 en 2, 0 en min 1".
- **Een knop vinden:** "NaviApp liftknop 3", of kies de verdieping in de app en druk op Zoek knop. Breng je wijsvinger naar het paneel. De app volgt je vinger en zegt "naar rechts", "iets hoger", tot je vinger op de knop staat: "Je vinger staat op knop 3. Druk." Een knop met E of G telt als 0.

## Omweg rond een obstakel

Staat er iets groots voor je, zeg dan "NaviApp omweg" of druk op Omweg. De app zoekt met de LiDAR aan welke kant er vrije ruimte is en zegt bijvoorbeeld "Omweg: iets naar links, 1,5 meter". Hij begeleidt je naar dat punt, kijkt opnieuw, en zegt "Omweg klaar" met je oude richting erbij. Was je onderweg naar een deur of zitplaats, dan gaat de begeleiding daarna gewoon verder.

Ziet hij geen vrije doorgang, dan zegt hij dat. Kijk dan rustig rond, zodat hij meer van de vloer ziet, en vraag het opnieuw. Lage dingen, kleiner dan ongeveer 30 cm, laat hij aan je stok over. Trappen naar beneden en perronranden ziet hij niet betrouwbaar.

## Bordjes lezen

Zeg "NaviApp lees bordje" of druk op Lees bordje. De app leest de tekst in beeld voor, het grootste bordje eerst, met waar het hangt: "Bordje 4 meter, iets naar links, hoog: Perron 5 tot 8." Hij leest Nederlands, Frans, Engels en Duits. Staat er een pijl naast de tekst, dan zegt hij die erbij: "Perron 5 tot 8, pijl naar rechts". Een pijl omhoog betekent meestal rechtdoor, en zo zegt hij het ook. Pijlen met een bocht herkent hij niet.

## Draagwijze

Draag de telefoon rechtop in een borsthouder, met de camera naar voren. Links en rechts gaan dan uit van de richting van je borst.

## Siri

Zeg bijvoorbeeld:

- "Zoek een deur met NaviApp"
- "NaviApp zoek een zitplaats"
- "NaviApp volgende"
- "NaviApp waar is het"
- "NaviApp lees bordje"
- "NaviApp omweg"
- "NaviApp liftknoppen"
- "NaviApp liftknop 3"
- "NaviApp obstakelwacht"
- "NaviApp stop"

Voor de actieknop: maak in de app Opdrachten een opdracht met "Zoek object" van NaviApp, en kies die opdracht bij Instellingen, Actieknop.

## Installeren met Sideloadly

Elke wijziging op de main-branch bouwt automatisch een nieuwe versie. Die staat als release "latest" op GitHub, bestand NaviApp.ipa. Open dat bestand in Sideloadly, log in met je Apple ID en installeer op de iPhone. Met een gratis Apple ID moet je de app elke zeven dagen opnieuw installeren.

Vereist: een iPhone met LiDAR (Pro-modellen), iOS 17 of nieuwer.

## Een object toevoegen

1. Voeg een case toe aan `ObjectKind` in `NaviApp/ObjectKind.swift`, met de Nederlandse namen en de labels van het model.
2. Voeg een regel toe aan `caseDisplayRepresentations` in `NaviApp/Intents.swift`, zodat Siri het woord kent.

Het model herkent de 601 klassen van Open Images V7, dus veel objecten zijn al beschikbaar zonder nieuw model. Een ander model kies je in `scripts/export_model.py`.

## Opbouw

- `Guide.swift`: de kern: de camera, in welke stand de app staat, en spreken. De onderdelen staan in aparte bestanden:
  - `Guide+Search.swift`: objecten zoeken en ernaar begeleiden;
  - `Guide+Detour.swift`: de omweg;
  - `Guide+Signs.swift`: bordjes lezen;
  - `Guide+Lift.swift`: liftknoppen;
  - `Guide+Navi.swift`: de Navi-stand;
  - `Guide+Extras.swift`: beschrijven via Claude en foute meldingen.
- `Detector.swift`: het herkenningsmodel (Core ML via Vision).
- `Geometry.swift`: van camerabeeld en diepte naar een punt in de ruimte, en de zinnen voor afstand en richting.
- `HeadObstacleWatcher.swift`: obstakels op hoofdhoogte, te dichtbij en randen naar beneden uit de LiDAR-diepte.
- `CrosswalkDetector.swift`: zebrapaden herkennen aan de strepen op de grond.
- `StepMotion.swift`: beweging van roltreden meten.
- `LiftPanel.swift`: liftknoppen lezen en je wijsvinger volgen.
- `SpaceMap.swift`: kaart van vloer en obstakels rond je, om een omweg te zoeken.
- `SignReader.swift`: tekst op bordjes herkennen en groeperen.
- `Patrol.swift`: Navi kijkt mee en meldt trappen, zebrapaden en liften.
- `VoiceCommands.swift`: luisteren naar "Navi ..." zonder Siri.
- `Earcons.swift`: de geluiden per soort, links of rechts.
- `NaviSettings.swift` en `SettingsView.swift`: de instellingen.
- `TutorialView.swift`: de rondleiding.
- `SceneDescriber.swift`: beschrijven via Claude.
- `IncidentLog.swift`: foute meldingen.
- `Speaker.swift`: spraak. Als VoiceOver aan staat, gebruikt de app de stem en snelheid van VoiceOver.
- `Intents.swift`: Siri en Opdrachten.

Het Xcode-project wordt gemaakt met XcodeGen uit `project.yml`. In `NaviAppTests` staan automatische tests voor links en rechts, afstanden, spraakcommando's en liftknoppen. Ze draaien bij elke build; als er een mislukt, komt er geen nieuwe versie online. Het model wordt in de GitHub-build gedownload en omgezet; het staat niet in de repository.

## Plannen voor later

- Meta-bril (Ray-Ban Meta en verwanten) koppelen via de Wearables Device Access Toolkit. De bril heeft geen LiDAR, dus afstanden worden een schatting uit het beeld, en links en rechts moeten uitgaan van je hoofd in plaats van je borst.
- Een eigen toestelletje, met een ultrasone sensor zoals bij parkeersensoren. Die ziet glas wel, wat LiDAR vaak niet doet.
- Een bordje met een bepaalde tekst zoeken en de pijlen volgen ("breng me naar perron B5").
- Meer objecten: het einde van een wachtrij, een plek onthouden en ernaar terugkeren, ticket- en pinautomaten.
- Waarschuwen voor een trede of rand naar beneden recht voor je, ook zonder te zoeken.
- Bij een zebrapad waarschuwen voor voertuigen en personen. Nooit zeggen dat iets veilig is.

## Licentie

Het herkenningsmodel komt van Ultralytics (YOLOv8, getraind op Open Images V7) en valt onder de AGPL-3.0-licentie.
