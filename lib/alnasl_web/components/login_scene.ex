defmodule AlnaslWeb.LoginScene do
  @moduledoc """
  The picture beside the sign-in form of the web edition: a round of blitz
  chess, seen from everywhere at once.

  In front stands the board in the hall, its players and their clocks beside
  it. A piece that moves there moves on the big screen and on the phone of
  somebody following board 1, and the arbiter's phone says which board needs a
  look and which result waits to be confirmed. That is what Alnasl does, so
  nothing has to be explained beside it.

  The server draws the round as it stands (`@open` plies into board 1's
  game). The `.LoginHall` hook plays on from there, for as long as the page is
  open and in sight: nine rounds, then the next tournament. Without the hook,
  or for somebody who asked for reduced motion, the first picture stays.

  The games are real (`AlnaslWeb.LoginScene.Games`); the players are not.
  Their names are made of chess words, so that nobody finds themselves on a
  sign-in page.
  """

  use AlnaslWeb, :html

  alias Alnasl.Position
  alias AlnaslWeb.LoginScene.Games
  alias Phoenix.LiveView.ColocatedHook

  # Sixteen players, eight boards. In the order of the draw: the pairs of
  # round n are the circle method's, turned n - 1 places.
  @names ~w(
    Rookmoor Alfilero Hetmanik Bástyai Cavaldor Queensby Skakholm Torrigo
    Pionneau Mattvik Pawnsley Šachovec Huszárdy Loperink Drottsen Zugwang
  )

  @rounds Games.rounds()
  @all_rounds 9
  @boards 8

  # The picture opens in this round, this far into board 1's game.
  @round 5
  @open 14

  # What the boards that are only a line on the arbiter's phone do in a
  # round: `{board, result, the ply of board 1's game it comes in at}`.
  @elsewhere [
    [{7, "1-0", 9}, {5, "1/2-1/2", 14}, {8, "0-1", 19}, {6, "1-0", 25}],
    [{6, "0-1", 8}, {8, "1-0", 17}, {5, "1-0", 22}, {7, "1/2-1/2", 28}],
    [{8, "1/2-1/2", 10}, {6, "1-0", 16}, {7, "0-1", 23}, {5, "0-1", 29}]
  ]

  # One board a round asks for a look, and is fine again a few moves later:
  # `{board, from this ply, until this one}`.
  @looks [{6, 11, 15}, {7, 19, 23}, {5, 12, 16}]

  # What the clocks of boards 2 to 4 say when they are joined, in seconds
  # (White, Black); board 1 begins with three minutes, two more seconds a move.
  @clocks [
    [{96, 71}, {118, 103}, {84, 109}],
    [{88, 104}, {93, 79}, {112, 98}],
    [{74, 92}, {107, 121}, {99, 86}]
  ]
  @minutes 180

  @light for(
           i <- 0..63,
           rem(rem(i, 8) + div(i, 8), 2) == 0,
           into: "",
           do: "M#{rem(i, 8)} #{div(i, 8)}h1v1h-1z"
         )

  # --- the round ----------------------------------------------------------------

  @doc "The invented players."
  def names, do: @names

  @doc "Who plays whom in a round, board 1 first: `{white, black}`, 1 to 16."
  @spec pairs(1..9) :: [{pos_integer(), pos_integer()}]
  def pairs(round) do
    n = length(@names)
    {turned, rest} = 1..(n - 1) |> Enum.to_list() |> Enum.split(round - 1)
    [first | circle] = rest ++ turned

    others = Enum.zip(Enum.take(circle, div(n, 2) - 1), Enum.reverse(circle))

    [{n, first} | others]
    |> Enum.with_index()
    |> Enum.map(fn {{a, b}, i} -> if rem(i + round, 2) == 0, do: {a, b}, else: {b, a} end)
  end

  @doc "What is played in a round. The games come back every three rounds."
  def play(round) do
    set = rem(round - 1, length(@rounds))

    %{
      games: Enum.at(@rounds, set),
      elsewhere: Enum.at(@elsewhere, set),
      look: Enum.at(@looks, set),
      clocks: [{@minutes, @minutes} | Enum.at(@clocks, set)]
    }
  end

  @doc "The boards as the picture opens: round #{@round}, #{@open} plies into board 1's game."
  def opening do
    round = play(@round)

    for {{game, {white_s, black_s}}, {white, black}, n} <-
          Enum.zip([Enum.zip(round.games, round.clocks), pairs(@round), 1..length(round.games)]) do
      done = if n == 1, do: @open, else: 0
      played = Enum.take(game.moves, done)

      %{
        n: n,
        white: name(white),
        black: name(black),
        squares: Enum.reduce(played, game.start, &Games.play(&2, &1)),
        last: if(played != [], do: played |> List.last() |> Games.squares()),
        turn: if(rem(game.from + done, 2) == 0, do: :white, else: :black),
        # Board 1 took a little less than it was given back, as in blitz.
        white_s: if(n == 1, do: white_s - 7, else: white_s),
        black_s: if(n == 1, do: black_s - 12, else: black_s),
        sans: Enum.take(game.sans, done)
      }
    end
  end

  defp name(i), do: Enum.at(@names, i - 1)

  # The pieces that left the board between two positions, by colour.
  defp taken(before, now) do
    gone = pieces(before) -- pieces(now)

    for {side, colour} <- [white: :w, black: :b],
        do: {side, Enum.filter(gone, &(elem(&1, 0) == colour))}
  end

  defp pieces(squares) do
    {:ok, board} = Position.from_text(squares)
    board |> Tuple.to_list() |> Enum.reject(&is_nil/1)
  end

  # Everything the hook needs, once: nothing is asked of the server again.
  defp script do
    Jason.encode!(%{
      names: @names,
      round: @round,
      open: @open,
      boards: @boards,
      pairs: for(r <- 1..@all_rounds, do: Enum.map(pairs(r), &Tuple.to_list/1)),
      sets:
        for r <- 1..length(@rounds) do
          set = play(r)

          %{
            games: set.games,
            clocks: Enum.map(set.clocks, &Tuple.to_list/1),
            elsewhere: Enum.map(set.elsewhere, &Tuple.to_list/1),
            look: Tuple.to_list(set.look)
          }
        end,
      words: %{
        round: gettext("Round %{n}", n: "#"),
        playing: playing("#"),
        live: gettext("Live"),
        look: gettext("Attention")
      }
    })
  end

  defp playing(n), do: gettext("%{n} of %{all} playing", n: n, all: @boards)

  # --- the picture --------------------------------------------------------------

  attr :id, :string, default: "login-hall"

  @doc "The hall, as it opens. Decorative: the page's heading says it in words."
  def hall(assigns) do
    boards = opening()

    arrived =
      for {n, result, ply} <- play(@round).elsewhere, ply <= @open, into: %{}, do: {n, result}

    assigns =
      assign(assigns,
        boards: boards,
        first: hd(boards),
        round: @round,
        pairs: Enum.map(pairs(@round), fn {w, b} -> {name(w), name(b)} end),
        arrived: arrived,
        taken: taken(hd(play(@round).games).start, hd(boards).squares),
        script: script()
      )

    ~H"""
    <div id={@id} class="lh" phx-hook=".LoginHall" phx-update="ignore" data-script={@script}>
      <button type="button" class="lh-pause" aria-pressed="false">
        {gettext("Pause the picture")}
      </button>

      <div class="lh-stage" aria-hidden="true">
        <section class="lh-tv">
          <header>
            <strong data-round>{gettext("Round %{n}", n: @round)}</strong>
            <span data-playing>{playing(8 - map_size(@arrived))}</span>
          </header>
          <div class="lh-pages" data-pages="tv">
            <ol :for={on? <- [true, false]} class={on? && "is-on"}>
              <li :for={b <- @boards} data-view={b.n}>
                <.seat side="black" name={b.black} seconds={b.black_s} running={b.turn == :black} />
                <.squares squares={b.squares} last={b.last} />
                <.seat side="white" name={b.white} seconds={b.white_s} running={b.turn == :white} />
              </li>
            </ol>
          </div>
        </section>

        <section class="lh-table" data-view="1" data-hall>
          <div class="lh-wood">
            <ol class="lh-files">
              <li :for={f <- ~w(a b c d e f g h)}>{f}</li>
            </ol>
            <ol class="lh-ranks">
              <li :for={r <- 8..1//-1}>{r}</li>
            </ol>
            <.squares squares={@first.squares} />
          </div>
          <div class="lh-beside">
            <.seat
              side="black"
              name={@first.black}
              seconds={@first.black_s}
              running={@first.turn == :black}
            />
            <div class="lh-taken">
              <p :for={{side, pieces} <- @taken} data-taken={side}>
                <svg :for={piece <- pieces} viewBox="0 0 1 1">
                  <use href={"/pieces/cburnett.svg#" <> symbol(piece)} width="1" height="1" />
                </svg>
              </p>
            </div>
            <.seat
              side="white"
              name={@first.white}
              seconds={@first.white_s}
              running={@first.turn == :white}
            />
          </div>
        </section>

        <section class="lh-phone lh-arbiter">
          <div class="lh-screen">
            <.status_bar />
            <header>
              <strong>{gettext("Boards")}</strong>
              <span data-round>{gettext("Round %{n}", n: @round)}</span>
            </header>
            <div class="lh-pages" data-pages="arbiter">
              <ol :for={on? <- [true, false]} class={on? && "is-on"}>
                <li
                  :for={{{white, black}, n} <- Enum.with_index(@pairs, 1)}
                  data-row={n}
                  data-state={if @arrived[n], do: "done", else: "live"}
                >
                  <b>{n}</b>
                  <p><span data-white>{white}</span><span data-black>{black}</span></p>
                  <em>{if @arrived[n], do: result(@arrived[n]), else: gettext("Live")}</em>
                </li>
              </ol>
            </div>
          </div>
        </section>

        <section class="lh-phone lh-watch">
          <div class="lh-screen">
            <.status_bar />
            <div class="lh-pages" data-pages="watch">
              <div :for={on? <- [true, false]} class={["lh-game", on? && "is-on"]} data-view="1">
                <header>
                  <strong>{gettext("Board %{n}", n: 1)}</strong>
                  <span data-round>{gettext("Round %{n}", n: @round)}</span>
                </header>
                <.seat
                  side="black"
                  name={@first.black}
                  seconds={@first.black_s}
                  running={@first.turn == :black}
                />
                <.squares squares={@first.squares} last={@first.last} />
                <.seat
                  side="white"
                  name={@first.white}
                  seconds={@first.white_s}
                  running={@first.turn == :white}
                />
                <div class="lh-moves">
                  <ol data-moves>
                    <li :for={{pair, i} <- @first.sans |> Enum.chunk_every(2) |> Enum.with_index(1)}>
                      <i>{i}.</i><b :for={san <- pair}>{san}</b>
                    </li>
                  </ol>
                </div>
              </div>
            </div>
          </div>
        </section>
      </div>

      <script :type={ColocatedHook} name=".LoginHall">
        // One clock runs everything: the moves, the chess clocks, the rounds. It
        // counts only while the picture can be seen, so a tab left open behind
        // others does no work, and somebody who asked for reduced motion keeps the
        // picture the server drew.
        const TICK = 100;
        const EACH = 2600;     // from one move on board 1 to the next
        const OPENING = 8;     // the first plies are rattled off,
        const QUICK = 950;     // this far apart
        const LIFT = 620;      // a piece in a hand, from square to square
        const BONUS = 2000;    // blitz, 3 minutes + 2 seconds a move
        const SVG = "http://www.w3.org/2000/svg";
        const GLIDE = "cubic-bezier(0.7, 0, 0.2, 1)";
        const HOPS = /^(..)(..)(?:x(..))?(?:\+(..)(..))?(?:=(.))?$/;
        const SCORES = {"1-0": ["1", "0"], "0-1": ["0", "1"], "1/2-1/2": ["0.5", "0.5"]};

        const square = name => (8 - name[1]) * 8 + name.charCodeAt(0) - 97;
        const place = i => `translate(${i % 8}px, ${i >> 3}px)`;
        const held = i => `translate(${i % 8 - 0.1}px, ${(i >> 3) - 0.2}px) scale(1.2)`;
        const time = ms => {
          const s = Math.max(0, Math.ceil(ms / 1000));
          return `${Math.floor(s / 60)}:${String(s % 60).padStart(2, "0")}`;
        };
        const symbol = letter => "/pieces/cburnett.svg#" +
          (letter < "a" ? "w" : "b") + letter.toUpperCase();

        // The pieces of one drawn board, by the square they stand on. Each says
        // its square itself (`data-at`), whoever put it there: the server, or an
        // earlier round.
        class Squares {
          constructor(svg) {
            this.svg = svg;
            this.pieces = svg.querySelector("[data-pieces]");
            this.marks = [...svg.querySelectorAll(".mark")];
            this.at = new Map();
            this.pieces.querySelectorAll("use").forEach(use => this.at.set(+use.dataset.at, use));
          }

          stand(use, i) {
            use.dataset.at = i;
            use.style.transform = place(i);
            this.at.set(i, use);
          }

          put(letter, i) {
            const use = document.createElementNS(SVG, "use");
            use.setAttribute("href", symbol(letter));
            use.setAttribute("width", 1);
            use.setAttribute("height", 1);
            use.dataset.piece = letter;
            this.pieces.append(use);
            this.stand(use, i);
            return use;
          }

          set(squares) {
            this.pieces.replaceChildren();
            this.at.clear();
            [...squares].forEach((letter, i) => letter !== "." && this.put(letter, i));
            this.marks.forEach(mark => mark.setAttribute("width", 0));
          }

          // Where a square is on the page.
          box(i) {
            const {left, top, width} = this.svg.getBoundingClientRect();
            const size = width / 8;
            return {left: left + i % 8 * size, top: top + (i >> 3) * size, size};
          }

          // A taken piece goes, to the pile beside the board if there is one.
          leave(i) {
            const use = this.at.get(i);
            if (!use) return;
            this.at.delete(i);
            if (this.pile) {
              use.remove();
              this.pile(use.dataset.piece, this.box(i));
              return;
            }
            use.animate([{opacity: 1}, {opacity: 0}], {duration: 260, fill: "forwards"})
              .finished.then(() => use.remove(), () => use.remove());
          }

          // Over the others while it moves; a hand lifts it on the board in the
          // hall, on a screen it slides.
          carry(from, to, lifted) {
            const use = this.at.get(from);
            if (!use) return;
            this.at.delete(from);
            this.pieces.append(use);
            this.stand(use, to);
            const way = lifted
              ? [place(from), held(from), held(to), place(to)]
              : [place(from), place(to)];
            use.animate(way.map(transform => ({transform})), lifted
              ? {duration: LIFT, easing: "ease-in-out"}
              : {duration: 340, easing: "cubic-bezier(0.3, 0, 0.2, 1)"});
          }

          play(hops, lifted) {
            const [, from, to, taken, rook, rookTo, becomes] = hops.match(HOPS);
            this.leave(square(taken || to));
            this.carry(square(from), square(to), lifted);
            if (rook) this.carry(square(rook), square(rookTo), lifted);
            if (becomes) {
              const use = this.at.get(square(to));
              const letter = use.dataset.piece < "a" ? becomes : becomes.toLowerCase();
              use.dataset.piece = letter;
              use.setAttribute("href", symbol(letter));
            }
            [from, to].forEach((name, i) => {
              const mark = this.marks[i];
              if (!mark) return;
              mark.setAttribute("x", square(name) % 8);
              mark.setAttribute("y", square(name) >> 3);
              mark.setAttribute("width", 1);
            });
          }

          // The next game: every piece goes back to a square of its own, the
          // nearest first, and the ones that were taken come back.
          reset(squares) {
            const free = [...this.at].map(([i, use]) => ({i, use, letter: use.dataset.piece}));
            this.at.clear();
            let turn = 0;
            const far = (a, b) => Math.abs(a % 8 - b % 8) + Math.abs((a >> 3) - (b >> 3));
            [...squares].forEach((letter, i) => {
              if (letter === ".") return;
              const near = free.filter(p => p.letter === letter)
                .sort((a, b) => far(a.i, i) - far(b.i, i))[0];
              const delay = 28 * turn++;
              if (!near) {
                this.put(letter, i).animate([{opacity: 0}, {opacity: 1}],
                  {duration: 420, delay: 420 + delay, fill: "backwards"});
                return;
              }
              free.splice(free.indexOf(near), 1);
              this.stand(near.use, i);
              if (near.i !== i) near.use.animate(
                [{transform: place(near.i)}, {transform: place(i)}],
                {duration: 800, delay, easing: "cubic-bezier(0.5, 0, 0.2, 1)", fill: "backwards"}
              );
            });
            free.forEach(({use}) => use.remove());
          }
        }

        // A drawn board with its players and their clocks: a tile of the big
        // screen, the phone, or the table.
        class View {
          constructor(el) {
            this.el = el;
            this.hall = "hall" in el.dataset;
            this.board = new Squares(el.querySelector("svg[data-board]"));
            this.moves = el.querySelector("[data-moves]");
            if (this.hall) this.board.pile = (letter, box) => this.take(letter, box);
          }

          // The piece is put down among the others that were taken, from the
          // square it stood on.
          take(letter, from) {
            const svg = document.createElementNS(SVG, "svg");
            svg.setAttribute("viewBox", "0 0 1 1");
            const use = document.createElementNS(SVG, "use");
            use.setAttribute("href", symbol(letter));
            use.setAttribute("width", 1);
            use.setAttribute("height", 1);
            svg.append(use);
            this.el.querySelector(`[data-taken="${letter < "a" ? "white" : "black"}"]`).append(svg);
            const to = svg.getBoundingClientRect();
            if (!to.width) return; // on a phone the table is not there
            svg.animate([
              {transformOrigin: "0 0", transform: `translate(${from.left - to.left}px, ${from.top - to.top}px) scale(${from.size / to.width})`},
              {transformOrigin: "0 0", transform: "none"},
            ], {duration: 780, delay: 180, easing: "cubic-bezier(0.5, 0, 0.2, 1)", fill: "backwards"});
          }

          // ... and back in the box, when a new game is set up.
          clear() {
            this.el.querySelectorAll("[data-taken] svg").forEach((svg, i) => {
              svg.animate([{opacity: 1}, {opacity: 0}], {duration: 300, delay: 40 * i, fill: "forwards"})
                .finished.then(() => svg.remove(), () => svg.remove());
            });
          }

          side(side, what) {
            return this.el.querySelector(`[data-side="${side}"] [data-${what}]`);
          }

          name(side, name) {
            this.el.querySelectorAll(`[data-side="${side}"] [data-name]`)
              .forEach(el => { el.textContent = name; });
          }

          clock(side, text) {
            const el = this.side(side, "clock");
            if (el.textContent !== text) el.textContent = text;
          }

          running(side) {
            this.el.querySelectorAll("[data-side]").forEach(el => {
              el.classList.toggle("is-running", el.dataset.side === side);
              if (side) el.classList.remove("is-score", "is-won");
            });
          }

          score(side, points) {
            if (this.hall) return;
            const el = this.el.querySelector(`[data-side="${side}"]`);
            el.classList.add("is-score");
            el.classList.toggle("is-won", points === "1");
            this.clock(side, points);
          }

          write(ply, san, first = false) {
            if (!this.moves) return;
            if (first) this.moves.replaceChildren();
            if (!san) return;
            if (ply % 2 === 0) {
              const li = document.createElement("li");
              const no = document.createElement("i");
              no.textContent = `${ply / 2 + 1}.`;
              li.append(no);
              this.moves.append(li);
              // The older moves make room, once there are more than fit.
              const more = this.moves.offsetHeight > this.moves.parentElement.clientHeight;
              if (more) this.moves.animate(
                [{transform: `translateY(${li.offsetHeight}px)`}, {transform: "none"}],
                {duration: 320, easing: "cubic-bezier(0.3, 0, 0.2, 1)"}
              );
            }
            const move = document.createElement("b");
            move.textContent = san;
            this.moves.lastElementChild.append(move);
          }
        }

        export default {
          mounted() {
            this.script = JSON.parse(this.el.dataset.script);
            this.stage = this.el.querySelector(".lh-stage");
            this.still = window.matchMedia("(prefers-reduced-motion: reduce)");
            this.table = new View(this.stage.querySelector("[data-hall]"));
            this.round = this.script.round;
            this.over = new Set();
            this.stage.querySelectorAll('.is-on [data-row][data-state="done"]')
              .forEach(row => this.over.add(+row.dataset.row));

            this.sit();
            const {open} = this.script;
            const first = this.boards[0];
            first.ply = open;
            const shown = side => {
              const [m, s] = this.table.side(side, "clock").textContent.split(":");
              return (m * 60 + +s) * 1000;
            };
            first.ms = {white: shown("white"), black: shown("black")};
            this.plan = [];
            this.now = 0;
            this.schedule(open, 1500);

            const button = this.el.querySelector(".lh-pause");
            button.addEventListener("click", () => {
              this.paused = !this.paused;
              button.setAttribute("aria-pressed", String(this.paused));
            });
            this.last = performance.now();
            this.timer = setInterval(() => this.tick(), TICK);
          },

          destroyed() {
            clearInterval(this.timer);
          },

          set() {
            const {sets} = this.script;
            return sets[(this.round - 1) % sets.length];
          },

          players(board) {
            return this.script.pairs[this.round - 1][board - 1].map(i => this.script.names[i - 1]);
          },

          page(name) {
            return this.stage.querySelector(`[data-pages="${name}"] > .is-on`);
          },

          // The games of the round, and where each of them is to be seen.
          sit() {
            const tiles = [...this.page("tv").children].map(el => new View(el));
            const phone = new View(this.page("watch"));
            this.boards = this.set().games.map((game, i) => {
              const [white, black] = this.set().clocks[i];
              return {
                n: i + 1, game, ply: 0, playing: true,
                ms: {white: white * 1000, black: black * 1000},
                screens: i === 0 ? [tiles[0], phone] : [tiles[i]],
              };
            });
          },

          turnOf(board) {
            return (board.game.from + board.ply) % 2 === 0 ? "white" : "black";
          },

          tick() {
            const now = performance.now();
            const passed = Math.min(now - this.last, 2 * TICK);
            this.last = now;
            if (this.paused || document.hidden || this.still.matches || !this.el.clientHeight) return;
            this.now += passed;
            this.boards.forEach(board => {
              if (!board.playing) return;
              const side = this.turnOf(board);
              board.ms[side] -= passed;
              this.clock(board, side);
            });
            while (this.plan.length && this.plan[0].at <= this.now) this.plan.shift().run();
          },

          views(board) {
            return board.n === 1 ? [this.table, ...board.screens] : board.screens;
          },

          clock(board, side) {
            const text = time(board.ms[side]);
            this.views(board).forEach(view => view.clock(side, text));
          },

          // Everything that happens until the round is over: board 1 plays from
          // `from` on, and between its moves the others play theirs.
          schedule(from, start) {
            const {games, elsewhere, look} = this.set();
            const at = (time, run) => this.plan.push({at: this.now + time, run});
            const plies = games[0].moves.length;
            const others = games.slice(1).map((game, i) => ({n: i + 2, left: game.moves.length}));
            const slots = plies - Math.max(from, OPENING);
            const all = others.reduce((sum, other) => sum + other.left, 0);
            let sent = 0, slot = 0, turn = 0, time = start;

            for (let ply = from; ply < plies; ply++) {
              const wait = ply < OPENING ? QUICK : EACH;
              at(time, () => this.move(this.boards[0]));
              elsewhere.filter(([, , when]) => when === ply)
                .forEach(([n, result]) => this.finish(at, time + 900, n, result));
              if (ply === look[1]) at(time + 700, () => this.state(look[0], "look"));
              if (ply === look[2]) at(time + 700, () => this.state(look[0], "live"));

              if (ply >= OPENING) {
                slot += 1;
                for (let i = 0; sent < Math.ceil(slot * all / slots) && sent < all; i++) {
                  while (!others[turn % others.length].left) turn += 1;
                  const other = others[turn++ % others.length];
                  const when = time + 1250 + 500 * i;
                  other.left -= 1;
                  sent += 1;
                  at(when, () => this.move(this.boards[other.n - 1]));
                  if (!other.left) this.finish(at, when + 1000, other.n, games[other.n - 1].result);
                }
              }
              time += wait;
            }

            this.finish(at, time - EACH + 1700, 1, games[0].result);
            at(time - EACH + 6600, () => this.next());
            this.plan.sort((a, b) => a.at - b.at);
          },

          // A result shows up on the arbiter's phone, is confirmed there, and
          // only then is it on the screens.
          finish(at, time, n, result) {
            const [white, black] = SCORES[result];
            const said = `${white}-${black}`;
            at(time - 300, () => this.stop(n));
            at(time, () => this.state(n, "ask", said));
            at(time + 1250, () => this.press(n));
            at(time + 1500, () => {
              this.over.add(n);
              this.state(n, "done", said);
              this.count();
              const board = this.boards[n - 1];
              if (!board) return;
              board.screens.forEach(view => {
                view.score("white", white);
                view.score("black", black);
              });
            });
          },

          stop(n) {
            const board = this.boards[n - 1];
            if (!board) return;
            board.playing = false;
            this.views(board).forEach(view => view.running(null));
          },

          row(n) {
            return this.page("arbiter").querySelector(`[data-row="${n}"]`);
          },

          state(n, state, text) {
            const row = this.row(n);
            row.dataset.state = state;
            const word = row.querySelector("em");
            word.textContent = text || this.script.words[state];
            word.animate([{opacity: 0, transform: "scale(0.9)"}, {opacity: 1, transform: "none"}],
              {duration: 260, easing: "ease-out"});
          },

          press(n) {
            this.row(n).querySelector("em").animate(
              [{transform: "none"}, {transform: "scale(0.88)"}, {transform: "none"}],
              {duration: 260, easing: "ease-in-out"});
          },

          count() {
            const playing = this.script.boards - this.over.size;
            this.stage.querySelector("[data-playing]").textContent =
              this.script.words.playing.replace("#", playing);
          },

          // A move. On board 1 a hand makes it, and the screens have it when the
          // piece is down; the clock is pressed after that.
          move(board) {
            const {game, ply} = board;
            const hops = game.moves[ply];
            const mover = this.turnOf(board);
            const seen = () => {
              board.screens.forEach(view => {
                view.board.play(hops, false);
                view.write(game.from + ply, game.sans[ply]);
              });
              board.ply += 1;
              board.ms[mover] += BONUS;
              this.clock(board, mover);
              const running = board.playing && board.ply < game.moves.length ? this.turnOf(board) : null;
              this.views(board).forEach(view => view.running(running));
              if (!running) board.playing = false;
            };
            if (board.n !== 1) return seen();
            this.table.board.play(hops, true);
            this.plan.unshift({at: this.now + LIFT - 60, run: seen});
            this.plan.sort((a, b) => a.at - b.at);
          },

          // New words come up from below.
          swap(el, text) {
            if (el.textContent === text) return;
            el.textContent = text;
            el.animate(
              [{opacity: 0, transform: "translateY(0.35em)"}, {opacity: 1, transform: "none"}],
              {duration: 450, easing: "cubic-bezier(0.2, 0.7, 0.2, 1)"}
            );
          },

          // The pages of a screen lie on top of each other. The one that was on
          // glides out to the left, piece by piece, and the next follows it in.
          // The next one waits (`apart`) where parts of one row go one after
          // another, or the first of it would catch up with the last that leaves.
          glide(name, parts, apart = 0) {
            const pages = this.stage.querySelector(`[data-pages="${name}"]`);
            const from = pages.querySelector(":scope > .is-on");
            const to = pages.querySelector(":scope > :not(.is-on)");
            const width = pages.clientWidth;
            const go = (page, a, b, wait) => parts(page).forEach((el, i) => el.animate(
              [{transform: `translateX(${a}px)`, visibility: "visible"},
               {transform: `translateX(${b}px)`, visibility: "visible"}],
              {duration: 1000, delay: 55 * (wait + i), easing: GLIDE, fill: "backwards"}
            ));
            return () => {
              from.classList.remove("is-on");
              to.classList.add("is-on");
              go(from, 0, -width, 0);
              go(to, width, 0, apart);
            };
          },

          // The next round. After the last one it is the first of a new tournament.
          next() {
            const {pairs, words} = this.script;
            this.round = this.round % pairs.length + 1;
            this.over.clear();

            const turns = [
              this.glide("tv", page => [...page.children], 3),
              this.glide("arbiter", page => [...page.children]),
              this.glide("watch", page => [page]),
            ];
            const waiting = name =>
              this.stage.querySelector(`[data-pages="${name}"] > :not(.is-on)`);
            const {games, clocks} = this.set();

            // Written while out of sight ...
            [...waiting("tv").children].forEach((el, i) => this.seat(new View(el), games[i], i + 1, clocks[i]));
            this.seat(new View(waiting("watch")), games[0], 1, clocks[0]);
            waiting("watch").querySelector("[data-round]").textContent = words.round.replace("#", this.round);
            waiting("arbiter").querySelectorAll("[data-row]").forEach((row, i) => {
              const [white, black] = this.players(i + 1);
              row.dataset.state = "live";
              row.querySelector("[data-white]").textContent = white;
              row.querySelector("[data-black]").textContent = black;
              row.querySelector("em").textContent = words.live;
            });
            // ... and then the pages turn, and the pieces go home.
            turns.forEach(turn => turn());
            this.sit();

            this.stage.querySelectorAll(".lh-tv [data-round], .lh-arbiter [data-round]")
              .forEach(el => this.swap(el, words.round.replace("#", this.round)));
            this.swap(this.stage.querySelector("[data-playing]"),
              words.playing.replace("#", this.script.boards));

            const [white, black] = this.players(1);
            this.table.clear();
            this.table.board.reset(games[0].start);
            this.swap(this.table.side("white", "name"), white);
            this.swap(this.table.side("black", "name"), black);
            this.table.running(this.turnOf(this.boards[0]));
            ["white", "black"].forEach(side => this.clock(this.boards[0], side));

            // The arbiter starts the clocks when everybody sits.
            this.boards.forEach(board => { board.playing = false; });
            this.plan.push({at: this.now + 2600, run: () =>
              this.boards.forEach(board => { board.playing = true; })});
            this.schedule(0, 3200);
          },

          seat(view, game, n, [white, black]) {
            const names = this.players(n);
            view.board.set(game.start);
            view.name("white", names[0]);
            view.name("black", names[1]);
            view.write(0, null, true);
            view.running(game.from % 2 === 0 ? "white" : "black");
            view.clock("white", time(white * 1000));
            view.clock("black", time(black * 1000));
          },
        };
      </script>
    </div>
    """
  end

  # A player: the name, and the time left in a box of digits, as on
  # OpenResults, filled for the one to move. The colour is a disc of that
  # colour, as everywhere in Alnasl.
  attr :side, :string, required: true
  attr :name, :string, required: true
  attr :seconds, :integer, required: true
  attr :running, :boolean, default: false

  defp seat(assigns) do
    ~H"""
    <p class={["lh-seat", @running && "is-running"]} data-side={@side}>
      <i class={["dot", @side]}></i><b data-name>{@name}</b><span data-clock>{time(@seconds)}</span>
    </p>
    """
  end

  # A board whose pieces can move: each is placed by its transform, so it has
  # somewhere to glide from. `CoreComponents.board/1` draws one that is drawn
  # anew.
  attr :squares, :string, required: true
  attr :last, :any, default: nil

  defp squares(assigns) do
    {:ok, board} = Position.from_text(assigns.squares)

    pieces =
      for {<<letter>>, i} <- Enum.with_index(for <<c <- assigns.squares>>, do: <<c>>),
          piece = elem(board, i),
          do: {i, <<letter>>, symbol(piece)}

    marks = if assigns.last, do: Tuple.to_list(assigns.last), else: [nil, nil]
    assigns = assign(assigns, pieces: pieces, light: @light, marks: marks)

    ~H"""
    <svg class="board" viewBox="0 0 8 8" data-board>
      <rect width="8" height="8" class="d" />
      <path d={@light} class="l" />
      <rect
        :for={i <- @marks}
        x={rem(i || 0, 8)}
        y={div(i || 0, 8)}
        width={if i, do: 1, else: 0}
        height="1"
        class="mark"
      />
      <g data-pieces>
        <use
          :for={{i, letter, symbol} <- @pieces}
          href={"/pieces/cburnett.svg#" <> symbol}
          width="1"
          height="1"
          data-at={i}
          data-piece={letter}
          style={"transform:translate(#{rem(i, 8)}px,#{div(i, 8)}px)"}
        />
      </g>
    </svg>
    """
  end

  defp symbol({colour, kind}), do: "#{colour}#{kind |> Atom.to_string() |> String.upcase()}"

  # The top of a phone's screen.
  defp status_bar(assigns) do
    ~H"""
    <p class="lh-status">
      <b>9:41</b><i></i>
      <span>
        <svg viewBox="0 0 20 12"><path d="M1 8h2v3H1zM5 6h2v5H5zM9 3.5h2V11H9zM13 1h2v10h-2z" /></svg>
        <svg viewBox="0 0 26 12">
          <rect x="0.6" y="0.6" width="21.8" height="10.8" rx="3" class="lh-cell" />
          <rect x="2.4" y="2.4" width="15" height="7.2" rx="1.6" />
          <path d="M23.8 4v4c.9-.3 1.5-1.100 1.500-2s-.6-1.700-1.500-2z" />
        </svg>
      </span>
    </p>
    """
  end

  defp result("1/2-1/2"), do: "0.5-0.5"
  defp result(result), do: result

  defp time(seconds),
    do: "#{div(seconds, 60)}:#{seconds |> rem(60) |> to_string() |> String.pad_leading(2, "0")}"
end
