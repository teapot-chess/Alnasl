# OpenPairings, OpenResults and Lichess

Alnasl does not know who plays whom, and it does not host the spectators' page. OpenPairings tells it the pairings and receives what the boards saw; OpenResults shows the games to the public; Lichess can show them too. This chapter is how the three are connected, and what each one gets.

## Where the games go {#where-the-games-go}

Each destination has its own queue, its own pause after a failure, its own line on the Results page (connected or not, last success, how many wait, the last error in words), its own switch and its own "Send now". They do not wait for each other.

| Destination | What it gets |
| --- | --- |
| Results site (OpenResults) | Every change: the whole game so far, with the clock. The clock also goes by itself whenever it says something new - a press, a stop, time added or taken by the arbiter - and while it runs, every "Send the clocks every" seconds (Setup) |
| OpenPairings | Each game as it stands: moves, clocks, PGN, the result the board saw, how many moves were reconstructed or guessed |
| Lichess broadcast | The PGN of each game of one round, whenever it changed |

Each game goes to the places of its own tournament: that tournament's results page, that tournament's Lichess round, the OpenPairings it came from. A tournament whose key is refused, or which is not published yet, holds up nobody else's.

Sending is automatic: to OpenPairings from the moment a tournament is linked, to the results site from the moment it has an address and a key (a game recorded before that goes out in full). Lichess stays off until you fill in a round and a token. "Send now" on the Results page only nudges a destination that is waiting out a pause, and always says what it did or why it did nothing.

## Linking to OpenPairings {#linking-to-openpairings}

1. In OpenPairings: Settings, Live boards, make a connect code, for one tournament or for a group of tournaments. It is shown once, as a line of text and as a QR code holding the same text.
2. In Alnasl: Setup, Connections, press "+ Add" (it is open already when there is no connection yet), paste the line and press Add. From a phone: scan the QR code with the phone's own camera, copy the link it shows instead of opening it, and paste it in the field. Alnasl cannot scan it itself: a browser only lends its camera to a page served over https, and the box is not.
3. The tournaments the code reaches appear, each with what came with it: players, the rounds that are paired, the rate of play, and, when the tournament is published, its results page and relay key. Nothing is typed in Alnasl for the results site. A tournament added to the group later appears by itself.
4. The boards are put in the tournament for you. With one tournament and nothing played yet in the hall's own tournament, every board of the hall plays there at once, its table number being its board; the line under the bar says so and has an Undo. With a group, or a game already under way, Alnasl asks which tables play in which, with ranges filled in: "Tables from 5 to 8", table 5 being the tournament's board 1. One board can also be put in a tournament on the Boards page.

Press "Test connection": it really asks, and explains failures in words (a wrong code, a withdrawn one, nobody home, a tournament that is not published).

The address you connect to is remembered per hall, and only once an account really connected. On the hosted server, an address that points at the server's own network (loopback, private ranges, link-local) is refused; a box takes any address, because a desktop copy of OpenPairings is at 127.0.0.1.

### All your tournaments at once {#whole-account}

Instead of a code per tournament, connect a whole OpenPairings account:

1. In Alnasl: Setup, Connections, "+ Add", **Connect an OpenPairings account**. Type the address of your OpenPairings (or `http://127.0.0.1:4000` for a copy on this computer). It is remembered; on the hosted server it is filled in already.
2. OpenPairings opens in a new tab. Sign in if it asks, check which Alnasl is asking, and press **Allow**. That tab is then back in Alnasl.
3. Alnasl now has every current tournament you may edit in OpenPairings, as owner or collaborator - including the ones you make later. Finished more than 14 days ago, archived or handed off: left out. The list shows it as *All your tournaments on* the host, with the count. A hall plays one of them, or one group: with several, Setup asks which, and one made later waits to be asked (see [One hall, one tournament or one group](#one-hall)).

Owners and arbiters of the hall can do this. To stop it, withdraw it in OpenPairings (your account page, Live boards) or remove it here. One account holds at most 8 copies of Alnasl. A desktop copy's hall-network listener does not offer this: there the single codes still do the job.

### What the bar says {#statuses}

The bar names what it is about. "OpenPairings: connected" is the code you pasted; "Results site: ..." is the tournament's results page. "No relay key yet" means OpenPairings has not saved a relay key for the tournament: in OpenPairings, Settings, Live boards, The results site. Alnasl starts sending by itself a few seconds after the key is saved. "Live" and the number beside it is this browser's connection to the box, not to the internet.

### A board that plays nowhere {#unlinked}

The line under the bar, the Boards page, the Live page and "Ready for round N?" all say "Board 1 is not playing in ...", with a button to put it there. If a game is under way on it, the button offers "these moves are board N of round R" (the moves stay, under the pairing's names, and are sent in full) or "start fresh" (the game is closed without a result and kept where it was). A board connected later joins the only linked tournament by itself, as long as the box's own has not been used.

### What goes back to OpenPairings {#goes-back}

Per game: the moves, the clocks, the PGN, and the result the board saw, with how many moves Alnasl reconstructed or guessed. It is shown beside the pairing there, in red when it differs from the result the arbiter entered. A board never enters a result. Once the arbiter has entered one, the game is closed with it on the box, and that result is what goes back ([A result entered in OpenPairings](04-following-games.md#official-result)).


### Steering the boards from OpenPairings and Manubrium {#live-board-control}

With an OpenPairings that knows live board control, Alnasl also tells it what every board of the tournament shows: the position, the last move, the clocks, whether it answers, and anything the arbiter should look at (out of sync, a move out of turn or illegal, the clock, a wrong set-up, pieces not seen, a pairing that changed, guessed moves, a draft from the board's memory). It sends that when something changes, at most every two seconds, and every thirty seconds anyway, so the arbiter sees the box is alive. The owner and editors of the tournament see it in OpenPairings and in Manubrium, the phone app, and can act on a board from there:

| On the phone | What Alnasl does on the box |
| --- | --- |
| Keep the guessed moves | As "Keep it as it stands" on the game page: the moves stay, now as the arbiter's |
| Take the guessed moves back | Takes them back, only when they are the last moves of the game |
| Use / set aside the board's memory | As the two buttons under a draft on the game page |
| Set the position | Starts the game from that position |
| Take moves back | Takes back one to twenty moves |
| Turn the board round | Reads the board the other way up, and remembers it |
| Link / unlink | Puts the board on a board of a round of that tournament, or takes it off |
| Restart | Starts the board's driver again (a board with a memory is asked for it again) |
| Look again | As "Resync from here" on the game page: the board is held up against the game afresh |
| Finish the game | Closes the game on the box with that result |

Alnasl checks each request first: the board must play in that tournament on this box, and must still feed the game the arbiter saw; otherwise nothing happens and the phone says why. Each request is carried out once, even if it arrives twice, and every one is in the log as "Arbiter via OpenPairings". The box asks for them itself, as it asks for everything: nothing connects to the box.

A board never enters a result, not even this way. "Finish the game" ends the game on the box only; what the board saw goes to OpenPairings like any other report, and the tournament's result is the arbiter's, entered in OpenPairings (where one tap takes the board's result, if it is right).

An older OpenPairings simply gets none of this, and everything else works as before.

### Two codes for one tournament {#two-codes}

Two codes that reach one tournament, a group's and the tournament's own, or a desktop copy's code for this computer and for the hall's network, make one tournament in Alnasl, not two. The second code says "This code reaches ..., which Alnasl already has through ...". When the old code was withdrawn and a new one made, press "Use this code" under the new one: the tournament keeps its boards and games, and the old code goes when it reaches nothing else. When the new code is another hall's and the tournament is not played there yet, the same place offers "Also play it in this hall": still one tournament, now in both halls (see [Tournaments and halls](06-accounts-and-halls.md#placements)).

### One hall, one tournament or one group {#one-hall}

A hall plays one tournament, or one group of tournaments - the Open and the under-twelves of one OpenPairings group - and never two that have nothing to do with each other. A separate event gets a hall of its own (see [Halls](06-accounts-and-halls.md#halls)). The hall's own tournament, where idle boards wait, is not counted.

What is one group, Alnasl can only tell from the code: everything a tournament code or a group code reaches is one group. Two codes are two groups, even for an Open and its under-twelves: use the group's code for those. An account says nothing of which of its tournaments belong together, so you choose.

- **Something else arrives.** A code for another tournament, or one more tournament on an account, while the hall plays something: nothing changes. Setup, Tournaments asks "This hall is playing X. Replace it with Y?", and every other page has a line that something waits. **Not now** leaves it set aside.
- **An account with several tournaments.** Nothing is put on the boards: tick what the hall plays, more than one only when they are one event. A tournament the account gets later waits to be asked, it does not walk onto the boards. One added to a group later joins the group, as it always did.
- **Replace it.** The hall's boards move to the new tournament, each table to the board it stands for there. A board with a game under way asks first: either the moves are the new tournament's game on that table, or the game is closed without a result, kept as it was, and the board begins again. The old tournament is set aside in this hall: its games, PGN and recordings stay, what waited to be sent still goes, and OpenPairings is still asked about it.
- **Switching back.** Setup, Tournaments lists what is set aside here, with why, a link to its games, and **Play it here** (or *instead of* what the hall plays now). A range of tables it had comes back with it.
- **Another hall.** Adding a tournament to a hall that plays something else asks the same question, about that hall.

Updating to 0.26: a hall that played two unrelated tournaments keeps the one its boards are on (most boards on a game, then most boards) and sets the others aside, said in Setup and in the log. A hall with a game under way in one that would go is left alone until the next start.

### A desktop copy of OpenPairings {#desktop}

With a desktop copy of OpenPairings on the same computer, the code begins with `http://127.0.0.1` and everything works with no internet at all. Such a code does not work from a box elsewhere in the hall: the desktop copy answers only on its own computer.

### Without OpenPairings {#without-openpairings}

Alnasl still works. Type the results page in on Setup, Results and Lichess (the results site's address, the tournament and the relay key), and say who plays on each board's page ("Players") or attach a PGN that says it. Alnasl does not read pairings from the results site.

## The results site {#results-site}

OpenResults is where spectators follow the games. To see what they see: on the Live page, "Open the results site" opens the live boards of the round in a new tab, "Share" shows a QR code of the tournament's live page to hold up in the hall, and each tile has a "Live page" link to its board. A board's page has "This game on the results site". A tournament that is not on a results site has no link, and says so.

> [!NOTE] The public page may be behind on purpose
> The results site can hold live boards back by a delay that its admin sets, so a move made a minute ago may not be there yet. That is not a fault, and nothing is missing.

### Publishing with a delay {#broadcast-delay}

Against cheating, a tournament can be published some minutes behind. In Alnasl, Setup, Tournaments, open the tournament and choose its "Broadcast delay". Each tournament has its own, and that is the only place where it is set.

It holds back what Alnasl sends to the results site and to Lichess, and the PGN feed whose address stands under it. The screens of Alnasl and OpenPairings stay live, so look at the public page to see it work.

Switched on in the middle of a game, it takes nothing back: moves that are online stay there, the page stands still, and then follows at the distance you chose. The clocks on the page are those of the move it shows, so they run behind as well.

If the results site has a delay of its own, the longer of the two counts: 15 minutes here and 15 there are 15. That takes an OpenResults newer than 0.67.1; an older one adds them up, so there switch one of the two off.

A game is only shown for a board of a published round. If the results site shows nothing, see [Recording, replay and troubleshooting](07-recording-and-troubleshooting.md).

A board is announced to the results site as soon as it is linked to a game, before the first move, as a game not started yet. The live pages list the boards the hall reports, so spectators see the hall's boards and not every board of the round.

## Broadcasting on Lichess {#lichess}

Two ways, and they can run side by side. Either way, first make a broadcast on Lichess (lichess.org/broadcast/new) and a round in it.

### Push: Alnasl sends the games to Lichess {#lichess-push}

1. On Lichess, leave the round's source empty: the games will be pushed. Copy the link to the round.
2. On Lichess, make a personal access token (lichess.org/account/oauth/token) with the permission to create and update studies and broadcasts. It is shown once: copy it.
3. In Alnasl, Setup, Results and Lichess, "Lichess broadcast": paste the link and the token, say which round of the tournament it is, tick "Send the games" (each tournament has its own tick), Save. "Test" asks Lichess whether the token and the round are right, and says in words what is not.
4. From then on every move, correction and result goes to Lichess within a couple of seconds, with the clocks. The Results page shows Lichess as a destination of its own.

It needs internet where Alnasl runs. A new round on Lichess is a new round id: change it in Setup, Results and Lichess, when the round changes.

### Pull: Lichess fetches the games from the results site {#lichess-pull}

The results site serves each round as one PGN at `https://<results site>/t/<tournament>/live/<round>/pgn`. Give that address to Lichess as the round's source and Lichess reads it every few seconds. Alnasl needs no Lichess token for this; it only has to reach the results site. Spectators on Lichess then see what the results site shows, including its delay.
