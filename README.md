# NaviApp

Een iPhone-app die blinde en slechtziende mensen naar een object begeleidt: een deur, een zitplaats of een vuilbak. De app herkent het object met de camera, bepaalt met LiDAR waar het in de ruimte staat, en zegt dan hoe ver het is en of het links of rechts ligt.

De app vervangt de witte stok niet. De stok vangt obstakels op, de app helpt je enkel het doel te vinden. Gebruik ze niet om over te steken.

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

## Draagwijze

Draag de telefoon rechtop in een borsthouder, met de camera naar voren. Links en rechts gaan dan uit van de richting van je borst.

## Siri

Zeg bijvoorbeeld:

- "Zoek een deur met NaviApp"
- "NaviApp zoek een zitplaats"
- "NaviApp volgende"
- "NaviApp waar is het"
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

- `Guide.swift`: zoeken, objecten in de ruimte bijhouden, begeleiden.
- `Detector.swift`: het herkenningsmodel (Core ML via Vision).
- `Geometry.swift`: van camerabeeld en diepte naar een punt in de ruimte, en de zinnen voor afstand en richting.
- `HeadObstacleWatcher.swift`: obstakels op hoofdhoogte uit de LiDAR-diepte, met piepsignaal.
- `Speaker.swift`: spraak. Als VoiceOver aan staat, gebruikt de app de stem en snelheid van VoiceOver.
- `Intents.swift`: Siri en Opdrachten.

Het Xcode-project wordt gemaakt met XcodeGen uit `project.yml`. Het model wordt in de GitHub-build gedownload en omgezet; het staat niet in de repository.

## Plannen voor later

- Meta-bril (Ray-Ban Meta en verwanten) koppelen via de Wearables Device Access Toolkit. De bril heeft geen LiDAR, dus afstanden worden een schatting uit het beeld, en links en rechts moeten uitgaan van je hoofd in plaats van je borst.
- Een eigen toestelletje, met een ultrasone sensor zoals bij parkeersensoren. Die ziet glas wel, wat LiDAR vaak niet doet.
- Meer objecten: tekst op bordjes lezen (perrons, toiletten), het einde van een wachtrij, een plek onthouden en ernaar terugkeren, liftknoppen, ticket- en pinautomaten.
- Trappen en roltrappen pas na veel testen, en voorzichtig verwoord ("mogelijk een trap").

## Licentie

Het herkenningsmodel komt van Ultralytics (YOLOv8, getraind op Open Images V7) en valt onder de AGPL-3.0-licentie.
