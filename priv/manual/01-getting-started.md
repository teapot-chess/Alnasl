# Getting started

Alnasl reads the electronic boards in a playing hall, works out the moves from where the pieces stand, and sends the moves and the clock times to the results site while the games are played. This chapter says what it is, the two ways to run it, how to install it, and what to check before the first round.

> [!NOTE] It never decides a result
> A mate on the board or two kings in the centre is a suggestion. You confirm it. A board never enters a result anywhere.

## What Alnasl does {#what-alnasl-does}

Who plays whom, Alnasl learns from OpenPairings. What each board saw goes back there, beside the pairing. The moves and the clocks go to the results site (OpenResults), where spectators follow them. Alnasl keeps everything itself first, so a hall without internet loses nothing: what could not be sent goes out, in order, when the connection is back.

You work with it in a browser, on the box itself or on your laptop in the hall. The places are in the rail on the left, in groups:

| Group | Page | What it is for |
| --- | --- | --- |
| Play | Live | The screen during play: the boards of this hall, as tiles or as a list |
| Play | Boards | What is plugged in, the table numbers, "Ready for round N?" |
| Play | Games | Games as text (PGN): read, attach, compare, export |
| Send | Results | What has gone to the results site and the other destinations, and what waits |
| Manage | Halls | The halls you belong to, their bridges and people |
| Manage | Setup | In sections: tournaments, connections, results and Lichess, this box, access, updates, advanced |
| Look back | Log | What happened, in sentences |
| Look back | Recordings | Everything the boards said, raw, for looking at again |
| | Help | This manual |

That is every page, as full mode shows them. A new installation starts in simple mode, which keeps the basics in the menu and the rest one switch away: see [Simple mode and advanced features](#simple-mode).

At the top of the rail: the box's name (on the server, "server") and, when you have more than one hall, the hall picker. At its foot: the account button, with your language, the colour theme and Sign out. Beside the name stands the state of the link to the results site; "Not set up" is a step still to take and leads to the Setup wizard, the other states to what is waiting to be sent.

On a phone the rail becomes a bar along the top (the name, the hall picker and the account button) and the places a bar along the bottom: Live, Boards, Results and More, which holds the rest. Nothing is missing on a phone; it is one tap further.

Notices (the results site cannot be reached, a board plays outside its tournament, a question about tables, a new version) stand above the page, at most two at a time. The rest wait behind "1 more notice"; press it to see them.

A page or a list with nothing in it yet says so in a sentence, and says what brings something: a connection for the tournaments, a bridge for a hall's boards, a board for a round. Where there is one obvious next step, a button takes you there.

Setup is in sections, each with its own address and a list beside it (a drop-down on a phone): the **Setup wizard** (see [below](#setup-wizard)), **Tournaments** (a line each; open one for its details, its halls and tables and its automatic start; the ones with boards in this hall come first, the finished and the not started are behind a toggle), **Connections** (codes and account links, a line each with a menu for Test, Retry and Remove, and "+ Add"), **Results and Lichess**, **This box** (on the server **This server**), **Access** and **Updates** (a box only) and **Advanced** (the tracker, for admins). A section your edition or role cannot use is not drawn.

## The setup wizard {#setup-wizard}

The first section of Setup is the **Setup wizard**. Until every step of it is done, Setup opens there; after that it opens on Tournaments, and the wizard stays in the list for the next change. It is per hall: on the server, open it in each hall with the hall picker at the top.

It starts with a few questions: what the hall looks like (one hall with one tournament, one hall with several tournaments, or several halls or rooms), how many Arkab bridges (on the server always; on a box only for rooms beyond its own), roughly how many boards, and what else you want: results for spectators, a Lichess broadcast, a print station, a hall announcer, and on a box phones and laptops behind a PIN. One cable chain takes up to twelve boards; more boards is a second chain on a port of its own.

Then it lists the steps for exactly that hall, in order, with one button each that goes where the step is done. The first step not done is the current one. Each tick comes from what Alnasl really has, not from anybody pressing Next:

| Step | Ticked when |
| --- | --- |
| Make the halls (server, several halls) | You can see as many halls as you said |
| Plug the boards in (box) | The box has as many boards on its own ports as you said. With one tournament from OpenPairings and a round paired: as many as that round has boards, and the step says so when the boards read are more or fewer |
| Install Arkab | A bridge of this hall has connected at least once |
| Bridge 1 of N, 2 of N... | That bridge has joined this hall and connected; "not connected now" if it is down |
| Boards arriving (server) | The hall has as many boards as bridges times boards per bridge |
| Connect the tournament(s) | That many tournaments from OpenPairings are in this hall |
| Tables per tournament (several tournaments) | At most one tournament keeps "every free table"; the others have a range |
| Number the boards | Every board of the hall has a table number |
| Results for spectators | A tournament here has a results page and its relay key |
| Lichess | A tournament here has a Lichess round and its token |
| Phones and laptops (box) | Other machines in the hall are let in (Setup, Access) |
| Print station, hall announcer | You mark them done: Polis and Nunki talk to OpenPairings, not to Alnasl, so Alnasl cannot see them |

The connect code comes from OpenPairings: open the tournament, then Settings, Live boards, and press "New code". A step you cannot act on with your role keeps its tick, loses its button and says who can. Only the hall's owner answers the questions; "Change the answers" asks them again and the ticks carry on.

## Two ways to run it {#two-ways}

It is the same program either way. What differs is where it runs and what is plugged into it.

**A box in the hall.** A small computer (a Raspberry Pi, a mini PC, the arbiter's laptop) with the boards plugged into it by USB or serial cable. It reads them itself. This is the normal case, and it works with no internet at all.

**The hosted server.** The same program runs on a server, at alnasl.zerotwo.cloud. A server has no boards of its own: it has no ports to read. It takes **bridges** instead: Arkab, a small program in a hall that read the boards there and send them on over the internet (see [Bridges](03-bridges.md)). The pages are the ones you know: the round, the games, the corrections. The difference is that every page asks who you are, always, and accounts come by invitation only (see [Accounts, halls and roles](06-accounts-and-halls.md)).

The server leaves out what only a box can do, instead of greying it out: adding boards and the list of serial ports on the Boards page, simulator boards, the Updates panel and starting with Windows, the PIN and the hall network, and the box's name. Setup, This server, says which edition you are looking at, under "This copy of Alnasl"; the sections Access and Updates are not there at all.

> [!TIP] Which one?
> Boards in your own hall and you want it simple: a box in the hall. Several halls, an arbiter at home, or nobody wants a computer in the hall: bridges and the server. Both can be used together, because one bridge may feed more than one server.

## Installing {#installing}

**Windows.** Alnasl-Setup.exe installs for you alone, without an administrator, and puts "Alnasl" in the Start menu. The program is not signed, so the first time Windows says "Windows protected your PC": choose "More info", then "Run anyway". The small Alnasl window is the program: closing it stops Alnasl, and while it is stopped the boards are not read. There is also a zip that installs nothing: unzip it and start Alnasl.exe.

**Linux and the Raspberry Pi.** One line installs Alnasl as a service that starts with the box (64-bit; Debian 12, Ubuntu 22.04, Raspberry Pi OS Bookworm, or newer):

```
curl -fsSL https://github.com/teapot-chess/Alnasl/releases/latest/download/install.sh | sudo sh
```

**Mac.** Download alnasl-macos-aarch64.zip for a Mac with an Apple chip (M1 and later; there is no build for Intel Macs), open it, and drag Alnasl into Applications. Apple has not signed it yet, so the first time macOS refuses to open it: in System Settings, Privacy & Security, click "Open Anyway" beside the message about Alnasl. Quitting Alnasl (Cmd-Q) asks first, because while it is stopped the boards are not read.

**Windows and Mac: the start screen.** Starting Alnasl opens the browser at once, on a page that says what is going on, and the page moves on to Alnasl by itself when it is ready. The first start takes longer, because the database is made then. If it takes unusually long, or Alnasl stops before it is ready, the page says so and shows where the log is. The page is a file in Alnasl's data folder, so it needs no network. On Linux and the Pi there is no start screen: the service starts with the box.

Then open the site in a browser: on the box itself at `http://localhost:4040`; from a laptop on the hall's network, the box's address with the same port (Boards and Setup, Access, show it, with a QR code for a phone, once other machines are let in).

### Updating {#updating}

The box asks once every half hour whether a newer version is out, and says so at the top of the page. It downloads nothing until you say yes under Setup, Updates, where it also says how big the download is. It will not restart while a game is being played unless you insist: the moves played during the restart are not read. "Later" asks again tomorrow; "Don't ask again" stops the looking, and Setup switches it back on.

From another machine on the hall's network (on a box without accounts), "Download and install" works too, but asks for the box's PIN once more before it installs anything, every time. A wrong PIN there counts towards the same wait as one on the PIN page. Whether to look for versions, and "Look now", stay with the box's own browser. A box without a PIN says so and leaves the update to its own browser, or on Linux to `sudo /opt/alnasl/update.sh` on the box.

After the yes the page waits for the new version, and does not wait forever. When an update on Linux fails, the page shows what the updater said and offers the button again. When nothing picks the request up within a minute, it says to check `systemctl status alnasl-update.path` on the box; when it is still the old version after a quarter of an hour, it points at `journalctl --unit alnasl-update`. "Stop waiting" takes back a request nothing has taken yet.

What changed in each version is on the same page, under the button, so nobody has to leave Alnasl to read it. The notes that came with your version are there at once; the newer ones are fetched from GitHub when you open the section, and kept for six hours so the hall's internet is not asked twice. Your version is marked, newer ones are marked and open, older ones are folded. Offline, you get the notes that came with your version and a calm remark that anything newer needs the internet. A small "View on GitHub" link remains for anyone who wants the original, though a hall kiosk should not need it.

### Where your data is {#where-your-data-is}

Not in the program's folder. Windows: `%LOCALAPPDATA%\AlnaslData` (type that in Explorer's address bar). Linux, installed: `/var/lib/alnasl`. Mac: `~/Library/Application Support/AlnaslData`. It holds the database, the PGN of every game, the raw recordings, and the keys and codes you pasted. Updating and uninstalling leave it alone; installing again finds it. To move to another computer, copy that folder while Alnasl is stopped.

Setup, This box, "This copy of Alnasl", says the version, how this copy was started and where its data folder is. A second copy started another way on the same computer has a data folder of its own: its own boards, numbers and tournaments.

## A box with no network {#setup-hotspot}

A box with no cable and no Wi-Fi it knows cannot be reached from the hall, so it makes its own Wi-Fi network. Join it with a phone or a laptop and the box's setup page opens. There you choose the hall's Wi-Fi. On an Arkab box you also set its remote PIN and paste its join link. The box needs no screen and no keyboard for this.

The network is called `Alnasl-setup-XXXX`; the four characters at the end belong to the box. It is always protected with a password (WPA2), never open. It appears about a minute after the box starts when there is no network, and goes away once the box is on the hall's Wi-Fi. With an Ethernet cable it is there for the first ten minutes after the start, then it goes away. While it is up, the status line on the box's screen says `setup hotspot`.

### Joining it {#joining-the-hotspot}

The password is in the file `alnasl-hotspot.txt` on the small FAT partition of the SD card, the one that shows up on any PC. Open the file and read the `PASSWORD=` line. The box writes a password there at its first start (10 characters, with no 0, O, 1 or l to confuse you) and the network's name on the `SSID=` line.

Or scan `alnasl-hotspot-qr.png`, the QR picture that sits next to that file, with the phone's camera. The phone joins without any typing. Print it and stick it on the case.

Once joined, the phone shows the setup page by itself. If it does not, open `http://10.42.0.1` in the browser, and type the `http://` yourself. On an iPhone, if the page never pops up, choose Forget This Network, join again, and check that Auto-Login is on for that network.

### A password of your own {#hotspot-password}

Before the first start you can type your own password after `PASSWORD=`: 8 to 63 plain keyboard characters, no quotes needed. If you want the same password on every box, write the same one on every card. A password that is too short or too long is replaced by the box, and the file says so.

You can change it later in the same way. It is used from the next start on. `HOTSPOT=off` switches the hotspot off altogether.

Whoever can read the password or scan the QR code can open the setup page, and the setup page can change the box's Wi-Fi. Keep the sticker with the box, not on a shared drive.

### On the setup page {#setup-page}

- **Wi-Fi.** The page lists the networks it sees. Pick the hall's network or type its name, enter the password and press Connect. The box leaves its own network and tries. If it works, the hotspot stays off, and the line that starts `# Box:` at the end of `alnasl-hotspot.txt` says where the box went. If it does not work, the hotspot comes back within about a minute, and the page says why: wrong password, network not found, refused, or no address.
- **Remote PIN and join link (Arkab box only).** See the next section, or set the PIN here.
- **Read-only.** The box's role, its addresses, where to reach it next, and an "open in your browser" link to `http://10.42.0.1/` for when the sign-in sheet is too cramped.

### The Arkab remote PIN {#arkab-pin}

Every box has an access PIN, whatever its role: a browser elsewhere in the hall gets in only after typing it. The box makes a random 6-digit PIN at its first start, shows it on its own screen (Settings > PIN), and keeps it in `alnasl-pin.txt` on the boot partition. To change it there, put the card in a computer, type the new PIN after `PIN=` (or `PIN=new` for a fresh random one), then put the card back in the box. A PIN changed in the app's own settings is written back to the file, so the file always holds the current PIN. There is no way to remove the PIN. The PIN must be 6 to 64 characters. Letters, digits and other plain keyboard characters are fine. It may not start or end with a space or a quote, and it may not contain control characters.

The box takes the PIN at its next start. It hands it to Arkab, then empties the `PIN=` line again, so the PIN does not stay in plain sight on the card. At the bottom of the file the box writes a `# Last result:` line. It says the PIN was set, or why it was refused, or that it could not be handed over yet and will be tried at the next start. Read that line after you put the card in a PC.

There is no way to remove the PIN: Arkab always has one. You can also set the PIN on the setup page, without touching the card.

## Before the round {#before-the-round}

The same short list every time. Each step has a page that says in words what is wrong, if something is.

1. Setup, Connections: paste the connect code from OpenPairings (and, under Tournaments, say which tables play in which tournament) (see [OpenPairings, OpenResults and Lichess](05-openpairings-and-openresults.md)). Press "Test connection".
2. Boards: every board should show a state other than "No signal", and its picture should match the pieces on it.
3. Boards: the column "Start position" must say "Right" for every board. If not, it names the pieces and squares. A king and queen swapped is the usual one.
4. A board with a clock only needs the clock to be there and answering. Which way round it stands does not matter: Alnasl works out which half is White's when the clock is started.
5. Boards: give each board its table number (see [Boards and ports](02-boards-and-ports.md)).
6. Boards: "Ready for round N?" must say Ready. If not, it lists what is wrong, board by board.
7. Live: every tile should read "Waiting for start".

## Language and colours {#language-and-colours}

The site is in English or Dutch. The language is yours, not the box's: choose it in the account menu (the button at the foot of the rail, top right on a phone). With an account, the choice is kept with the account and follows you to any browser; without accounts, it is kept in that browser. Either way nobody else's language changes, and this manual follows yours.

Whoever has chosen nothing reads Alnasl's default language. An admin sets it under Setup, "This box" ("This server"), Default language.

The colours come in the same themes as OpenResults: Paper, Night, Board, Slate and High contrast, and Match device, which follows the phone or computer. Choose in the account menu, under Colour theme; it is the only place. The choice is kept in that browser only. High contrast is the one for a projector at the back of the hall.

More themes can be added as theme packs: one folder per theme, in the folder `themes` inside the data folder. On the next page load they are offered after the built-in ones. They are offered in full mode only ([Simple mode and advanced features](#simple-mode)); a pack chosen before keeps working in simple mode. A pack Alnasl will not load is listed in grey, with the reason.

## Simple mode and advanced features {#simple-mode}

Alnasl starts in **simple mode**: the basics for running a hall, and nothing else in the menu. That is Live (the boards and their games), Boards (what is plugged in, the table numbers, numbering by touching the boards, "Ready for round N?"), Halls (people and bridges), Setup with the wizard, Tournaments, Connections and, on a box, Updates, and this manual. The connection badges in the bar still say whether the results reach the results site.

The rest is one switch away: **Show advanced features**, in the account menu (and at the foot of the rail, or under More on a phone, while simple mode is on). It adds Games (PGN), Results (what was sent and what waits), Log, Recordings, the phone page for finding a board, fair play for the hall's owner, the other sections of Setup (Results and Lichess, This box, Access, Advanced) and the theme packs in the colour menu and the beep for the numbering page (Sound on or off). That list is all of it: whatever else this manual describes is there in simple mode too. Switch it off again and they leave the menu.

Nothing is removed in simple mode, and nobody's rights change: a link to a page that is in full mode only opens a short note that says so, with the switch on it. Press it and the page is there.

Where the choice is kept: with an account, on the account, so each person has their own; an account that never chose follows the box. On a box without accounts it is kept for the box, so every browser in the hall follows it.

A box or server that was in use before simple mode existed keeps every page after the update: it starts in full mode. A new installation starts in simple mode.

## Small screens {#small-screens}

On a screen of 4 to 7 inches (800x480, 1024x600, 720x720) Alnasl draws a compact layout by itself: one bar along the top with the places on the left and the hall and the account on the right, no rail, bigger buttons, and smaller tiles on Live with the board number, the state, the players, the clocks and the last move or the result. The position diagram waits for a larger screen; the board's own page still has it.

The other pages follow. A board's own page shows the board with the names and clocks beside it and the moves in a column next to them, all on one screen; only the move list scrolls. When the game stays in Alnasl, that note shrinks to one line with its button; a changed pairing keeps its full text and comes first. Setup and Halls are one column with larger text and fields, and the list of halls shows each hall as a card. The tour puts its steps under the top bar, on the side away from what they point at.

On a 3.5 inch screen (480x320, or 320x480 held upright) the layout goes one step further. The top bar shows icons, with the word only for the page you are on. The stored games on Games are cards instead of a table. A board's own page is one column, so the repair board and the move arrows take the whole width of the screen. Everything you tap is at least 44 px.

Alnasl decides by the size of the window. A small panel with many pixels looks like a monitor to it: choose **Small screen** in the account menu, under Screen, and the compact layout stays on that screen. **Large screen** keeps it off, **Automatic** lets the window decide again. The choice is kept in that browser only.

Simple mode and the compact layout are separate: a large TV can show simple mode, a small screen can show everything.

## The tour {#the-tour}

The first time you open Live (with accounts: the first time you sign in), a small card in the corner offers a tour. It is offered on Live only, never on a page you came to work on, until you answer it. It walks through the pages in the order a hall is set up and played: the places, the setup wizard, bridges, connecting OpenPairings, tournaments and their tables, the boards and their numbers, the check before the round, Live, Results, and fair play. In simple mode the tour skips the pages that are in full mode only. Each step points at the thing it is about, says what it is for in a sentence or two, and links to the section of this manual that says the rest. A step on another page takes you there.

You only see the steps for what your role lets you use: a viewer is not shown the setup wizard or the bridges, and fair play is shown to the hall's owner only. Where a page has nothing to point at yet (no boards, no tournaments), the step says what will appear there.

Use **Next** and **Back** (or the arrow keys), or **Skip the tour**; Escape closes it too. Press **Not now** on the card and it is not offered again. To take it later, open the account menu (the button at the foot of the rail, top right on a phone) and choose **Take the tour**. With accounts, whether you took it is kept with your account; on a box without accounts it is kept for the box.

## Words used here {#words}

The screens and this manual use one word for each thing:

| Word | Means |
| --- | --- |
| Alnasl | The program, wherever it runs. A sentence the server shows too says "Alnasl", not "the box" |
| box | Alnasl on its own computer in a hall, reading boards on its own ports |
| server | The hosted Alnasl at alnasl.zerotwo.cloud, which reads boards through bridges |
| bridge | Arkab, beside the boards of a hall, sending them to a box or the server |
| hall | A room with tables and boards; every page is about one |
| the hall's own tournament | Where a hall's boards play when no pairing names them |
| connection | A connect code or an account link to OpenPairings |
| results site | OpenResults, where spectators follow the games |
| results page | One tournament's page on the results site |
| Results | The page in the rail that shows what was sent and what waits |
| live board | An electronic board; the screens never name a brand |
| arbiter, viewer | Roles in a hall: an arbiter corrects and starts rounds, a viewer watches |

A game that "stays in Alnasl" is kept here and not sent anywhere; the log says "Arbiter in Alnasl" when a person changed a game through these pages.
