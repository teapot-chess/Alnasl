# Borden en poorten

Alles om de borden herkend te krijgen: aansluiten, meerdere borden op één kabel, en twaalf identieke borden uit elkaar houden. Het gebeurt allemaal op de pagina Borden.

## Wat de pagina Borden toont {#the-boards-page}

De pagina opent op de ronde: **Klaar voor ronde N: 8 van 12**, dan **Nog te regelen**, één regel per bevinding, het ergste eerst, met de knop die erbij hoort ("Nummer geven", "Bord kiezen", "Toon welk bord", "Bord openen"); twee of meer borden zonder tafelnummer zijn samen één regel met hun aantal en de nummerknoppen erop, en zo'n bord staat er niet nog eens bij als bord dat nergens aan gekoppeld is; daarna de borden die klaar zijn, elk op één regel, met "Wijzigen"; een druk op **Klaar** (het pijltje) klapt die lijst dicht of weer open. **De zaal opzetten** ernaast (eronder op een telefoon) heeft het nummeren, "Welk bord is dit?", twee borden verwisselen en de etiketten.

Daaronder staat de tabel met alle borden, altijd open. Ze heeft één rij per bord, één regel hoog: zijn naam, zijn live plaatje, zijn toestand met de klok ernaast (beide tijden, de lopende donker; "Geen klok gemeld" als er nog geen klok iets gezegd heeft), het signaal, de controle van de beginstelling, zijn tafelnummer, zijn bord van de ronde en de knoppen. **Details** onder de naam opent wat alleen wie de zaal inricht nodig heeft: driver en poort, serienummer en firmware, de tellers, Hernoemen en Verwijderen. Een bord dat niet aangesloten is, houdt zijn rij en zegt "Geen signaal" en waarom. Op een telefoon is elke rij een kaart.

De pagina wacht niet op een bord dat bezig is, bijvoorbeeld een bord dat vlak na een herstart zijn geheugen laat teruglezen. Zo'n bord wordt getoond zoals het zich het laatst meldde, en de rij werkt zichzelf bij zodra het antwoordt. Dat geldt ook voor de andere pagina's die borden tonen.

## Een bord toevoegen {#adding-a-board}

Borden, "Een bord toevoegen": kies de poort waarop het bord hangt en druk op Toevoegen. Elektronische borden, in hun RS232- en USB-C-uitvoering, komen allebei neer op een seriële stroom, dus één stuurprogramma volstaat. Een elektronisch bord op usb is een poort als `COM3` op Windows, `/dev/ttyUSB0` of `/dev/ttyACM0` op Linux, `/dev/cu.usbserial-...` of `/dev/cu.usbmodem...` op een Mac. Op Linux moet de gebruiker die Alnasl draait in de groep `dialout` zitten; de geïnstalleerde dienst is zo ingesteld. Een Mac toont elke adapter twee keer, als `tty.` en `cu.`; Alnasl biedt alleen de `cu.` aan.

> [!WARNING] Eén programma per poort
> Een poort kan maar door één programma tegelijk gelezen worden. Sluit de eigen software van de bordenmaker voor je het bord hier toevoegt, anders krijgt het kastje geen antwoord.

De usb-adapter van een RS232-bord heeft op een Mac of Windows-pc soms het stuurprogramma van de maker nodig voor hij verschijnt (FTDI werkt zoals het is; Prolific, CH340 en CP210x misschien niet).

Borden aan een brug (Arkab op een andere computer in de zaal) voeg je op dezelfde manier toe: kies onder "Een bord toevoegen" de soort "Op een brug (Arkab)". Het paneel toont dan de bruggen van deze zaal - verbonden of niet, de seriële poorten die elke brug ziet en de borden die ze meldt - met een knop Lezen naast een poort die nog niet gelezen wordt. Het is het paneel van het tabblad Bruggen, met dezelfde regels: alleen de eigenaar van de zaal kan Lezen of Vergeten, anderen zien de toestand. Is er nog geen brug, dan staat er een link naar het tabblad Bruggen om er een toe te voegen. Zie [Bruggen](03-bridges.md).

Een simulatorbord staat in dezelfde lijst (in eenvoudige modus laat "Een bord toevoegen" het soort Simulator weg; "Geavanceerde functies tonen" brengt het terug). Het speelt zelf een partij en dient om te oefenen: voeg er een toe en de pagina Live heeft iets om te tonen.

## Meerdere borden op één kabel {#loop}

Elektronische borden kunnen aan elkaar geschakeld worden op één seriële kabel, zoals in de eigen software van de bordenmaker. Voor het kastje is dat één poort. Borden, "Een bord toevoegen": kies de poort en druk op Toevoegen. Het kastje vraagt de poort wie erop zit, dat duurt een paar seconden, en elk bord dat antwoordt krijgt een eigen rij. Je hoeft niets te typen of te kiezen: één bord wordt als één bord gelezen, twee of meer als een lus. Een lus telt tot twaalf borden.

Een bord dat later in de keten wordt gestoken, krijgt binnen een tiental seconden vanzelf zijn rij, en het Logboek zegt het. Een bord dat uit de keten gehaald wordt, houdt zijn rij, die "Geen signaal" zegt en waarom; het is terug als het bord terug is. Zegt een bord midden in de keten "Geen signaal" en de andere niet, dan is zijn kabel in de keten eruit, of heeft het geen stroom. De borden ervoor blijven gewoon werken.

De oudere borden zeggen hun serienummer op een lus en worden erop herkend, zoals elk bord. De nieuwere (firmware 4) doen dat niet: zo'n bord wordt herkend aan het nummer waarop het op de lus antwoordt (onder Details), krijgt een label "geen serienummer" en houdt zijn tafelnummer. Eén opmerking boven de tabel zegt wat eraan te doen: steek het één keer in een eigen poort en het kastje kent vanaf dan zijn serienummer, ook op een lus.

Als een poort toegevoegd is toen er één bord op zat, en er nu meer op zitten, zegt de rij "Meer dan één bord antwoordt op deze poort: het is een lus". Druk op "Als lus lezen": elk bord krijgt een eigen rij.

> [!NOTE] Wat op echte borden gecontroleerd is
> Het vinden van de borden, wie ze zijn en wat erop staat, met twee borden op één kabel. Nog niet gezien op een echte lus: een zet terwijl hij gespeeld wordt, een klok, en meer dan twee borden. Het kastje leest ook om de paar seconden het hele bord, dus op een lus kan een zet te laat komen, maar niet fout zijn.

## Een bord hernoemen en verwijderen {#removing-a-board}

"Hernoemen" onder de naam van een bord verandert hoe de pagina's het noemen; verder verandert er niets. "Verwijderen" aan het eind van zijn rij haalt het bord van de lijst en stopt met lezen. Zijn partijen blijven, en zijn opnames ook (ze staan op de pagina Opnames als "verwijderd bord N", en alleen de eigenaar van de zaal waarin het bord stond, of een beheerder, kan ze openen). Wordt er op het bord een partij gespeeld, dan vraagt Verwijderen eerst en zegt dat erbij.

Een bord dat van een brug komt, wordt ook aan de brug doorgegeven, die het niet meer meldt; zonder dat was het een ogenblik later terug. Is de brug niet verbonden, dan is het bord hier weg maar meldt de brug het opnieuw zodra ze dat wel is: laat de brug het bord vergeten op haar eigen pagina om dat te stoppen. Het bord terugzetten is de poort opnieuw toevoegen, op de brug of hier.

## Welk bord is welk {#which-board-is-which}


Twaalf borden lijken op elkaar, en twaalf kabels ook. Het kastje houdt drie dingen uit elkaar.

- **Welk bord het is.** Een elektronisch bord vertelt het kastje zijn serienummer (het staat ook op een etiket onder het bord). Daaraan kent het kastje het, niet aan de usb-poort. Haal het los, steek het elders in, herstart het kastje: het is nog altijd hetzelfde bord en houdt zijn nummer. Komt het terug op een andere poort - een andere usb-hub, een andere adapter (een kapotte vervangen), of een andere bridge in dezelfde zaal - voeg het dan op die poort toe, of laat de bridge het melden: het kastje herkent het serienummer en haalt zijn oude rij terug, met zijn naam, tafelnummer, bord van de ronde, partij, instelling "omgedraaid" en geschiedenis. Er komt geen tweede rij bij, of het bord al een nummer had of niet. Steek je het zo snel om dat de oude poort het nog niet gemerkt heeft (dat duurt een paar seconden), dan worden de twee rijen één zodra dat wel zo is; tot dan staat het bord als twee keer gezien. Midden in een partij kan dat gerust: de partij loopt verder in dezelfde rij. Een bord in een andere zaal is van die zaal: het wordt daar nooit vanzelf heen verhuisd. Een bord dat het kastje nooit gezien heeft, krijgt de markering "Nieuw bord" en vraagt om een nummer.
- **Zijn tafelnummer.** De sticker op het bord: "dit is tafel 7". Je stelt het één keer in voor de zaal en het blijft. "Etiketten" op de pagina Borden drukt een vel stickers af met het tafelnummer en het serienummer.
- **Zijn bord van de ronde.** Normaal hetzelfde nummer als de tafel. Voor één ronde kun je iets anders zeggen in de kolom "Bord van ronde N" ("tafel 7 speelt vandaag bord 3"), twee borden omwisselen, of alles terugzetten. Als de volgende ronde begint, vertrekt ze vanaf de indeling van deze ronde: wat je verzet of omgewisseld hebt, gaat mee, en je kunt het weer aanpassen zoals daarvoor. Alleen wat nog zin heeft gaat mee: een verzetting naar een bord dat de loting van de nieuwe ronde niet heeft, of vanaf een tafel die niet meer bij het toernooi hoort, vervalt (het Logboek zegt het) en dat bord volgt weer zijn tafelnummer. Een bord dat naar een ander toernooi gaat, neemt zijn oude indeling niet mee. "Alles terug naar de tafelnummers" brengt elk bord terug naar zijn tafelnummer. Op de pagina Live is het bordnummer het grote; "tafel 7 · serienummer 06310" is de kleine letter.

### Het bord van de ronde wijzigen tijdens het spelen {#relink-mid-game}

De keuzelijsten in de kolommen "Tafel" en "Bord van ronde N" blijven open terwijl de pagina rondom bijwerkt, en met een zaal vol borden is dat een paar keer per seconde; wat een ander toestel intussen veranderde, zie je zodra je de lijst loslaat. Een bordnummer dat een andere tafel al speelt, wordt eerst gevraagd: kies je het, dan neemt het die partij pas van de andere tafel weg als je dat bevestigt.

Een bord dat gekoppeld wordt aan een partij zonder zetten terwijl de stukken midden in een partij staan, begint niet zomaar een nieuwe partij vanaf de stand op het bord. Alnasl leest eerst zijn eigen opname van dat bord terug (de opnamebestanden, zie [Opnames en herhalen](#recordings)): vanaf de laatste keer dat de beginstelling erop stond, opnieuw afgespeeld. Eindigt dat precies waar de stukken nu staan, dan is de partij weer heel, elke zet gemarkeerd als "uit de opname van het kastje" (zonder kloktijd; voor 0.26.3 stond er "uit PGN", die niemand had toegevoegd), en ze wordt volledig verstuurd, ter vervanging van wat de uitslagensite had. Zo niet, dan verandert er niets en begint de partij zoals vroeger vanaf het bord. Een bord dat pas een zet of twee na het begin wordt ingeplugd, wordt zoals altijd vanzelf bijgewerkt.

Hetzelfde wordt geprobeerd, telkens één keer, wanneer een bord niet synchroon blijft zonder dat iets op het bord het verklaart, bijvoorbeeld omdat zijn partij gestart werd vanuit een stand die het bord allang voorbij was. De opname gaat voor op de opgeslagen zetten; opgeslagen zetten die dezelfde zetten op dezelfde plaats zijn, houden hun kloktijden. Het Logboek zegt hoeveel zetten terugkwamen, of waarom de opname de partij niet kon herstellen (niets opgenomen, geen beginstelling, of ze eindigt niet waar het bord staat).

### De tafelnummers geven {#giving-numbers}

Drie manieren, onder "De zaal opzetten" op de pagina Borden:

- **Borden nummeren door ze aan te raken.** Druk op de knop, dan op Start, til dan een stuk op het bord van tafel 1, dan op dat van tafel 2, enzovoort. Elk bord krijgt het volgende nummer op het moment dat het het stuk voelt weggaan. Ongedaan maken neemt het laatste terug, Overslaan laat een nummer weg, Stop beëindigt het.
- **Borden in volgorde nummeren.** Eén klik: alle borden, in de volgorde waarin ze aangesloten zijn. Handig wanneer je de borden in de volgorde van de tafels aangesloten hebt.
- **Met de hand.** "Nummer geven" of "Wijzigen" bij een bord opent zijn rij; typ het nummer in de kolom "Tafel".

"Toon mij" op een rij is geen van de drie: het helpt je dat bord in de zaal te vinden, en geeft geen nummer.

De lijst houdt haar volgorde terwijl je nummert: een bord schuift niet op of neer omdat het een nummer kreeg, dus de volgende rij die je aantikt is het bord dat je bedoelt. Een tafelnummer staat op één bord, en een bord van de ronde wordt door één bord gespeeld: neemt het nummer dat je geeft er een af van een ander bord, dan zegt de pagina welk bord wat kwijt is. Een bord van de ronde dat al door een ander bord gespeeld wordt, wordt niet meteen afgenomen: de pagina vraagt het eerst ("Bord 3 wordt al gespeeld op ..."), en pas "Bord 3 hierheen verplaatsen" verplaatst het - zo neemt een lijst die je met de pijltjestoetsen doorloopt onderweg niets mee. En blijkt een bord dat je nummerde een bord dat het kastje al kende aan zijn serienummer (omgestoken op een andere poort), dan houdt het kastje het nummer waaronder het dat bord kende, en zegt het logboek welk nummer verdween.

### Welk bord is dit? {#which-board-is-this}

Druk op "Welk bord is dit?" op de pagina Borden en til een stuk op het bord dat je bedoelt: zijn rij licht een paar seconden op. Omgekeerd zegt "Toon mij" op een rij naar welk serienummer je moet zoeken, en of het bord dat je dan aanraakt het juiste is. Het kastje kan een bord niet laten piepen of knipperen; een aanraking is het signaal.

Een bord dat niet antwoordt, voelt ook geen aanraking. "Toon welk bord" (of "Toon mij" op zijn rij) zegt dan waar je moet zoeken: zijn tafel en serienummer of nummer op de lus, de partij waar het bij staat, de brug of de poort die het leest en of die brug verbonden is, en wanneer er voor het laatst iets van gehoord is.

## Nummeren met je telefoon {#phone-numbering}

Met een telefoon in je hand langs de tafels lopen is makkelijker dan heen en weer naar het kastje.

1. Instellingen, Toegang, "Toegang vanaf andere machines": laat andere machines in de zaal de site openen, en start Alnasl opnieuw. Doe het voor de zaal volloopt. De pincode van het kastje staat daar ook.
2. Open op het kastje Instellingen, Toegang: "Open deze site op je telefoon" toont het adres en een QR-code: het adres op het eigen netwerk van de zaal, het adres dat een telefoon op de wifi van de zaal bereikt. De andere adressen van de computer (een tweede netwerkkaart, Tailscale) zitten eronder opgevouwen; die van Docker, WSL en virtuele machines staan er niet bij, want geen telefoon bereikt ze. Richt de camera van de telefoon erop en geef de pincode van het kastje. (Op een kastje met accounts meldt de code je aan; zie [Accounts, zalen en rollen](06-accounts-and-halls.md).)
3. Op de telefoon: Borden, "Borden nummeren door ze aan te raken", Start. Het volgende tafelnummer vult het scherm. Loop naar die tafel en til een willekeurig stuk op; de telefoon laat het nummer en het serienummer van het bord oplichten, trilt (alleen Android) en piept eenmaal zodra "Geluid uit" aangetikt is tot "Geluid aan". Een telefoon wil per bezoek één tik voor hij geluid maakt, en een iPhone op stil speelt niets af.
4. Ongedaan maken, Overslaan en Stop staan onderaan het scherm. Valt het netwerk van de telefoon tussen twee tafels weg, dan gaat er niets verloren: de ronde wordt op het kastje bewaard.

Doe dit voor de ronde, met de stukken opgesteld en niemand aan de borden. De ronde stopt vanzelf als elk bord een nummer heeft, of na een kwartier zonder aanraking.

### Met Manubrium, de telefoonapp {#manubrium}

Manubrium kan het zaalwerk zelf doen in plaats van deze site in een browser te tonen. Laat andere machines toe (stap 1 hierboven), kies dan in Manubrium "Verbinden met het zaalkastje", scan de QR-code van stap 2 en typ de pincode. In de code zit nooit de pincode; op een kastje met accounts meldt de code je aan, eenmaal, binnen vijf minuten. Vandaar: de borden, nummeren door ze aan te raken, "Welk bord is dit?", koppelen, de ronde, en de herstelgereedschappen van de pagina van een bord. De eigen zaken van het kastje (pincode, netwerk, updates, tracker) blijven hier, in de browser.

> [!WARNING] De pincode is de deur
> Iedereen op het netwerk van de zaal die het adres en de pincode heeft, kan je borden hernummeren. Houd de pincode van de projector en uit de groepschat.

### De pincode van het kastje {#the-pin}

Er is altijd een pincode. Alnasl maakt er een bij de eerste start, zes willekeurige cijfers, en Instellingen, Toegang, "Toegang vanaf andere machines" toont hem op het kastje zelf. Daar kun je er zelf een intypen en op "De PIN bewaren" drukken, of op "Nieuwe willekeurige PIN". Een pincode heeft 6 tot 64 tekens: cijfers, letters, leestekens en spaties binnenin mogen allemaal, maar geen spatie aan het begin of het eind en niets onzichtbaars. Zonder pincode kan niet.

Een nieuwe pincode stuurt elke andere browser terug naar de pincodepagina: hun open pagina's sluiten, en elk moet de nieuwe geven. Alleen de browser van het kastje zelf ziet of verandert de pincode; een telefoon die hem gaf, kan de site gebruiken, maar de pincode niet teruglezen.

Een update van Alnasl 0.17 of ouder maakt een nieuwe pincode. De oude werd alleen als hash bewaard, en die kan Instellingen niet tonen. Daarom wordt hij vervangen, en Instellingen zegt dat één keer en toont de nieuwe op het kastje.

Gokken wordt afgeremd: vanaf de vijfde foute pincode moet een adres wachten, eerst vijf seconden en bij elke volgende mislukking dubbel zo lang (hoogstens een kwartier), ook als de volgende poging juist is, en het hele kastje neemt hoogstens veertig foute pincodes per minuut aan. Staat die grens aan, dan krijgt een apparaat dat nog niet is mislukt toch twee eigen pogingen, zodat wie de juiste pincode heeft niet buitengesloten wordt door het gokken van een ander. De pincode die opnieuw gevraagd wordt voor een update vanaf een andere machine, gaat door dezelfde telling: het is geen tweede plek om te gokken.

De browser van het kastje zelf heeft de pincode nooit nodig, zolang je de site opent als `localhost` (of `127.0.0.1`, of de eigen naam van de computer). Onder elke andere naam wordt de pincode gevraagd, ook op het kastje zelf: zo blijft een webpagina van elders, open in een browser op dezelfde computer, buiten.

## De controle van de beginstelling {#start-position}

De kolom "Beginstelling" vergelijkt wat op het bord staat met de beginstelling en zegt in woorden wat anders is ("zwarte dame en zwarte koning staan omgewisseld (d8, e8)"): het eerste verschil in zicht, de rest achter "...en nog N", zodat een bord midden in een partij zijn rij één regel hoog houdt. Met een klok controleert ze of de klok antwoordt. Hoe de klok staat maakt niet uit: wat eerst loopt boven de beginstelling is de helft van wit, en een klok die tijdens de partij omgedraaid wordt, verraadt zich door zijn drukken (zie [Welke helft van de klok van wit is](04-following-games.md#clock-sides)). Er is niets in te stellen.

"Klaar voor ronde N?" brengt dit per bord samen. Het zegt "Klaar", of somt op wat er mis is, bord per bord. De pagina Borden opent op het toernooi waarin je borden spelen; de lijst Toernooi bovenaan toont een ander.

## Tafels die in geen enkel toernooi spelen {#unlinked-tables}

Een bord dat in geen gekoppeld toernooi speelt, blijft nooit stil: de regel onder de balk, de pagina Borden, de pagina Live en "Klaar voor ronde N?" zeggen allemaal "Bord 1 speelt niet in ...", met een knop om het daar te zetten. Hoe toernooien en tafels samengaan, staat in [OpenPairings, OpenResults en Lichess](05-openpairings-and-openresults.md).
