# Opnemen, herhalen en problemen oplossen

Alnasl schrijft alles op wat de borden zeggen, zodat een partij die in de zaal misliep aan een bureau opnieuw bekeken kan worden. Dit hoofdstuk gaat daarover, over de andere pagina's die iets bijhouden, en over wat je doet als er iets mis is.

## Opnames en herhalen {#recordings}

De pagina Opnames toont de ruwe opnames: alles wat elk bord leverde, zoals het het leverde, wat de tracker er ook van maakte. Er wordt altijd opgenomen; er is niets om aan te zetten.

Met een opname kun je:

- **Ze herhalen** via de tracker als proefrun. Er wordt niets bewaard of verstuurd. Je ziet welke zetten de tracker eruit haalt en waar hij de draad kwijtraakte.
- **Ze exporteren als testfixture**, zodat een fout in de zaal een test aan een bureau wordt. Dit is voor wie Alnasl onderhoudt; ben jij dat niet, dan kun je het negeren.
- **Ze downloaden.**
- **Ze regel per regel doorlopen** als [Volledige debug](#full-debug) aan staat: de pagina Debug, over die opname.

De pagina Opnames toont de borden van de zaal waar je naar kijkt; vink **Al mijn zalen** aan voor de andere. Ze toont vijftig bestanden per pagina, en met zoeken vind je een bord of een bestandsnaam.

## Het Logboek {#the-log}

Wat er gebeurd is, in zinnen, met filters: bord aangesloten, zetten hersteld, niet synchroon, hersteld door de arbiter, offline, terug. Alles wat je op de pagina van een bord doet, een herstel of een correctie, staat er met het tijdstip in. Het toont de regels van deze zaal (**Al mijn zalen** toont de rest), vijftig per pagina, en met het zoekvak vind je een woord erin. Opgetilde en teruggezette stukken ([Opgetild en teruggezet](04-following-games.md#lifted)) blijven weg tot je in de tweede filter **Opgetild en teruggezet** kiest, en alleen arbiters krijgen die keuze.

## Volledige debug {#full-debug}

Voor als een bord iets raars doet en "het doet iets raars" niet genoeg is. Open **Debug** in het menu en zet het daar aan; tot dan staat het uit. Dezelfde schakelaar staat op de pagina Borden, op de pagina van een bord en in **Instellingen > Geavanceerd**. Het werkt hetzelfde op een Raspberry Pi in de zaal en op het web, en er hoeft niets herstart te worden. De pagina Debug komt tot leven, en de pagina van elk bord krijgt haar [debuglog](#board-debug-log).

Kies op de pagina Debug een bord. Er hoeft geen partij op te staan: elk aangesloten bord is goed. Twee kolommen lopen mee, het nieuwste onderaan:

- **Wat het bord zegt**: "e2 is leeg.", "Op e4 staat: pion (wit).", de klok, wie het bord zegt te zijn.
- **Wat Alnasl ervan maakt**, naast de aflezing waar het uit komt: de zet en hoelang het duurde voor hij geloofd werd, een correctie, een kleur die niet aan zet was, een klok die ingedrukt werd zonder zet.

Wat misging op de lijn heeft een eigen regel: een antwoord met een fout controlegetal, een afgebroken antwoord, bytes die nergens bij horen, een bord dat niet antwoordde. De regel onder de lijst telt ze. Met een goede kabel blijven ze op nul; lopen ze op terwijl niemand het bord aanraakt, kijk dan naar de kabel, de adapter en de voeding voor je naar de software kijkt.

Naast de lijst staan twee borden: wat het bord meldt, en wat Alnasl heeft. Velden waarop ze verschillen zijn gemarkeerd. Zolang er een stuk in de lucht hangt, is dat normaal.

- De knoppen kiezen wat er in de lijst staat. **Vragen**, wat Alnasl aan het bord vraagt, staat eerst uit: op een lus zijn dat er verschillende per seconde.
- **Ruw** voegt de bytes toe, zoals ze binnenkwamen en vertrokken. Kies een regel en hij wordt uit elkaar gehaald: welke byte wat zegt.
- Klik op een regel om de borden te zien zoals ze toen stonden; Omhoog en Omlaag gaan naar de regel ervoor en erna. Klik er nog eens op om terug te gaan naar nu.
- **Pauzeren** houdt de lijst stil en telt wat er intussen binnenkomt.
- **Notitie toevoegen** schrijft een regel in de lijst en in de opname. "Pion opgetild en teruggezet" spaart achteraf veel gissen.
- **Opname bewaren** downloadt in een bestand wat dit bord zei sinds het aangesloten werd, voor een bericht aan wie Alnasl onderhoudt.
- **Terugkijken** loopt door diezelfde opname vanaf de eerste regel. Met een oudere kan het ook: **Doorlopen** op de pagina Opnames.

De pagina kijkt alleen: ze verandert nooit een partij en stuurt het bord nooit iets. Een bord op een Arkab-bridge toont wat de bridge doorgeeft; de bytes staan in de opname op de computer van de bridge zelf. Zet Volledige debug weer uit als je klaar bent. Vergeten breekt niets, maar in een volle zaal is het werk waar niemand naar kijkt.

## Het debuglog van een bord {#board-debug-log}

Voor wie live borden kent en wil zien hoe Alnasl tot iets kwam. Het komt mee met [Volledige debug](#full-debug). Vanaf dan heeft de pagina van een bord een paneel naast het bord (eronder op een smal scherm, het kleine scherm van het kastje inbegrepen) met de laatste 500 dingen die op dat bord gebeurden, nieuwste eerst, terwijl ze gebeuren:

- **Aflezingen**: elk veld dat veranderde ("pion (wit) opgetild van e2", "pion (wit) neergezet op e4"), en of de aflezing gebruikt werd.
- **Zetten**: de zet die ervan gemaakt werd en waarom: gezien, afgeleid uit de velden, geraden, verkeerd gelezen en rechtgezet, uit het geheugen van het bord, een teruggenomen zet.
- **Klok**: ingedrukt, gestart, stilgezet, uitgeschakeld.
- **Resultaten**: waarom een resultaat voorgesteld of ingesteld werd: op welke velden de koningen staan voor het resultaatgebaar, wie mat staat na welke zet, de arbiter op de pagina van het bord of in OpenPairings, en of "Mat en pat aan de uitslagensite voorstellen zonder op de arbiter te wachten" het vanzelf liet vertrekken.
- **Verbinding**: de driver, het bord dat zegt wie het is, onbeantwoorde vragen, het geheugen van het bord.
- **Verstuurd**: wat klaargezet werd, en wat de uitslagensite, OpenPairings en Lichess op elke update antwoordden.

Naast het uur zegt elke regel waar in de partij hij hoort, genummerd zoals in de PGN: "na 4.d3" is alles tussen de vierde zet van wit en het antwoord van zwart, en de regel van een zet heeft die zet zelf.

Elke regel heeft eerst de gewone zin; **Technisch detail** toont de FEN voor en na een zet, de opstelling van een aflezing en de laatste bytes die het bord stuurde. De knoppen bovenaan filteren en het zoekvak vindt een woord of een veld; maak het weer leeg en de gevonden regel blijft staan waar hij stond, met de regels eromheen terug. Kies eerst een regel als er meer gevonden zijn. **Kopiëren** zet de hele lijst op het klembord, voor een bericht aan wie Alnasl onderhoudt. De regels van het Logboek over het bord staan er ook in. De uren zijn die van de zaal (zie de tijdzone bij Instellingen van de zaal), op de pagina en in de kopie.

De regel van de zet die nu op het bord staat, is oranje gemarkeerd, en de aflezingen waaruit hij gemaakt is, eronder, krijgen een oranje streep. Regels die een zet maakten, hebben een lichte tint. Stap met Links en Rechts door de zetten (Home en End voor het begin en de partij zoals ze gespeeld wordt), of klik op een zet, en de markering gaat mee: het log scrolt, binnen zichzelf, naar de regels die die zet maakten. Omhoog en Omlaag stappen op dezelfde manier door de regels van het log, en een klik kiest er een; een regel die een zet maakte, zet die zet op het bord. Escape laat de gekozen regel los. De pagina zelf scrolt nooit voor die toetsen, en een toets die in een veld getypt wordt, blijft in dat veld. Het bord tekent de getoonde zet als een pijl van zijn veld naar zijn veld. In de kopie begint de gemarkeerde regel met `>`. Een bord dat al die tijd gehoord is en waarvan het geheugen opnieuw gelezen wordt, krijgt de regel "Het bord gaf zijn eigen geheugen opnieuw door"; dat geheugen wordt bewaard maar geen tweede keer afgespeeld, want er staat niets in dat het kastje niet zag.

Alleen wie in de zaal arbiter mag zijn ziet het; kijkers en toeschouwers nooit. De regels blijven in het geheugen, ook terwijl de instelling uit staat, dus wie het midden in een raadsel aanzet, ziet het raadsel. Een herstart vergeet ze; het Logboek en de opnames blijven.

## De pagina Resultaten {#the-outbox}

De verbindingen, eerlijk: voor de uitslagensite en voor elke andere bestemming, verbonden of niet, laatste succes, hoeveel er wacht en waarom het niet weggaat, in woorden, per toernooi. Zetten van een toernooi dat weg is, of nog geen uitslagenpagina heeft, kunnen nergens heen: de pagina zegt dat ("Er kan niets verstuurd worden") en biedt "Deze zetten weggooien" voor dat toernooi, na een bevestiging. Er wordt nooit iets uit zichzelf weggegooid. Elk heeft zijn eigen schakelaar en zijn eigen "Nu versturen". Wat wacht, wat de server weigerde en wat weggegaan is. Alles, de tellers en het getal in de omlijsting inbegrepen, gaat over de toernooien die gespeeld worden in de zaal waar je naar kijkt.

## PGN {#pgn}

Lees PGN-bestanden in of plak zetten (ze worden op geldigheid gecontroleerd). Wijs een partij die niet vastgelegd werd toe aan haar bord, na bevestiging. Alnasl zoekt elke partij eerst op in de paringen: de pagina gaat naar de ronde waartoe de partijen horen, kiest hun borden en zegt per partij wat ze vond (het bord, kleuren omgedraaid, twee borden die passen, niemand zo gepaard). **Partijen aan hun bord toewijzen** wijst ze allemaal toe, na te zeggen hoeveel borden al een partij hebben. **Zoek het bord via** kan in plaats daarvan de Round-tag van de partij volgen (`1.4` is ronde 1, bord 4), wie er ook speelt. Een partij die ze niet kon plaatsen, wijs je bord per bord toe, zoals voorheen. De kloktijden in de PGN (`[%clk]`) gaan mee: Live en de pagina van de partij tonen ze. Vergelijk een partijformulier met de vastgelegde partij en zie het eerste verschil. Exporteer een partij, of "Hele ronde als PGN" voor het bulletin, of "Alle partijen als PGN" voor het hele toernooi. De partijen in die lijst volgen de borden: de zetten tellen op zonder de pagina te herladen. Elke PGN van Alnasl bevat de Elo, titels en FIDE-nummers van de spelers wanneer het pairingprogramma ze meegaf.

## Als er iets mis is {#when-something-is-wrong}

### Een bord toont "Niet synchroon" meteen na het begin {#out-of-sync-start}

De beginstelling klopte niet, of de eerste zetten werden gedaan voor het bord gekoppeld was. Gebruik "Hier hersynchroniseren".

### De klok voor de ronde {#clock-start}

Niet meer: de klok mag op beide manieren staan, en Alnasl leidt af welke helft van wit is wanneer hij gestart wordt (zie [Welke helft van de klok van wit is](04-following-games.md#clock-sides)). Een klok die het kastje helemaal niet hoort, zegt "Geen klok gemeld" bij Borden; een die tijdens een partij zwijgt, maakt zijn tegel rood, "Klok antwoordt niet".

### Zetten komen laat {#moves-late}

Een zet wordt geloofd als de stukken even stil gestaan hebben, of zodra de volgende speler een stuk opneemt; de klokdruk van de zet zelf maakt het onmiddellijk. Rokade en promotie wachten iets langer.

### "Zet ontbreekt?" op een tegel {#move-missing}

De klok is vaker ingedrukt dan er zetten gezien zijn. Vergelijk het bord met de zettenlijst. Staan alle zetten er, dan haalt **De zetten zijn volledig** op de pagina van het bord de waarschuwing weg en telt vanaf die druk; een zet die daarna gemist wordt, valt nog altijd op.

### "Code geweigerd" bij Koppelingen in Instellingen {#code-refused}

OpenPairings aanvaardt de koppelcode niet: ze is daar ingetrokken, of het is niet de volledige regel. Alnasl is gestopt met vragen en de borden gaan door met de paringen die het heeft. Maak een nieuwe code in OpenPairings (Instellingen, Live borden), voeg ze toe, en verwijder de oude.

### "Geen antwoord" bij Koppelingen in Instellingen {#no-answer}

OpenPairings is niet bereikbaar. Er gaat niets verloren: de borden gaan door met de paringen die Alnasl heeft, de partijen worden voor OpenPairings bewaard, en Alnasl vraagt vanzelf opnieuw. Een ronde die intussen gepaard werd, start vanzelf en krijgt haar namen zodra de verbinding terug is; staan rondes ingesteld om niet vanzelf te starten, dan doe je dat met "Ronde N starten".

### Een toernooi heeft geen uitslagenpagina {#no-results-page}

Het is niet gepubliceerd vanuit OpenPairings, of daar is geen relaissleutel bewaard (Instellingen, Live borden). Instellingen, Toernooien, zegt welk van de twee. Tot dan gaan de zetten alleen naar OpenPairings; het adres en de sleutel komen vanzelf zodra ze er zijn.

### De uitslagensite toont niets {#results-site-empty}

Kijk op de pagina Resultaten: wacht er iets, en waarom? Is de ronde gepubliceerd vanuit het paringsprogramma? Een partij wordt enkel getoond voor een gepubliceerd bord.

### Een brug is "niet verbonden" {#bridge-down}

De brug kan de server niet bereiken. Er gaat niets verloren: ze blijft lezen en stuurt wat ze miste zodra de lijn terug is (zie [Bruggen](03-bridges.md)). Kijk op de pagina van de brug zelf: een rode stip bij deze server betekent dat de lijn aan haar kant onderbroken is.

### Het kastje werd per ongeluk uitgezet {#switched-off}

Zet het weer aan. Partijen, wachtrij en instellingen staan op schijf; de borden verbinden opnieuw en gaan verder. De zetten tijdens de uitval worden niet gelezen.

### "Je rol in deze zaal laat je de partijen volgen, niet wijzigen" {#role-refused}

Je bent daar kijker, of er kwam een verzoek bij de server dat de pagina je niet zou hebben aangeboden. Vraag een eigenaar van de zaal om de rol van arbiter (zie [Accounts, zalen en rollen](06-accounts-and-halls.md)).

> [!TIP] Nog altijd vast
> Open het Logboek en de pagina Opnames voor je iets drastisch doet. Ze zeggen wat de borden zeiden, en dat is meestal het hele verhaal.
