# Boards and ports

Everything about getting the boards recognised: plugging them in, putting several on one cable, and telling twelve identical boards apart. All of it is on the Boards page.

## What the Boards page shows {#the-boards-page}

The page opens on the round: **Ready for round N: 8 of 12**, then **To sort out**, one line per finding, the worst first, with the button that goes with it ("Give a number", "Choose a board", "Show which board", "Open board"); two or more boards without a table number are one line with their count and the numbering buttons on it, and such a board is not also listed as feeding no board; the boards that are ready follow, a line each, with "Change"; pressing **Ready** (the arrow) folds that list away or opens it again. **Setting up the hall**, beside it (under it on a phone), has the numbering, "Which board is this?", swapping two boards and the labels.

Under that is the table of every board, always open. It has one row per board, one line high: its name, its live picture, its state with the clock beside it (both times, the running one dark; "No clock heard" when none has reported), the signal, the start-position check, its table number, its board of the round and the buttons. **Details** under the name opens what only the one setting up needs: the driver and port, the serial number and firmware, the counters, Rename and Remove. A board that is not plugged in keeps its row and says "No signal" and why. On a phone every row is a card.

The page does not wait for a board that is busy, for instance one reading its memory back just after a restart. Such a board is shown as it last reported, and the row catches up by itself once it answers. This goes for the other pages that show boards too.

## Adding a board {#adding-a-board}

Boards, "Add a board": choose the port the board is plugged into and press Add. Electronic boards, in their RS232 and USB-C models, come down to a serial stream, so one driver serves both. An electronic board on USB is a port called `COM3` or similar on Windows, `/dev/ttyUSB0` or `/dev/ttyACM0` on Linux, `/dev/cu.usbserial-...` or `/dev/cu.usbmodem...` on a Mac. On Linux the user running Alnasl must be in the `dialout` group; the installed service is set up that way. A Mac lists every adapter twice, as `tty.` and `cu.`; Alnasl offers only the `cu.` one.

> [!WARNING] One program per port
> A port can be read by one program at a time. Close the board maker's own software before you add the board here, or the box will not get an answer.

The USB adapter of an RS232 board may need its maker's driver before it shows up on a Mac or Windows PC (FTDI works as it is; Prolific, CH340 and CP210x may not).

Boards on a bridge (Arkab on another computer in the hall) are added the same way: under "Add a board" choose the kind "On a bridge (Arkab)". The panel then shows this hall's bridges - connected or not, the serial ports each one sees, and the boards it reports - with a Read button beside a port that is not read yet. That is the Bridges tab's panel, with the same rules: only the hall's owner can Read or Forget, others see the state. With no bridge yet there is a link to the Bridges tab to add one. See [Bridges](03-bridges.md).

A simulator board is on the same list (in simple mode "Add a board" leaves the Simulator kind out; "Show advanced features" brings it back). It plays a game by itself and is there for practising: add one, and the Live page has something to show.

## Several boards on one cable {#loop}

Electronic boards can be chained on one serial cable, as in the board maker's own software. For the box that is one port. Boards, Add a board: choose the port and press Add. The box asks the port who is on it, which takes a few seconds, and every board that answers gets a row of its own. There is nothing to type and nothing to choose: one board is read as one board, two or more as a loop. A loop holds up to twelve boards.

A board plugged into the chain later gets its row by itself within some ten seconds, and the Log says so. A board taken off the chain keeps its row, which says "No signal" and why; it is back when the board is. If a board in the middle of the chain says "No signal" and the others do not, its cable in the chain is out, or it has no power. The boards before it go on.

The older boards say their serial number on a loop and are known by it, like any board. The newer ones (firmware 4) do not: such a board is known by the number it answers to on the loop (under Details), carries a "no serial" tag, and keeps its table number. One note above the table says what to do about it: plug it into a port of its own once and the box knows its serial number from then on, on a loop too.

If a port was added while one board was on it, and several are on it now, the row says "More than one board answers on this port: it is a loop". Press "Read it as a loop": each board gets its own row.

> [!NOTE] What has been checked on real boards
> Finding the boards, who they are, and what stands on each, with two boards on one cable. Not yet seen on a real loop: a move as it is played, a clock, and more than two boards. The box reads the whole board every few seconds as well, so on a loop a move can be late but not wrong.

## Renaming and removing a board {#removing-a-board}

"Rename" under a board's name changes what the pages call it; nothing else about it changes. "Remove" at the end of its row takes the board off the list and stops reading it. Its games stay, as do its recordings (they are listed on the Recordings page as "removed board N", and only the owner of the hall the board was in, or an admin, can open them). If a game is being played on the board, Remove asks first and says so.

A board that comes from a bridge is also told to the bridge, which stops reporting it; without that it would be back a moment later. If the bridge is not connected, the board is removed here but the bridge will report it again when it is: forget the board on the bridge's own page to stop that. Putting the board back is adding the port again, on the bridge or here.

## Which board is which {#which-board-is-which}


Twelve boards look alike, and so do twelve cables. The box keeps three things apart.

- **Which board it is.** An electronic board tells the box its serial number (it is also on a label under the board). That is what the box knows it by, not the USB port. Unplug it, plug it in elsewhere, restart the box: it is still the same board and keeps its number. If it comes back on another port - another USB hub, another adapter (a broken one replaced), or another bridge of the same hall - add it on that port, or let the bridge report it: the box recognises the serial and brings its old row back, with its name, table number, board of the round, game, turned-round setting and history. No second row is made, whether the board had a number yet or not. Replugged so fast that the old port has not noticed yet (that takes a few seconds), the two rows become one the moment it does; until then the board is listed as seen twice. Mid-game that is safe: the game carries on in the same row. A board in another hall is that hall's: it is never moved there by itself. A board the box has never seen is marked "New board" and asks for a number.
- **Its table number.** The sticker on the board: "this is table 7". You set it once for the hall and it stays. "Labels" on the Boards page prints a sheet of stickers with the table number and the serial.
- **Its board of the round.** Normally the same number as the table. For one round you can say otherwise in the column "Board of round N" ("table 7 plays board 3 today"), swap two boards, or put everything back. When the next round begins, it starts from this round's assignment: what you remapped or swapped is carried over, and you can edit it again as before. Only what still makes sense is carried: a remap to a board the new round's pairings do not have, or from a table that is no longer one of the tournament's, is dropped (the Log says so) and that board follows its table number again. A board put in another tournament never takes its old mapping along. "All back to their table numbers" returns every board to its table number. On the Live page the board number is the big one; "table 7 · serial 06310" is the small print.

### Changing the board of the round during play {#relink-mid-game}

The lists in the columns "Table" and "Board of round N" stay open while the page updates around them, which with a hall full of boards is several times a second; what another device changed meanwhile is shown as soon as you let go of the list. A board number that another table already plays is asked first: picking it takes that game away from the other table only after you say so.

A board linked to a game that has no moves while its pieces are in the middle of one does not simply start a new game from where they stand. Alnasl first reads its own recording of that board back (the capture files, see [Recordings and replay](#recordings)): from the last time the starting position stood on it, played through again. When that ends exactly where the pieces stand now, the game is whole again, every move marked "from the box's recording" (no clock time; before 0.26.3 the page said "from PGN", which nobody had attached), and it is sent in full, replacing what the results site held. When it does not, nothing is changed and the game begins from the board as before. A board plugged in only a move or two into its game is caught up by itself, as it always was.

The same is tried, once each time, when a board stays out of sync with nothing on the board to explain it, for instance because its game was started from a position the board had long left behind. The recording is trusted over the stored moves; stored moves that are the same moves at the same place keep their clock times. The Log says how many moves came back, or why the recording could not put the game back (nothing recorded, no starting position, or it does not end where the board stands).

### Giving the table numbers {#giving-numbers}

Three ways, under "Setting up the hall" on the Boards page:

- **Number boards by touching them.** Press the button, then Start, then lift a piece on table 1's board, then on table 2's, and so on. Each board gets the next number the moment it feels the piece go. Undo takes the last one back, Skip leaves a number out, Stop ends it.
- **Number boards in order.** One click: every board, in the order they were connected in. Handy when the boards were connected in the order of the tables.
- **By hand.** "Give a number" or "Change" on a board opens its row; type the number in the column "Table".

"Show me" on a row is none of these: it helps you find that board in the hall, and gives no number.

The list keeps its order while you number: a board does not move up or down because it got a number, so the next row you tap is the board you meant. A table number is on one board only, and a board of the round is fed by one board: when the number you give takes one from another board, the page says which board lost what. A board of the round that another board already plays is not taken on the spot: the page asks first ("Board 3 is already played on ..."), and only "Move board 3 here" moves it - so a list run through with the arrow keys takes nothing on its way. And when a board you numbered turns out to be a board the box already knew by its serial (replugged on another port), the box keeps the number it knew it by, and the log says which number went.

### Which board is this? {#which-board-is-this}

Press "Which board is this?" on the Boards page and lift a piece on the board you mean: its row lights up for a few seconds. The other way round, "Show me" on a row tells you which serial to look for, and says whether the board you then touch is the right one. The box cannot make a board beep or blink; a touch is the signal.

A board that does not answer cannot feel a touch either. "Show which board" (or "Show me" on its row) then says where to look instead: its table and serial or loop number, the game it stands at, the bridge or port that reads it and whether that bridge is connected, and when it was last heard from.

## Numbering with your phone {#phone-numbering}

Walking along the tables with a phone in your hand is easier than going back and forth to the box.

1. Setup, Access, "Access from other machines": let other machines in the hall open the site, and start Alnasl again. Do it before the hall fills up. The box's PIN is shown there as well.
2. On the box, open Setup, Access: "Open this site on your phone" shows the address and a QR code: the address on the hall's own network, which is what a phone on the hall's Wi-Fi reaches. The computer's other addresses (a second network card, Tailscale) are folded under it; those of Docker, WSL and virtual machines are left out, as no phone reaches them. Point the phone's camera at it and give the box's PIN. (On a box with accounts, the code signs you in instead; see [Accounts, halls and roles](06-accounts-and-halls.md).)
3. On the phone: Boards, "Number boards by touching them", Start. The next table number fills the screen. Walk to that table and lift any piece; the phone flashes the number and the board's serial, buzzes (Android only) and beeps once "Sound off" has been tapped to "Sound on". A phone wants one tap per visit before it makes any sound, and an iPhone on silent plays none.
4. Undo, Skip and Stop are at the bottom of the screen. If the phone loses the network between two tables, nothing is lost: the run is kept on the box.

Do this before the round, with the pieces set up and nobody at the boards. The run ends by itself when every board has a number, or after fifteen minutes without a touch.

### With Manubrium, the phone app {#manubrium}

Manubrium can do the hall's work itself instead of showing this site in a browser. Let other machines in (step 1 above), then in Manubrium choose "Connect to the hall box", scan the QR code of step 2 and type the PIN. The code never holds the PIN; on a box with accounts the code signs you in, once, within five minutes. From there: the boards, numbering by touching them, "Which board is this?", linking, the round, and the repair tools of a board's page. The box's own business (PIN, network, updates, tracker) stays here, in the browser.

> [!WARNING] The PIN is the door
> Anybody on the hall's network who has the address and the PIN can renumber your boards. Keep the PIN off the projector and out of the group chat.

### The box's PIN {#the-pin}

There is always a PIN. Alnasl makes one at its first start, six random digits, and Setup, Access, "Access from other machines" shows it on the box itself. There you can type one of your own and press "Save the PIN", or press "New random PIN". A PIN has 6 to 64 characters: digits, letters, punctuation and spaces inside are all fine, but no space at the start or the end and nothing invisible. There is no way to have no PIN.

A new PIN sends every other browser back to the PIN page: their open pages close, and each has to give the new one. Only the box's own browser sees or changes the PIN; a phone that gave it can use the site, not read the PIN back.

An update from Alnasl 0.17 or older makes a new PIN. The old one was kept only as a hash, which Setup cannot show, so it is replaced, and Setup says so once and shows the new one on the box.

Guessing is slowed down: from the fifth wrong PIN an address has to wait, five seconds at first and twice as long with every further failure (a quarter of an hour at most), even if the next try is right, and the whole box accepts at most forty wrong PINs a minute. When that cap is on, a device that has not failed yet still gets two tries of its own, so the person with the right PIN is not locked out by somebody else's guessing. The PIN asked again before an update from another machine goes through the same count: it is not a second place to guess.

The box's own browser never needs the PIN, as long as it opens the site as `localhost` (or `127.0.0.1`, or the computer's own name). Under any other name, even from the box itself, the PIN is asked: that is how a web page from elsewhere, open in a browser on the same computer, is kept out.

## The start-position check {#start-position}

The column "Start position" compares what stands on the board with the starting position, and says in words what is different ("black queen and black king are swapped (d8, e8)"): the first difference in sight, the rest behind "...and N more", so a board in the middle of a game keeps its row one line high. With a clock it checks that the clock answers. Which way round the clock stands does not matter: whatever runs first over the starting position is White's half, and a clock turned round during the game is found out by its presses (see [Which half of the clock is White's](04-following-games.md#clock-sides)). There is nothing to set.

"Ready for round N?" gathers all this per board. It says Ready, or lists what is wrong, board by board. The Boards page opens on the tournament your boards play in; the Tournament list at the top shows another.

## Tables that play in no tournament {#unlinked-tables}

A board that plays in no linked tournament is never left silent: the line under the bar, the Boards page, the Live page and "Ready for round N?" all say "Board 1 is not playing in ...", with a button to put it there. How tournaments and tables go together is in [OpenPairings, OpenResults and Lichess](05-openpairings-and-openresults.md).
