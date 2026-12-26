# OpenPairings, OpenResults en Lichess

Alnasl weet niet wie tegen wie speelt, en het host de pagina van de toeschouwers niet. OpenPairings vertelt het de paringen en ontvangt wat de borden zagen; OpenResults toont de partijen aan het publiek; Lichess kan ze ook tonen. Dit hoofdstuk zegt hoe de drie verbonden zijn en wat elk krijgt.

## Waar de partijen heen gaan {#where-the-games-go}

Elke bestemming heeft zijn eigen wachtrij, zijn eigen pauze na een mislukking, zijn eigen regel op de pagina Resultaten (verbonden of niet, laatste succes, hoeveel er wachten, de laatste fout in woorden), zijn eigen schakelaar en zijn eigen "Nu versturen". Ze wachten niet op elkaar.

| Bestemming | Wat ze krijgt |
| --- | --- |
| Uitslagensite (OpenResults) | Elke wijziging: de hele partij tot nu toe, met de klok. De klok gaat ook vanzelf mee zodra ze iets nieuws zegt - een druk op de knop, een stilstand, tijd die de arbiter bijgeeft of afneemt - en terwijl ze loopt, om de zoveel seconden die bij "De klokken versturen elke" (Instellingen) staan |
| OpenPairings | Elke partij zoals ze staat: zetten, klokken, PGN, het resultaat dat het bord zag, hoeveel zetten afgeleid of geraden zijn |
| Lichess-uitzending | De PGN van elke partij van één ronde, telkens ze veranderd is |

Elke partij gaat naar de plaatsen van haar eigen toernooi: de uitslagenpagina van dat toernooi, de Lichess-ronde van dat toernooi, de OpenPairings waar ze vandaan komt. Een toernooi waarvan de sleutel geweigerd wordt, of dat nog niet gepubliceerd is, houdt niemand anders op.

Versturen gebeurt vanzelf: naar OpenPairings vanaf het moment dat een toernooi gekoppeld is, naar de uitslagensite vanaf het moment dat het een adres en een sleutel heeft (een partij die daarvoor opgenomen werd, gaat volledig weg). Lichess blijft uit tot je een ronde en een token invult. "Nu versturen" op de pagina Resultaten port enkel een bestemming aan die een pauze uitzit, en zegt altijd wat hij deed of waarom hij niets deed.

## Koppelen met OpenPairings {#linking-to-openpairings}

1. In OpenPairings: Instellingen, Live borden, maak een koppelcode, voor één toernooi of voor een groep toernooien. Ze wordt één keer getoond, als een regel tekst en als QR-code met dezelfde tekst.
2. In Alnasl: Instellingen, Koppelingen, druk op "+ Toevoegen" (hij staat al open als er nog geen koppeling is), plak de regel en druk op Toevoegen. Vanaf een telefoon: scan de QR-code met de eigen camera van de telefoon, kopieer de link die hij toont in plaats van hem te openen, en plak hem in het veld. Het kastje kan hem niet zelf scannen: een browser leent zijn camera enkel aan een pagina die via https geserveerd wordt, en het kastje doet dat niet.
3. De toernooien waar de code bij kan, verschijnen, elk met wat ermee meekwam: spelers, de rondes die gepaard zijn, het tempo van spel, en, als het toernooi gepubliceerd is, zijn uitslagenpagina en relaissleutel. Voor de uitslagensite typ je in Alnasl niets. Een toernooi dat later aan de groep wordt toegevoegd, verschijnt vanzelf.
4. De borden worden voor je in het toernooi gezet. Met één toernooi en nog niets gespeeld in het eigen toernooi van de zaal, spelen alle borden van de zaal meteen daar, met hun tafelnummer als bord; de regel onder de balk zegt het en heeft een Ongedaan maken. Bij een groep, of een partij die al bezig is, vraagt Alnasl welke tafels in welk toernooi spelen, met bereiken al ingevuld: "Tafels van 5 tot 8", waarbij tafel 5 bord 1 van het toernooi is. Eén bord kan ook op de pagina Borden in een toernooi gezet worden.

Druk op "Verbinding testen": het vraagt echt na en legt mislukkingen in woorden uit (een foute code, een ingetrokken code, niemand thuis, een toernooi dat niet gepubliceerd is).

Het adres waarmee je verbindt wordt per zaal onthouden, en pas als een account echt verbonden is. Op de gehoste server wordt een adres dat naar het eigen netwerk van de server wijst (loopback, privébereiken, link-local) geweigerd; een kastje neemt elk adres aan, want een bureaublad-OpenPairings staat op 127.0.0.1.

### Al je toernooien in één keer {#whole-account}

In plaats van een code per toernooi koppel je een heel OpenPairings-account:

1. In Alnasl: Instellingen, Koppelingen, "+ Toevoegen", **Een OpenPairings-account koppelen**. Typ het adres van je OpenPairings (of `http://127.0.0.1:4000` voor een kopie op deze computer). Het wordt onthouden; op de gehoste server staat het er al.
2. OpenPairings gaat open in een nieuw tabblad. Meld je aan als het dat vraagt, kijk welke Alnasl het vraagt, en druk op **Toestaan**. Dat tabblad staat daarna weer in Alnasl.
3. Alnasl heeft nu elk lopend toernooi dat je in OpenPairings mag bewerken, als eigenaar of medewerker - ook de toernooien die je later maakt. Meer dan 14 dagen geleden afgelopen, gearchiveerd of overgedragen: niet. De lijst toont het als *Al je toernooien op* de server, met het aantal. Een zaal speelt er één van, of één groep: bij meerdere vraagt Instellingen welke, en een toernooi dat later komt, wacht op de vraag (zie [Eén zaal, één toernooi of één groep](#one-hall)).

Eigenaars en arbiters van de zaal kunnen dit. Stoppen doe je in OpenPairings (je accountpagina, Live borden) of door het hier te verwijderen. Aan een account hangen hoogstens 8 keer Alnasl. De luisteraar voor het zaalnetwerk van een desktopkopie biedt dit niet aan: daar blijven de gewone codes werken.

### Wat de balk zegt {#statuses}

De balk noemt waar hij over gaat. "OpenPairings: verbonden" is de code die je plakte; "Uitslagensite: ..." is de uitslagenpagina van het toernooi. "Nog geen relaissleutel" betekent dat OpenPairings geen relaissleutel voor het toernooi bewaard heeft: in OpenPairings, Instellingen, Live borden, De uitslagensite. Het kastje begint vanzelf te versturen een paar seconden nadat de sleutel bewaard is. "Live" en het getal ernaast is de verbinding van deze browser met het kastje, niet met het internet.

### Een bord dat nergens speelt {#unlinked}

De regel onder de balk, de pagina Borden, de pagina Live en "Klaar voor ronde N?" zeggen allemaal "Bord 1 speelt niet in ...", met een knop om het daar te zetten. Is er een partij bezig, dan biedt de knop "deze zetten zijn bord N van ronde R" aan (de zetten blijven, onder de namen van de paring, en worden volledig verstuurd) of "opnieuw beginnen" (de partij wordt zonder resultaat gesloten en bewaard waar ze was). Een bord dat later wordt aangesloten, voegt zich vanzelf bij het enige gekoppelde toernooi, zolang dat van het kastje zelf niet gebruikt is.

### Wat naar OpenPairings teruggaat {#goes-back}

Per partij: de zetten, de klokken, de PGN en het resultaat dat het bord zag, met hoeveel zetten Alnasl afgeleid of geraden heeft. Het staat daar naast de paring, in het rood als het verschilt van het resultaat dat de arbiter invoerde. Een bord voert nooit een resultaat in. Heeft de arbiter er een ingevoerd, dan wordt de partij ermee afgesloten op de box, en dat resultaat gaat terug ([Een uitslag ingevoerd in OpenPairings](04-following-games.md#official-result)).


### De borden sturen vanuit OpenPairings en Manubrium {#live-board-control}

Met een OpenPairings die live bordbediening kent, vertelt Alnasl ook wat elk bord van het toernooi toont: de stelling, de laatste zet, de klokken, of het antwoordt, en alles waar de arbiter naar moet kijken (niet synchroon, een zet buiten de beurt of een onreglementaire zet, de klok, een verkeerde opstelling, stukken die niet gezien worden, een gewijzigde paring, geraden zetten, een versie uit het geheugen van het bord). Het stuurt dat wanneer er iets verandert, hoogstens om de twee seconden, en hoe dan ook om de dertig seconden, zodat de arbiter ziet dat het kastje leeft. De eigenaar en de bewerkers van het toernooi zien het in OpenPairings en in Manubrium, de telefoonapp, en kunnen van daaruit iets met een bord doen:

| Op de telefoon | Wat Alnasl op het kastje doet |
| --- | --- |
| De geraden zetten houden | Zoals "Laat het zoals het staat" op de partijpagina: de zetten blijven, nu als die van de arbiter |
| De geraden zetten terugnemen | Neemt ze terug, alleen als het de laatste zetten van de partij zijn |
| Het geheugen van het bord gebruiken / opzijzetten | Zoals de twee knoppen onder een versie op de partijpagina |
| De stelling instellen | Laat de partij in die stelling beginnen |
| Zetten terugnemen | Neemt één tot twintig zetten terug |
| Het bord omdraaien | Leest het bord andersom, en onthoudt dat |
| Koppelen / ontkoppelen | Zet het bord op een bord van een ronde van dat toernooi, of haalt het eraf |
| Herstarten | Start het stuurprogramma van het bord opnieuw (een bord met een geheugen wordt er opnieuw naar gevraagd) |
| Opnieuw bekijken | Zoals "Hier hersynchroniseren" op de partijpagina: het bord wordt opnieuw naast de partij gelegd |
| De partij afsluiten | Sluit de partij op het kastje met dat resultaat |

Alnasl controleert elke vraag eerst: het bord moet op dit kastje in dat toernooi spelen, en nog altijd de partij voeden die de arbiter zag; anders gebeurt er niets en zegt de telefoon waarom. Elke vraag wordt één keer uitgevoerd, ook als ze twee keer aankomt, en elke vraag staat in het logboek als "Arbiter via OpenPairings". Het kastje vraagt ze zelf op, zoals het alles opvraagt: niets maakt verbinding met het kastje.

Een bord voert nooit een resultaat in, ook zo niet. "De partij afsluiten" beëindigt de partij alleen op het kastje; wat het bord zag gaat naar OpenPairings zoals elk ander bericht, en het resultaat van het toernooi is dat van de arbiter, ingevoerd in OpenPairings (waar één tik het resultaat van het bord overneemt, als het klopt).

Een oudere OpenPairings krijgt hier gewoon niets van, en al de rest werkt zoals voordien.

### Twee codes voor één toernooi {#two-codes}

Twee codes die bij één toernooi komen, die van een groep en die van het toernooi zelf, of de code van een desktopkopie voor deze computer en voor het netwerk van de zaal, maken één toernooi in Alnasl, geen twee. De tweede code zegt "Deze code bereikt ..., dat Alnasl al heeft via ...". Is de oude code ingetrokken en een nieuwe gemaakt, druk dan onder de nieuwe op "Deze code gebruiken": het toernooi houdt zijn borden en partijen, en de oude code verdwijnt als hij niets anders meer bereikt. Hoort de nieuwe code bij een andere zaal en wordt het toernooi daar nog niet gespeeld, dan staat op dezelfde plek "Speel het ook in deze zaal": nog altijd één toernooi, nu in beide zalen (zie [Toernooien en zalen](06-accounts-and-halls.md#placements)).

### Eén zaal, één toernooi of één groep {#one-hall}

Een zaal speelt één toernooi, of één groep toernooien - de Open en de min-twaalfjarigen van één groep in OpenPairings - en nooit twee die niets met elkaar te maken hebben. Een ander evenement krijgt een eigen zaal (zie [Zalen](06-accounts-and-halls.md#halls)). Het eigen toernooi van de zaal, waar borden wachten, telt niet mee.

Wat één groep is, kan Alnasl alleen aan de code zien: alles wat een toernooicode of een groepscode bereikt, is één groep. Twee codes zijn twee groepen, ook voor een Open en zijn min-twaalfjarigen: gebruik daarvoor de code van de groep. Een account zegt niet welke van zijn toernooien bij elkaar horen, dus kies je zelf.

- **Er komt iets anders aan.** Een code voor een ander toernooi, of een toernooi meer op een account, terwijl de zaal iets speelt: er verandert niets. Instellingen, Toernooien vraagt "Deze zaal speelt X. Vervangen door Y?", en elke andere pagina meldt dat er iets wacht. **Nu niet** laat het opzijgezet.
- **Een account met meerdere toernooien.** Er komt niets op de borden: vink aan wat de zaal speelt, meer dan één alleen als ze bij één evenement horen. Een toernooi dat het account later krijgt, wacht op de vraag en komt niet vanzelf op de borden. Een toernooi dat later bij een groep komt, hoort bij de groep, zoals altijd.
- **Vervangen.** De borden van de zaal gaan naar het nieuwe toernooi, elke tafel naar het bord waar ze daar voor staat. Een bord met een partij bezig vraagt eerst: ofwel zijn de zetten de partij van het nieuwe toernooi op die tafel, ofwel wordt de partij zonder uitslag afgesloten, bewaard zoals ze was, en begint het bord opnieuw. Het oude toernooi wordt in deze zaal opzijgezet: partijen, PGN en opnames blijven, wat nog verstuurd moest worden, gaat nog, en OpenPairings wordt er nog naar gevraagd.
- **Terugschakelen.** Instellingen, Toernooien toont wat hier opzijgezet is, met waarom, een link naar de partijen, en **Hier spelen** (of *in plaats van* wat de zaal nu speelt). Een reeks tafels die het had, komt mee terug.
- **Een andere zaal.** Een toernooi toevoegen aan een zaal die iets anders speelt, stelt dezelfde vraag, over die zaal.

Bij de update naar 0.26: een zaal die twee toernooien speelde die niets met elkaar te maken hadden, houdt het toernooi waar de borden op staan (de meeste borden op een partij, dan de meeste borden) en zet de andere opzij, gemeld in Instellingen en in het logboek. Een zaal met een partij bezig in een toernooi dat zou wijken, blijft tot de volgende start zoals ze is.

### Een desktopkopie van OpenPairings {#desktop}

Met een desktopkopie van OpenPairings op dezelfde computer begint de code met `http://127.0.0.1` en werkt alles zonder internet. Zo'n code werkt niet vanaf een kastje elders in de zaal: de desktopkopie antwoordt enkel op zijn eigen computer.

### Zonder OpenPairings {#without-openpairings}

Alnasl werkt toch. Typ de uitslagenpagina in bij Instellingen, Uitslagen en Lichess (het adres van de uitslagensite, het toernooi en de relaissleutel), en zeg wie op elk bord speelt op de pagina van het bord ("Spelers") of wijs een PGN toe die het zegt. Alnasl leest geen paringen van de uitslagensite.

## De uitslagensite {#results-site}

OpenResults is waar de toeschouwers de partijen volgen. Om te zien wat zij zien: op de pagina Live opent "Open de uitslagensite" de live borden van de ronde in een nieuw tabblad, toont "Delen" een QR-code van de livepagina van het toernooi om in de zaal omhoog te houden, en heeft elke tegel een link "Livepagina" naar haar bord. De pagina van een bord heeft "Deze partij op de uitslagensite". Een toernooi dat niet op een uitslagensite staat, heeft geen link en zegt dat.

> [!NOTE] De openbare pagina loopt misschien met opzet achter
> De uitslagensite kan live borden achterhouden met een vertraging die haar beheerder instelt, dus een zet van een minuut geleden staat er misschien nog niet. Dat is geen fout, en er ontbreekt niets.

### Met vertraging publiceren {#broadcast-delay}

Tegen valsspelen kan een toernooi enkele minuten later gepubliceerd worden. Open in Alnasl bij Instellingen, Toernooien het toernooi en kies de "Uitzendvertraging". Elk toernooi heeft zijn eigen vertraging, en dat is de enige plaats waar je ze instelt.

Ze houdt tegen wat Alnasl naar de uitslagensite en naar Lichess stuurt, en ook de PGN-feed waarvan het adres eronder staat. De schermen van Alnasl en OpenPairings blijven live, dus kijk op de openbare pagina om te zien of het werkt.

Zet je ze midden in een partij aan, dan wordt er niets teruggenomen: zetten die online staan blijven staan, de pagina staat stil, en volgt daarna op de afstand die je koos. De klokken op de pagina zijn die van de zet die er staat, dus ze lopen evenveel achter.

Heeft de uitslagensite zelf ook een vertraging, dan telt de langste van de twee: 15 minuten hier en 15 daar is 15. Dat vraagt een OpenResults nieuwer dan 0.67.1; een oudere telt ze op, zet er daar dus een van de twee uit.

Een partij wordt enkel getoond voor een bord van een gepubliceerde ronde. Toont de uitslagensite niets, zie dan [Opnemen, herhalen en problemen oplossen](07-recording-and-troubleshooting.md).

Een bord wordt bij de uitslagensite aangemeld zodra het aan een partij gekoppeld is, nog voor de eerste zet, als een partij die nog niet begonnen is. De live-pagina's tonen de borden die de zaal meldt, dus toeschouwers zien de borden van de zaal en niet elk bord van de ronde.

## Uitzenden op Lichess {#lichess}

Twee manieren, en ze kunnen naast elkaar draaien. In beide gevallen maak je eerst een uitzending op Lichess (lichess.org/broadcast/new) en een ronde erin.

### Push: Alnasl stuurt de partijen naar Lichess {#lichess-push}

1. Laat op Lichess de bron van de ronde leeg: de partijen worden gepusht. Kopieer de link naar de ronde.
2. Maak op Lichess een persoonlijk toegangstoken (lichess.org/account/oauth/token) met het recht om studies en uitzendingen aan te maken en bij te werken. Het wordt één keer getoond: kopieer het.
3. In Alnasl, Instellingen, Uitslagen en Lichess, "Lichess-uitzending": plak de link en het token, zeg welke ronde van het toernooi het is, vink "De partijen versturen" aan (elk toernooi heeft zijn eigen vinkje), Bewaren. "Testen" vraagt Lichess of het token en de ronde kloppen, en zegt in woorden wat niet klopt.
4. Vanaf dan gaat elke zet, correctie en uitslag binnen een paar seconden naar Lichess, met de klokken. De pagina Resultaten toont Lichess als een bestemming op zich.

Waar Alnasl draait, is internet nodig. Een nieuwe ronde op Lichess is een nieuw rondenummer: pas het aan bij Instellingen, Uitslagen en Lichess, als de ronde verandert.

### Pull: Lichess haalt de partijen op bij de uitslagensite {#lichess-pull}

De uitslagensite serveert elke ronde als één PGN op `https://<uitslagensite>/t/<toernooi>/live/<ronde>/pgn`. Geef dat adres aan Lichess als bron van de ronde en Lichess leest het om de paar seconden. Alnasl heeft hiervoor geen Lichess-token nodig; het moet enkel de uitslagensite bereiken. Toeschouwers op Lichess zien dan wat de uitslagensite toont, vertraging inbegrepen.
