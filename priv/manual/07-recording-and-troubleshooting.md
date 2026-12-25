# Recording, replay and troubleshooting

Alnasl writes down everything the boards say, so that a game that went wrong in the hall can be looked at again at a desk. This chapter covers that, the other pages that keep a record, and what to do when something is wrong.

## Recordings and replay {#recordings}

The Recordings page lists the raw captures: everything every board delivered, as it delivered it, whatever the tracker made of it. It records all the time; there is nothing to switch on.

For a capture you can:

- **Replay it** through the tracker as a dry run. Nothing is saved or sent. It shows what moves the tracker makes of it and where it lost the thread.
- **Export it as a test fixture**, so a failure in a hall becomes a test at a desk. This is for whoever maintains Alnasl; if you are not that person, you can ignore it.
- **Download it.**
- **Step through it** with [Full debug](#full-debug) on: the Debug page over that recording, a line at a time.

The Recordings page shows the boards of the hall you are looking at; tick **All my halls** for the others. It lists fifty files a page, and a search finds a board or a file name.

## The Log {#the-log}

What happened, in sentences, with filters: board connected, moves recovered, out of sync, repaired by the arbiter, offline, back. Everything you do on a board's page, a repair or a correction, is in it with the time. It shows this hall's lines (**All my halls** shows the rest), fifty a page, and a search box finds a word in them. Pieces lifted and put back ([Lifted and put back](04-following-games.md#lifted)) are left out until you choose **Lifted and put back** in the second filter, and only arbiters are offered it.

## Full debug {#full-debug}

For when a board does something odd and "it does something odd" is not enough. Open **Debug** in the menu and turn it on there; it is off until then. The same switch is on the Boards page, on a board's own page and in **Setup > Advanced**. It works the same on a Raspberry Pi in the hall and on the web, and needs no restart. The Debug page comes to life, and each board's page gets its [debug log](#board-debug-log).

On the Debug page, pick a board. It does not need a game: any board that is connected will do. Two columns run along with it, newest at the bottom:

- **What the board says**: "e2 is empty.", "e4 has a white pawn.", the clock, who the board says it is.
- **What Alnasl makes of it**, beside the reading it came from: the move and how long it took to be believed, a correction, a side that moved out of turn, a clock pressed without a move.

What went wrong on the wire has a line of its own: an answer with a wrong checksum, an answer that was cut short, bytes that fit nowhere, a board that did not answer. The line under the list counts them. On a good cable they stay at zero; when they climb while nobody touches the board, look at the cable, the adapter and the power before you look at the software.

Beside the list stand two boards: what the board reports, and what Alnasl has. Squares on which they differ are marked. That is normal for as long as a piece is in the air.

- The chips choose what is listed. **Questions**, what Alnasl asks the board, is off to begin with: on a loop that is several a second.
- **Raw** adds the bytes, as they came in and went out. Pick a line and it is taken apart: which byte says what.
- Click a line to see the boards as they stood at that moment; Up and Down go to the line before and after. Click it again to go back to now.
- **Pause** holds the list still and counts what comes in meanwhile.
- **Add note** writes a line in the list and in the recording. "Lifted the pawn, put it back" saves a lot of guessing afterwards.
- **Save recording** downloads what this board said since it was connected, in one file, for a message to whoever maintains Alnasl.
- **Look back** goes through that same recording from its first line. The same works for an older one: **Step through** on the Recordings page.

Looking is all the page does: it never changes a game and never sends the board anything. A board on an Arkab bridge shows what the bridge passes on; its bytes are in the recording on the bridge's own computer. Turn Full debug off again when you are done. Nothing breaks if you forget, but on a full hall it is work nobody is looking at.

## The board debug log {#board-debug-log}

For whoever knows live boards and wants to see how Alnasl got where it is. It comes with [Full debug](#full-debug). From then on a board's page has a panel beside the board (below it on a narrow screen, the box's own small screen included) with the last 500 things that happened on that board, newest first, as they happen:

- **Readings**: every square that changed ("white pawn lifted from e2", "white pawn set down on e4"), and whether the reading was used at all.
- **Moves**: the move made of it and on what grounds: seen, worked out from the squares, guessed, read wrong and put right, taken from the board's memory, a takeback.
- **Clock**: pressed, started, stopped, switched off.
- **Results**: why a result was suggested or set: which squares the kings stand on for the result gesture, who is mated after which move, the arbiter on the board's page or in OpenPairings, and whether "Offer mate and stalemate to the results site without waiting for me" let it go out by itself.
- **Connection**: the driver, the board saying who it is, polls not answered, the board's memory.
- **Sent**: what was queued, and what the results site, OpenPairings and Lichess answered for each update.

Beside its time every line says where in the game it is, numbered as in the PGN: "after 4.d3" is everything between White's fourth move and Black's answer, and the line of a move has that move itself.

Every line has the plain sentence first; **Technical detail** opens the FEN before and after a move, the piece placement of a reading and the last bytes the board sent. The chips at the top filter and the search finds a word or a square; clear it again and the line it found stays where it was, with the lines around it back. Pick a line first when it found several. **Copy** puts the whole list on the clipboard for a message to whoever maintains Alnasl. The lines of the arbiter's Log about the board are in it too. The times are the hall's (see the time zone under Settings of the hall), on the page and in the copy alike.

The line of the move now on the board is marked in orange, and the readings it was made of, below it, carry an orange bar. Lines that made a move are lightly tinted. Step back through the moves with Left and Right (Home and End for the start and the game as played), or click a move, and the mark goes with it: the log scrolls, inside itself, to the lines that made that move. Up and Down step through the lines of the log the same way, and a click picks one; a line that made a move puts that move on the board. Escape lets go of the picked line. The page itself never scrolls for these keys, and a key typed into a field stays in the field. The board draws the move shown as an arrow from its square to its square. In the copy the marked line starts with `>`. A board heard all along whose memory is read again gets the line "The board handed over its own memory again"; that memory is kept but not played through a second time, because there is nothing in it the box did not see.

Only people who may arbitrate in the hall see it; viewers and spectators never do. The lines are kept in memory, also while the setting is off, so turning it on in the middle of a mystery shows the mystery. A restart forgets them; the Log and the recordings are what stays.

## The Results page {#the-outbox}

The connections, honestly: for the results site and for every other destination, connected or not, last success, how much is waiting and why it is not going, in words, tournament by tournament. Moves of a tournament that is gone, or has no results page, can go nowhere: the page says so ("Nothing can be sent") and offers "Discard these moves" for that tournament, after a confirmation. Nothing is ever discarded by itself. Each has its own switch and its own "Send now". What waits, what the server refused, and what went out. All of it, the counts and the number in the frame included, is about the tournaments played in the hall you are looking at.

## PGN {#pgn}

Read PGN files or paste moves (they are checked for legality). Attach a game that was not captured to its board, after asking. Alnasl looks each game up in the pairings first: it moves the page to the round the games belong to, chooses their boards and says what it found for each (the board, colours reversed, two boards that fit, nobody paired like that). **Attach N games to their boards** attaches them all after saying how many boards already hold a game. **Find the board by** can follow the game's own Round tag instead (`1.4` is round 1, board 4), whoever the players are. A game it could not place is attached board by board, as before. The clock times in the PGN (`[%clk]`) come along: Live and the game's page show them. Compare a scoresheet with the captured game and see the first difference. Export a game, or "Whole round as PGN" for the bulletin, or "All games as PGN" for the whole tournament. The games listed there follow the boards: moves count up without reloading the page. Every PGN Alnasl writes carries the players' Elo, titles and FIDE IDs when the pairing program gave them.

## When something is wrong {#when-something-is-wrong}

### A board shows "Out of sync" right after the start {#out-of-sync-start}

The starting position was wrong or the first moves were made before the board was linked. Use "Resync from here".

### The clock before the round {#clock-start}

Not any more: the clock may stand either way round, and Alnasl works out which half is White's when it is started (see [Which half of the clock is White's](04-following-games.md#clock-sides)). A clock the box does not hear at all says "No clock heard" on Boards; one that goes quiet during a game turns its tile red, "Clock not answering".

### Moves appear late {#moves-late}

A move is believed once the pieces have stood still for a moment, or as soon as the next player picks up a piece; the move's own clock press makes it immediate. Castling and promotion wait a little longer.

### "Move missing?" on a tile {#move-missing}

The clock was pressed more often than moves were seen. Compare the board with the move list. If every move is there, **The moves are complete** on the board's page puts the warning away and counts from that press on; a move missed after that is still noticed.

### "Code refused" under Connections in Setup {#code-refused}

OpenPairings does not accept the connect code: it was withdrawn there, or it is not the whole line. Alnasl has stopped asking, and the boards go on with the pairings it has. Make a new code in OpenPairings (Settings, Live boards), add it, and remove the old one.

### "No answer" under Connections in Setup {#no-answer}

OpenPairings cannot be reached. Nothing is lost: the boards go on with the pairings Alnasl has, the games are kept for it, and Alnasl asks again by itself. A round paired meanwhile starts by itself, and takes its names, when the connection is back; with rounds set not to start by themselves, "Start round N" does it.

### A tournament has no results page {#no-results-page}

It is not published from OpenPairings, or no relay key is saved there (Settings, Live boards). Setup, Tournaments, says which. Until then its moves go to OpenPairings only; the address and the key arrive by themselves once they are there.

### The results site shows nothing {#results-site-empty}

Look at the Results page: is anything waiting, and why? Was the round published from the pairing program? A game is only shown for a published board.

### A bridge is "not connected" {#bridge-down}

The bridge cannot reach the server. Nothing is lost: it keeps reading and sends what it missed when the line is back (see [Bridges](03-bridges.md)). Check the bridge's own page: a red dot beside this server means the line is down from its side.

### The box was switched off by accident {#switched-off}

Switch it on. Games, queue and settings are on disk; boards reconnect and carry on. The moves played while it was off are not read.

### "Your role in this hall lets you follow the games, not change them" {#role-refused}

You are a viewer there, or a request reached the server that the page would not have offered. Ask an owner of the hall for the arbiter role (see [Accounts, halls and roles](06-accounts-and-halls.md)).

> [!TIP] Still stuck
> Open the Log and the Recordings page before you do anything drastic. They say what the boards said, and that is usually the whole story.
