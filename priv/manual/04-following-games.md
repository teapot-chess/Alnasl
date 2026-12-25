# Following games, corrections and rounds

What to watch during a round, what the tiles are telling you, how to repair a board that went wrong, and how rounds start and finish. Keep the Live page open and most of this takes care of itself.

## The Live page {#the-round-page}

Live is the front page. It shows the hall you are in (the hall picker at the top of the rail says which): the tournaments placed in this hall, and of those only the boards of this hall and the games played here. A tournament played in two halls, boards 1-8 here and 9-16 in the annex, shows boards 1-8 here and 9-16 there. With more than one tournament here, a row of names at the top shows one alone; with one, there is no row.

A tile per board: the players, the position Alnasl is sure of, the clocks, the last move, and the state as a shape and a word. Colour never carries the meaning alone. The running clock counts down in the browser itself, from the time the box last read, on the box's own clock: a slow screen or a busy box no longer leaves it seconds behind and then racing to catch up. A box that goes quiet for longer than half a minute leaves it standing.

At the top, before any tile, stands **Needs you**: one line for every board that wants a person, the worst first, and among equals the one that has waited longest. It says what is the matter and for how long, and has the button that goes with it: open the board, check its moves, or confirm the result the board suggests (that one asks first). On a phone the line itself opens the board. When nothing needs anybody, and the round is ready, it says "No board needs you." While the round is not ready, the line next to the tournament says what it waits for instead and leads there: "3 boards have no table number: number them" opens numbering on the Boards page, anything else ("Round 2: 2 things to look at") the Boards page itself. Below it, **All**, **Needs you**, **Playing** and **Finished** choose which boards are drawn; a board that needs somebody is neither playing nor finished until it is dealt with.

**Boards now** at the top opens a pop-up with nothing but the boards, all of them, as they read at this moment, and it stays up to date while it is open. Under each are its two clocks, the running one filled in, also for a board that has no game yet. Each has its number, a word and a frame: **red** a problem (out of sync, no signal, a wrong start, a clock gone wrong), **yellow** something to check (a move that may be missing, a piece not read), **orange** moves that were reconstructed or guessed, **green** a result to confirm, **grey** finished. A board with nothing the matter has a thin plain frame. On a red board the squares where board and game differ are outlined. A board shows one frame, the first that holds in that order; reconstructed moves are still said under it. Choose a board to open its page, or close the pop-up with the button or Esc. A game with no board connected shows its own position. The boards are as large as the screen takes; with many of them they get smaller, and below a readable size the pop-up scrolls. Boards that are connected but have no table number or no game yet are in a section of their own, "Not linked to a game yet", so the pop-up is there while the hall is still being set up.

"View and share" at the top holds what changes the look of the page. "Game" and "Board as it stands" there switch what the tiles draw: the position of the game, or what every board reads right now, piece by piece, with the squares where the two differ marked. The second is for seeing at a glance which boards are set up, half set up, or somewhere else entirely. The choice is kept in this browser.

A tile has the colour of what is wrong with it, shows one line about it (the worst), and is quiet when its game runs by itself. On a phone each board is a line instead of a tile: its number, the players and their clocks.

| State | What it means |
| --- | --- |
| Waiting for start | The round is set up, nothing has been played |
| Wrong start position | Before the first move a piece is missing, extra or on the wrong square. The tile draws the board as it reads and names what is wrong. A setup mistake (see [A starting position set up wrong](#wrong-start)) stays red with the clock running too, and without a clock |
| Live | The game is being followed |
| Settling | A hand is over the board, or a move is half made. Nothing to do |
| Reconstructed | Moves were not seen one by one and were worked out from the position |
| Out of sync | The board does not match the game and nothing is being sent for it |
| No signal | The board does not answer. Check cable and power. The game is kept |
| Clock wrong way | The clock disagrees with the moves in a way turning it round does not explain |
| Clock not answering | The clock was there and went quiet: unplugged, switched off or its battery. The tile is red; the moves are still followed. After ten seconds of silence the clock stands at the last time it sent instead of counting down on, and a move made meanwhile gets no clock time in the PGN |
| Finished | A result has been set |

A banner across the top means the results site cannot be reached. Play goes on and nothing is lost; the Results page says how much is waiting and why.

### Tiles or a list {#live-views}

"Boards" and "List" under "View and share" switch between the tiles and a list with one row per board: the board number, the players, the last move, the clocks and the state. The list is the one for a hall of forty boards. The choice is kept in this browser; a browser that has chosen nothing gets the list from 24 boards on. The board number in the list opens the board's page, as a tile does.

"Share" beside a tournament shows the QR code of its live page on the results site, to hold up in the hall; press Close (or Share again) to put it away.

A tile is the way to the board's own page. Under it, for those who may enter results (a viewer has no such menu): "Enter the result", with the three results and "No result", and "New game"; once the game is over the menu says "Next game".

Only boards that exist here get a tile: a board of this hall seated on that board number, or a board that already has a stored game. Pairings without either are counted in one line under the heading ("26 pairings without a board here"). A tournament with no board here and no game at all is not drawn, and neither is one placed only in another hall; one line at the bottom says how many there are ("14 more tournaments are not on the boards here") and leads to Setup, Tournaments. That goes for a hall with a single tournament too: OpenPairings pairs the whole tournament, and a hall with eight of its boards shows those eight, not the forty that only look live. A hall that has no pairings yet says so, and what to do about it. A tournament you open by its own address is always shown, counted the same way as above.

## Which half of the clock is White's {#clock-sides}

The clock can stand either way round: Alnasl works it out. Before the first move, with the pieces in the starting position, the side that is started is White's. During the game, two presses in a row that leave the wrong player's time running, over a board that matches the game, mean the clock stands the other way round: from then on its times are read the other way, the moves since have their times swapped, and the log says so. A move missed by the board cannot pass for this, because the board then does not match the game.

A clock also says whose side is running, and it can say it wrong: some name the waiting side all game. The times settle it: the one that goes down is the one that runs, and the one that gains the increment at a press is the side that just moved. Until the times have said so, what the clock names is only a guess. Alnasl notices at the first press at the latest, and such a clock adds no presses and no "Move missing?".

Once a board's clock has shown which half is White's, the board remembers it, through a restart of the box, a new game and a link to another board of the round. A board whose clock has not said yet is guessed from the rest of the hall: when the boards that have said all stand the same way, or alternate from table to table (odd tables one way, even the other), the new one is taken to stand the same. That needs at least two boards. The board's own clock always has the last word, and a board that goes against the rest of the hall gets one line in the Log, so the arbiter can look at that table.

If the times still go to the wrong players, **Turn the clock round** under the board on its page reads the clock the other way from then on. The moves since the clock was last decided have their times swapped, and the board remembers the choice.

A clock that has not reported its times yet (a DGT 3000 on a cable chain sends two zeros for a moment after it is switched on) shows "-:--", not 0:00.

### A move still being decided {#provisional-move}

A player who sets a piece down, takes it back and plays something else before pressing the clock has played the second move, not the first. While the mover's own clock is still running, the last move stays the mover's to change: putting the piece back, or moving it on to another square, replaces it without a warning, a move out of turn or a guessed move. The results site shows the move that stood for those seconds and then the one played, as with any takeback. Once the clock is pressed the move stands. Without a clock nothing changes: a move stands once it has stood still.

### The end of a game, and the pieces put away {#clearing-up}

A move the clock was pressed for is never changed by what the pieces do afterwards. Only you can change it, on the board's page. A move nobody pressed for yet can be taken back by putting the board back; one the clock was pressed for is taken back with the clock: put the board back as it was and press the clock back too, as a real takeback in a game does. A move that was read on the wrong square is still put right, but only once the clock has been pressed for the moves that show it.

A game can end before anybody presses the clock: a mate, a stalemate, a move and a handshake. One move nobody pressed for, by the side whose clock is running, counts once it has stood for three seconds. What that side does after it (another piece moved, pawns back to their starting squares, kings to the centre) is the board being cleared: nothing more is added to the game, and the board's page says "The board is being cleared". A move that had not stood for three seconds when the clearing began was the first piece put away, and comes off again. After a mate or a stalemate nothing is a move. The kings in the centre are still read as the result the players signal. If the game is in fact still going on, put the position back, or add the move by hand.

### A game gone over after it ended {#gone-over}

Players who go over their game after it ended take the pieces back and try other moves, without pressing the clock. When the board goes back before moves the clock was pressed for, and nobody presses it, Alnasl takes it for that: the moves stay as they were pressed for, nothing the board shows from then on is added, and the board's page asks once "The board no longer follows the game - did it end?", with **The game ended here** beside it. Set the result at the foot of the page. If the game is in fact still going on, put the position back and press the clock: the game is followed again from there.

### A result entered in OpenPairings {#official-result}

Once the arbiter enters the result of a pairing in OpenPairings, the game of that pairing is closed with it on the box: the board is no longer read for it, so a game gone over or pieces put away change nothing, and the board's warnings about it stop. The page shows the result from OpenPairings instead of the board's own idea of it, and it cannot be changed on the box. A forfeit closes the game as it stands, without moves of its own; a postponed game is not closed. Only that pairing's result does it: a result on another board or in another round, or for a pairing changed under the game, does not. If the result came in while moves were still being made, the log says so, in orange: check that it is the right board. A PGN attached to the game afterwards brings its moves, not its result; the page says so when the two differ. Take the result away in OpenPairings and the game is open again as it was; nothing is added until a move is pressed for.

## A game the clock starts {#clock-starts}

Pressing the clock starts the game from whatever stands on the board, not only from the starting position. When the clock is started (or pressed) over a game without a move, on a board that shows something else, Alnasl gives itself two seconds to see a first move it understands, then:

1. if the board's memory carries this game on to exactly the position on the board, the moves are taken from it (see [Moves from the board's own memory](#board-memory));
2. otherwise the game starts over from the position on the board, with the side whose clock runs to move. For a game already under way a half of the clock does not say whose it is (the clock may stand on either side of the board), so this is the half as Alnasl reads it: the log line gives the FEN it made, and "Set position" on the board's page puts the side to move right if it guessed wrong. Castling is allowed where king and rook stand on their home squares; correct the position on the board's page if one of them has moved and come back.

The log says which it was. A board that cannot be read as a position (a king missing) is left as it is.

A starting position set up wrong is never one of these: see the next section.

## A starting position set up wrong {#wrong-start}

A king and queen swapped, a bishop and a knight swapped, a pawn left out, a spare queen on the board, a colour set up on the wrong ranks: the pieces stand where a game starts, nothing looks like a game in progress, and a few are wrong. Alnasl never starts a game from such a board by itself, whatever the clock does. Precisely, it is a setup mistake when the game starts from the normal starting position and:

- every piece on ranks 3 to 6 is one too many of its kind (a pawn on e4 with all eight pawns there is 1.e4, not a mistake);
- at most 8 pieces are missing and at most 2 are extra;
- it is not simply the whole board turned round, which Alnasl turns back by itself.

The board then says "Wrong start position" on Live and on its own page, in red, and names what is wrong, such as a king and queen swapped on d8 and e8. It stays so with the clock running, and with "Play without a clock" on. Put the pieces right and the game begins there and then: the first move starts it. Whatever the clock did meanwhile is forgotten: presses while the pieces were being fixed are not moves, and which half of the clock is White's is decided as usual, by the half that runs over the starting position. A first move played over the mistake anyway is followed as a move from the normal starting position, never as a new start. A board that is also turned round says so, and names the squares as if it were turned back.

A piece lifted off the starting position is a first move in the air as often as a pawn left out, so a board with only a piece or two missing turns red only after it has stood that way for a few seconds.

If the position is meant (an odds game, say), the arbiter presses "Start from this position" on the board's page. The question says what is unusual about it. The game then starts from it with White to move, and the half of the clock that runs from then on is White's; for anything else, use "Set position" with a FEN. A start chosen by the arbiter is kept, and the page calls it the position this game starts from, not the starting position.

Before 0.26.2 a clock started over such a board made it the game's start, saved with the game, and the board said "Ready" from then on. A game like that which has no moves and is not finished goes back to the normal starting position by itself when its board links, and the results site, OpenPairings and the PGN file are told. Nothing recorded which starts the arbiter had chosen before 0.26.2, except the log: a "Set position" for that round and board with that same position keeps it. A game with moves is never touched.

## A piece missing from the start {#missing-from-start}

Sometimes a piece stands on its starting square and the board does not detect it, or nobody set it up and nobody noticed. When one or two pieces are missing from their own starting squares and nothing else is wrong (no king among them, nothing swapped, extra or misplaced), the board still says "Wrong start position" until the first move, as above, and nothing is saved as a new start. Once the first move is made, Alnasl assumes the missing pieces stand on their squares, follows and sends the game as if they did, and shows an orange warning on the board's page, on the Live tile, in the "Ready for round N?" checks and in the debug log: "b2 pawn not detected; assumed to be there".

- The piece appears on its own square: it was there all along. No move, and the warning goes.
- It appears on a square it can go to, when it is that side's turn (the b2 pawn on b3 or b4): that was its move. The game goes on and the warning goes.
- A move that is only possible with its square empty, such as the c1 bishop to a3 over an assumed b2 pawn: Alnasl stops there, adds nothing, and the alarm says which move needs which square empty. The arbiter decides.
- A capture on its square is followed, but the move is marked orange for checking. A piece arriving on that square reads exactly like a move to an empty square, and the mark says so, unless a pawn took diagonally, which it can only do onto something.
- It never appears: the warning stays, also after the game, until the arbiter answers.

The arbiter answers on the board's page, after a question:

- **Piece not detected**: it stood there. Alnasl keeps assuming it, the warning stops being orange, and the note stays.
- **Played without this piece (odds)**: the game started without it. Its start becomes the starting position without that piece, and the moves are kept if every one of them is legal from there; the results site, OpenPairings and the PGN file get the new start. If a move is not legal without the piece, nothing changes and the page says which move.

"Start from this position" before the first move remains the way to start an odds game on purpose.

## A ghost piece {#ghost-piece}

Some boards, old ones mostly, now and then read a piece on a square where nothing stands. When that piece cannot be there, because its side would have more pawns than it began with, say, Alnasl leaves the square out and follows the game without it. The board's page, the Live tile and the phone show "Ghost pawn on g3, check this board" for as long as the board reads it.

- The ghost goes away: the square is read again and the warning goes.
- A real piece lands on the square: it is read as itself. A piece of the very same kind looks no different from the ghost, so that move is taken when the clock is pressed or when the answer is played.
- Three ghosts at once are not followed: that board needs somebody.

A piece too many that *could* be there is another matter: a captured pawn set back on the board, a second queen while a pawn is missing. Alnasl does not guess. The board goes out of sync after some seconds and the alarm names the piece and the square. Take the piece off, or, if there is none, lift the pieces around it and set them down again.

## Playing without a clock {#no-clock}

When a board of the round has no clock, Live says so ("2 boards have no clock") with a switch, "Play without a clock", for the tournament. With it on, a board without a clock starts its game at the round's start time from OpenPairings, or at once when OpenPairings gives no time for the round; its tile then says "Playing without a clock". A board set up with another position than the starting one starts from it, as a clock would have started it - except a starting position set up wrong (see [above](#wrong-start)), which stays red until it is put right. Press the switch again to wait for clocks instead.

The round's start time is read on the hall's own clock, in the hall's time zone (see Settings of the hall, in Accounts and halls), so a hosted Alnasl that keeps UTC still starts the game at the hour the pairing program meant.

## A board's page {#a-board}

The position is large on the left. Beside it, first, whatever needs you, each with its buttons; then three tabs, **Moves**, **Fix** (the repair tools) and **Game** (a new game, the names, the games played here); and at the foot **Finish game** with the three results, each asking before it is taken. The top of the page says the board's state, and "Next board needing you" goes straight to the worst of the others. The Left and Right arrow keys, the buttons under the board, or a tap on a move step back through the game; Home is the start, End or "Live" is the game as it is played. Moves that arrive while you look back are added to the list and do not move the board.

On a phone the problem comes first, then the board across the screen, and a bar at the bottom with **Moves**, **Fix** and **Result**.

When board and game have parted ways, the board on the page is what is certain, with the squares that differ outlined; "Show what the board reads" puts what the board reads beside it. One case is named: the board stands in the starting position while the game already has moves. That is nearly always a new game set up on a board still linked to the old one; start a new game with "New game on this board" under **Game**, or put the position back if the pieces were knocked over.

Castling and en passant take two pieces. While only the first has been moved the page says which one is still to come ("Castling: the rook on h1 is still to move"); the move is added when it has. After a minute without it the board counts as out of sync.

A board linked to a new round while the last round's final position still stands on it waits for the starting position. The last game is not taken for the new one.

### Lifted and put back {#lifted}

A piece picked up during a game and returned to its own square, with no move made with it, is written in the move list under the move it came at, in blue: the time, the piece and its square, how many seconds it was off the board, the move number and whose move it was. The same piece lifted more than once at the same move is one line, with how many times, from when to when, and the longest; the Log lists each one. Only people who may arbitrate in the hall see it. The lines belong to the game and survive a restart.

It counts from the moment the clock runs or the first move is made, until the game has a result; pieces adjusted while setting up are not listed. Neither is anything off the board for less than a third of a second, nor anything while more than three squares have been emptied at once, which is somebody tidying up. A move taken back is a takeback, not a touch.

The board reports what it saw and nothing about why: an adjustment ("j'adoube"), a change of mind and a sleeve look the same. A piece touched but not lifted is not seen at all. Whether a touch-move rule applies is for the arbiter to decide, with what was seen in the hall.

## Names on a box without OpenPairings {#names}

A box without OpenPairings plays its boards in the box's own tournament, so nothing there fills in the players. Type them on the board's page: open the board (click it on Live or on Boards), and in the panel "This game", under "Players", fill in "White" and "Black" and press "Save the names". Only an arbiter or the owner sees the panel. On a box without accounts everybody does, whatever the "Show advanced features" switch says. The game then carries those names everywhere it goes: the results site, Lichess and the PGN.

The other way is to attach a PGN to the board: its White and Black tags give the names.

In a tournament linked to OpenPairings the names form is not there. The names come from the pairing.

## Moves Alnasl worked out {#reconstructed}

When Alnasl did not see every move, it works them out from the position, so that the board keeps up. Each such move is marked in the list:

- **Reconstructed** (orange, a diamond): only one line of moves fits.
- **Guessed** (red, a question mark): several fitted and Alnasl took one.

The tile and the Boards list count them. Tap a guessed move, or "Check them" on the board's page, and Alnasl asks which move it was, one question at a time, each option on a small board, the likeliest first. Above the options, one board shows the position before the move with an arrow for each option: numbered as in the list, each in its own colour, the likeliest solid and the others dashed. Tap an arrow or an option to answer. "Keep it as it stands" is one tap. When no other line fits, it says so and offers to keep the moves, take them back, or go to the board where you play the right ones.

The results site and Lichess get these moves like any other, without the mark. A correction replaces the game there. The count of reconstructed and guessed moves travels with the game to OpenPairings, so the arbiter there can see how much of a game was read and how much was worked out.

## Moves from the board's own memory {#board-memory}

An electronic board writes down every move it feels, whether anybody is listening or not. When a board comes back (plugged in again, switched on again, or seen for the first time) Alnasl reads that memory and holds it up against the game it has for the board.

- **Alnasl waits for it.** When a board that can hand over its memory comes back and the game has run ahead, Alnasl does not guess the moves in between at once: it waits for the memory, up to 25 seconds, and plays the missed moves in from it. Nothing is marked guessed and nobody is asked anything. Only a memory that does not come in time, or cannot be used, leaves Alnasl to work the moves out from the board, as described above.
- **The memory confirms a guess.** If moves were guessed anyway and the memory then agrees with them, they lose the mark "guessed" and the log says how many were confirmed. A memory that matches the game with nothing to confirm is noted quietly in the log.
- **The memory carries the game on.** The moves Alnasl missed while the board was away are added, each marked **from its memory**, with the clock times the board wrote down. They are sent like any other move, and the log says how many came back. A memory read twice adds nothing the second time.
- **The memory says something else.** It went another way, the pieces were set up again since, or it has two games that both fit. Alnasl changes nothing. The board's tile says "The board remembers it differently", and the board's page shows the board's version with the moves it would put in. **Use the board's version** plays them in from where the two part and sends the game again in full; **Keep the game as it is** sets the board's version aside for good.
- **The memory makes no sense of this game.** Nothing happens.

Alnasl never writes to a board's memory and never clears it. A board that was switched off in the middle of a game may still have only half of what was played: what it never felt, it cannot remember.

## Alarms that say what they saw {#alarms}

Some alarms name what the board shows:

- "Black moved (Nc6), but it is White's turn" and "A move that is not legal: white bishop c1-g5": somebody moved out of turn, or made a move the rules do not allow. Alnasl adds nothing to the game for it and invents no moves to make it fit. Put the piece back and the alarm is gone.
- "A move is missing before this" takes you to where moves are typed, for when the board missed a move.
- A clock the wrong way round is not an alarm: Alnasl reads it the other way (see [Which half of the clock is White's](#clock-sides)). "Clock not answering" is: the clock went quiet. Check its cable to the board and its battery; the alarm goes when it answers again. The moves are still followed.
- "White knight not seen on f3" is a warning, not an alarm: a piece left its square (parked beside the board, or the sensor lost it) and the game went on, so Alnasl takes it to be standing there still. It goes away when the piece is seen there again, moves, or is taken. If the piece was in fact captured, correct the moves on the board's page.
- "White bishop on e4 reads as a knight" is a warning, not an alarm: the board hears a piece as another piece of the same colour, usually because it stands close to another one. Alnasl keeps the piece the game has and follows the moves as usual. Only a move that piece could not make raises an alarm. The warning goes away when the board reads the piece right again; straightening the piece often does it.
- "queen assumed" beside a promotion means the pawn was left on the last square, or the new piece was gone before the board could read it. Alnasl takes a queen and marks the move. If the piece later moves like a rook, bishop or knight, the promotion is rewritten to that piece. If nothing ever shows what it was, check the scoresheet and correct it on the board's page.
- "read as d3" beside a move means the board read that move one square off (a piece set down between two squares) and a later move showed where it really went - or somebody straightened the piece, which the board can read as a move of its own; with a clock, a press that belongs to no move gives that away. Alnasl has put it right and says so above the moves; "Check it" has the move as it was read.

## Repairing a board {#repairing}

On the board's page.

- **The board is right - resync from here.** Searches deeper and longer for the moves that were missed, and says which it added. If several lines fit, one is taken and marked as a guess for you to check. Moves you have just taken back with Undo are not put back by it.
- **Play the moves on the board.** Tap a piece, then the square it goes to; only legal moves are taken, and a pawn reaching the last rank asks which piece it becomes. "Add moves at the end" puts each move in "Moves to add, in order"; "Change move n" (once a move number is given under "Undo or change a move") puts it in "Should be". Nothing changes in the game until you press the button under the board, or the form's own button. "One move back" takes off the last move you put on.
- **Type the moves** from the scoresheet, like `Nf3 Nc6 Bb5`. Typing and tapping fill the same field, so you can mix them.
- **Undo last move** and **Change a move.** The spectators' copy is corrected too. When somebody else has changed the game since the page was drawn, Undo takes nothing back and says so.
- **The game ended here.** Pick a move in the list (a tap, or the arrow keys) and the button appears under the board. Every move after it comes off, after a question that says how many, and the game is sent again to the results site and the pairing program; the result is next, at the foot of the page. "Put them back" undoes it, as long as the game has not changed since. It works on a finished game too, and on one no board is reading.
- **Start from a position**, for a resumed game, or when nothing else helps.
- **Pause sending.** The board is followed but nothing goes out until you resume.

In simple mode the repair tools are the everyday ones: resync, play or type the moves, undo or change a move, turn the board. **Start from a position** and **Pause sending** (and stopping a simulated game) appear with "Show advanced features".

Everything you do here is written in the Log with the time.

> [!TIP] Blitz and bullet
> Setup, Advanced, has "Bullet / fast play" for games of a few minutes or less: a move has to stand for a shorter time, and a board put back is not read as a takeback. Alnasl works out up to two moves it did not see; beyond that the board goes "Out of sync" and "Resync from here" searches deeper.

## Finishing a game {#finishing}

Set the result on every board, or confirm the suggestion: at the foot of the board's page, under its tile on the Live page, or on the line "Needs you" has for it. There are three results, or "No result" (under **Game** on the board's page) for a game that was abandoned.

### Another game on the same board {#new-game}

"New game on this board". The game before it is kept and listed with its PGN. One game of a board goes to the results site, Lichess and OpenPairings:

- Where a pairing names the board and its game has **no result** (abandoned, a false start, "No result"), the new game is that one: it replaces the old game on all three, and the old one stays in Alnasl.
- Where the game **has a result**, the new game is an extra one that stays in Alnasl, so a finished game is never overwritten. "It replaces the game of the pairing" is there for when you mean it. A game that stays in Alnasl says so on its tile, on its page and on the Results page, with "Send this one instead".
- On a board no pairing names, setting up the pieces again starts the next game by itself. Setup, This box (This server), can make that always, or never.

A game that was not captured at all: Games page, read the scoresheet's moves, and "Attach" it to its board.

## Deleting a game {#deleting-a-game}

"Delete this game" at the end of "This game" on a board's page is the hall's owner's. It removes the game's moves, its PGN file and what was still waiting to be sent for it; the board is then empty again for the pairing. What was already sent to the results site or the pairing program stays there. A game that a connected board is reading cannot be deleted: disconnect the board on the Boards page first. Every deletion is written in the Log with who played and how far the game got.

## Rounds {#rounds}


With OpenPairings, a round starts by itself a few seconds after the arbiter pairs it there: that tournament's boards show the new round with names, ratings and colours. The boards of the other tournaments are not touched. Until it does, the Live page says "Waiting for OpenPairings to pair round N - the boards switch by themselves when it does." and shows no "Start round N" button: there is nothing to press. The button comes back when the tournament is told not to start rounds by itself (Setup, Tournaments, open the tournament), and for a tournament that has no OpenPairings. If OpenPairings is already on another round than the boards (a game is under way, so the boards stay put), the page says which round it is on and offers "Follow round N" instead.

Without OpenPairings, "Start round N" moves the tournament's boards on to the next round. While a game of the round is still on, the button is folded behind "Round N is still playing": open that to reach it. Moving the boards on mid-round is then a step taken on purpose, not the first button there is. With one round so far there is no row of round buttons either.

### When a pairing changes {#pairing-changed}

If the arbiter changes a pairing in OpenPairings after the round began:

- A board where nothing was played simply takes the new pairing.
- A game that has moves is kept as it is, and its tile says "Pairing changed". Open the board and choose: **These moves are that game** when the players are the ones in the new pairing (a colour switch, a corrected name), or **Set it aside, begin again** when the game on the board is nobody's any more. It is kept in Alnasl with its PGN, and the board begins again.
- Several at once: Live shows one bar, "Pairing changed in OpenPairings", above the boards. It lists every table concerned with its old and new players, and **Accept all new pairings** does "These moves are that game" for all of them, after asking. A board whose game is no longer in the pairing at all is listed but left alone, for its own page. Only an arbiter has the button.
- A game that only got another board number moves there by itself.

## Team events {#team-events}

A team event reads as matches on the Live page: "Match 3: Team A - Team B", the match's boards under it in board order, each tile naming the team of each player and its place in the match. Beside the match is its score as the boards saw it finish. Only that: the score that counts is the one the arbiter enters in OpenPairings.

"Keep each match together" (on by default) counts a tournament's tables match by match, so a match sits side by side and numbering by touching goes match by match. The PGN of a team game carries WhiteTeam and BlackTeam, and Round as round and board ("3.6").
