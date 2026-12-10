defmodule Alnasl.Clock do
  @moduledoc """
  What the chess clock on a board says: both times, which side runs, and how
  often it has been pressed.

  Pure, like the tracker. A reading is `%{white_ms, black_ms, running}` with
  `running` one of `:white | :black | :none`, and - from a driver that can
  tell - `armed`: the side whose time runs or, on a clock standing still,
  will run when it is started (`:white | :black`). A **press** is the running
  side changing from one player to the other; the count of presses is
  compared with the count of moves, because a press without a move is the
  earliest sign that the board missed one.

  ## Presses the running side hides

  Two presses between two readings leave the same side running, and a
  count of side changes misses both. The times do not: a side that is not
  running holds its time to the millisecond, so when the running side reads
  the same as before and the OTHER side's time has changed, that side ran
  in between - which takes a press to start and another to stop. Two are
  counted (`hidden_presses/2`). It is a floor: four look the same.

  The same goes for a side that comes back running with more time than it
  had when it stopped: only an increment pays a side for a press, so it
  pressed in between, and a single change of side was three presses.

  A clock that read standing still in between breaks the chain (the
  arbiter's time corrections are made with the clock stopped). An
  hourglass clock, on which the waiting side's time grows by what the
  running side's shrinks, is recognised the first time it does so, and
  from then on its times say nothing about presses. In 15,000 readings of
  the real board's clock (2026-10-11/12) the stopped side never moved.

  A board without a clock never sends a reading; `read/2` is then `nil` and
  nothing about clocks is reported. A clock that is switched off or
  unplugged (`off/2`) is a board without a clock again, until it reports.

  ## Sides

  White's side of the clock is fixed: the clock stands to the right of the
  board, White's display toward ranks 1-2 (the cable is too short for
  anything else, and DGT's own software assumes the same). So nothing here
  swaps sides or guesses colours. A clock that is turned round, or whose
  lever is the wrong way, is found by `start_check/2` before the game and
  raised as an alarm of its own if the game starts anyway.
  """

  defstruct white_ms: nil,
            black_ms: nil,
            running: :none,
            armed: nil,
            started: nil,
            at: nil,
            presses: 0,
            hourglass?: false,
            off?: false,
            # The side the clock itself last named as running, before
            # `by_the_times/3` had its say.
            flag: nil,
            # The last reading looked like a stale flag, or like two presses.
            suspect?: false,
            # This clock's flag names the WAITING side: learned from the
            # times, and applied to every flag until they say otherwise.
            crossed?: false,
            # A reading has shown the running side's own time going down:
            # the side this clock says runs is known to be the one that does.
            # Until then a move is not stamped with time counted down on the
            # strength of the flag alone (`Alnasl.Session`).
            sure?: false

  @type t :: %__MODULE__{}
  @type reading :: %{white_ms: integer(), black_ms: integer(), running: atom()}
  @type side :: :white | :black

  # `started` is the side the clock was running on when it last went from
  # standing still (or from not being there) to running: `nil` while it
  # stands still. A press of the lever does not change it - which is how a
  # clock STARTED on Black's side is told from one that White pressed.

  def new, do: %__MODULE__{}

  @doc "Is a clock attached - has one reported, and not been switched off since?"
  def present?(%__MODULE__{at: at, off?: off?}), do: at != nil and not off?

  @doc """
  Takes a reading at time `t`. `{clock, pressed?}`.

  `opts`: `still?: true` when nobody can have pressed since the last
  reading because no piece has moved - the pieces stand as the game
  begins. A flag the times contradict is then a flag naming the waiting
  side, learned at once, and not two presses for "a move is missing" to
  count (see "Learned before the first press").
  """
  @spec update(t(), integer(), map(), keyword()) :: {t(), boolean()}
  def update(%__MODULE__{} = clock, t, reading, opts \\ []) do
    reading = no_time_yet(reading)
    flag = Map.get(reading, :running, :none)
    {running, suspect?, undo, crossed?} = by_the_times(clock, flag, reading, opts)

    # Learned while nothing had been pressed yet: the side it was "started"
    # on was read through the same wrong flag.
    started =
      if crossed? != clock.crossed? and clock.presses - undo == 0,
        do: opposite(clock.started),
        else: clock.started

    reading = Map.put(reading, :running, running)

    # A press is the clock's own flag changing sides. Where the times
    # overrule a flag that stayed put, nobody pressed anything.
    before = clock.flag || clock.running

    pressed? =
      before in [:white, :black] and flag in [:white, :black] and flag != before

    hourglass? = clock.hourglass? or hourglass?(clock, reading)

    # Learned at the first press: the side that ran until now was the other
    # one too, and it is against that side that the times are read.
    was =
      if crossed? != clock.crossed? and clock.presses - undo == 0,
        do: %{clock | running: opposite(clock.running)},
        else: clock

    hidden = if clock.off? or hourglass?, do: 0, else: hidden_presses(was, reading)

    {%{
       clock
       | white_ms: Map.get(reading, :white_ms, clock.white_ms),
         black_ms: Map.get(reading, :black_ms, clock.black_ms),
         running: running,
         flag: flag,
         suspect?: suspect?,
         crossed?: crossed?,
         sure?:
           (crossed? == clock.crossed? and clock.sure?) or
             (clock.running in [:white, :black] and running in [:white, :black] and
                dropped?(clock, reading, running)),
         armed: Map.get(reading, :armed),
         started:
           cond do
             running == :none -> nil
             clock.running in [:white, :black] and not clock.off? -> started
             true -> running
           end,
         at: t,
         off?: false,
         hourglass?: hourglass?,
         presses: clock.presses + hidden + if(pressed?, do: 1, else: 0) - undo
     }, pressed?}
  end

  @doc """
  The side a clock's flag stands for on this clock: the one it names, or
  the other one on a clock whose times have shown that it names the waiting
  side.
  """
  def named(%__MODULE__{crossed?: true}, flag), do: opposite(flag)
  def named(%__MODULE__{}, flag), do: flag

  @doc """
  The presses nobody doubts: `presses` without the two that one reading
  only suggests. The next reading says whether they were two presses or a
  flag naming the wrong side, and until then they warn nobody.
  """
  def sure_presses(%__MODULE__{suspect?: true, presses: presses}), do: presses - 2
  def sure_presses(%__MODULE__{presses: presses}), do: presses

  # Which side runs, by the times when they and the flag disagree:
  # `{running, suspect?, presses_to_take_back, crossed?}`.
  #
  # The flag is what the clock says about itself, and it can be wrong: a
  # clock paused, its lever tipped over by hand and started again can go on
  # naming the side it named before, while the other side's time is the one
  # going down (seen in the hall 2026-11-21: Black named, Black's time
  # standing at 2:00:40, White's going down by a second a second). The time
  # that goes down is the time that runs.
  #
  # Once, that looks exactly like two presses between two readings ("Presses
  # the running side hides") and is counted so. Twice in a row under the
  # same flag it is not two more presses a second: it is the flag, and the
  # two presses counted for it are taken back.
  #
  # And it stays wrong. The flag goes on changing sides at every press, so
  # one that named the waiting side before the press names it after the
  # press too. Until 0.27.1 this was found out again after every press, with
  # two phantom presses each time: "The clock was pressed 3 times for 1
  # move", all evening, on both boards of a daisy chain (2026-11-30). So it
  # is learned (`crossed?`) and every later flag is turned, until the times
  # contradict that as well.
  #
  # Only between readings with the SAME flag, running both times: the
  # reading in which the flag changes is a press, and the side that just
  # pressed may well have lost a fraction of a second before it did. In the
  # same second neither time moves, and what was worked out before stands.
  #
  # ## Learned before the first press
  #
  # 2026-12-04, ten boards on one bus: every clock's flag named the waiting
  # side, from the first reading to the last. Learning that took two
  # readings under one flag, and on the boards where White moved and
  # pressed within two seconds of the clock being started there were no
  # two such readings before the first press. That press then read as
  # three presses ("came back with more time"), the clock was taken to run
  # on the side that had just pressed, and the box warned of a missing
  # move. Two things know better:
  #
  # - the pieces: while they stand as the game begins nobody has pressed
  #   anything, so a contradiction then is the flag (`still?`);
  # - the first press of the game: the side the flag now names has gained
  #   an increment and the other side's time has gone down. Three presses
  #   in one reading before a single move is on the board is a fantasy; a
  #   flag naming the waiting side is the bus's everyday behaviour.
  defp by_the_times(clock, flag, reading, opts)

  defp by_the_times(%__MODULE__{hourglass?: true}, flag, _reading, _opts),
    do: {flag, false, 0, false}

  defp by_the_times(%__MODULE__{} = clock, flag, reading, opts) when flag in [:white, :black] do
    named = named(clock, flag)
    other = opposite(named)
    still? = Keyword.get(opts, :still?, false)

    cond do
      first_press_crossed?(clock, flag, reading, named, other) ->
        {other, false, if(clock.suspect?, do: 2, else: 0), not clock.crossed?}

      clock.off? or clock.at == nil or clock.flag != flag or
          clock.running not in [:white, :black] ->
        {named, false, 0, clock.crossed?}

      dropped?(clock, reading, other) and not dropped?(clock, reading, named) ->
        cond do
          clock.suspect? -> {other, false, 2, not clock.crossed?}
          still? -> {other, false, 0, not clock.crossed?}
          true -> {named, true, 0, clock.crossed?}
        end

      not dropped?(clock, reading, named) and not dropped?(clock, reading, other) ->
        {clock.running, clock.suspect?, 0, clock.crossed?}

      true ->
        {named, false, 0, clock.crossed?}
    end
  end

  defp by_the_times(%__MODULE__{} = clock, flag, _reading, _opts),
    do: {flag, false, 0, clock.crossed?}

  # The first press of the game, on a clock that was running: the flag
  # changed sides, the side it names now has more time than before (an
  # increment: it just pressed) and the other side's did not go up.
  defp first_press_crossed?(clock, flag, reading, named, other) do
    sure_presses(clock) == 0 and not clock.off? and clock.at != nil and
      clock.flag in [:white, :black] and clock.flag != flag and
      clock.running in [:white, :black] and
      gained?(clock, reading, named) and not gained?(clock, reading, other)
  end

  defp gained?(clock, reading, side) do
    key = if side == :white, do: :white_ms, else: :black_ms
    was = Map.get(clock, key)
    now = Map.get(reading, key)
    is_integer(was) and is_integer(now) and now > was
  end

  # A clock that has just been switched on, or plugged in, says 0:00 on both
  # sides before it says anything else (2026-12-04: every board on the bus,
  # for a second or two). That is not a time, and 0:00 on a screen reads
  # as two flags fallen: nothing is known yet.
  defp no_time_yet(%{white_ms: 0, black_ms: 0} = reading) do
    if Map.get(reading, :running, :none) == :none,
      do: %{reading | white_ms: nil, black_ms: nil},
      else: reading
  end

  defp no_time_yet(reading), do: reading

  defp dropped?(clock, reading, side) do
    key = if side == :white, do: :white_ms, else: :black_ms
    was = Map.get(clock, key)
    now = Map.get(reading, key)
    is_integer(was) and is_integer(now) and now < was
  end

  @doc """
  How many presses went by unseen between the clock as it stood and
  `reading`, as a floor: two when the same side runs in both and the other
  side's time has changed, two when the running side changed and the side
  now running has MORE time than when it last stood (it pressed in
  between, which only an increment repays), else none. See "Presses the
  running side hides".
  """
  @spec hidden_presses(t(), map()) :: 0 | 2
  def hidden_presses(%__MODULE__{running: side, hourglass?: false} = clock, reading)
      when side in [:white, :black] do
    now_running = Map.get(reading, :running)
    key = fn side -> if side == :white, do: :white_ms, else: :black_ms end
    changed = fn side -> {Map.get(clock, key.(side)), Map.get(reading, key.(side))} end

    case now_running do
      ^side ->
        case changed.(opposite(side)) do
          {was, now} when is_integer(was) and is_integer(now) and was != now -> 2
          _same -> 0
        end

      running when running in [:white, :black] ->
        case changed.(running) do
          {was, now} when is_integer(was) and is_integer(now) and now > was -> 2
          _less -> 0
        end

      _stopped ->
        0
    end
  end

  def hidden_presses(_clock, _reading), do: 0

  # The waiting side gained about what the running side lost: an hourglass,
  # on which a waiting side's time moving says nothing about presses.
  defp hourglass?(%__MODULE__{running: side} = clock, reading) when side in [:white, :black] do
    {mine, theirs} = if side == :white, do: {:white_ms, :black_ms}, else: {:black_ms, :white_ms}

    with ^side <- Map.get(reading, :running),
         was when is_integer(was) <- Map.get(clock, theirs),
         now when is_integer(now) and now > was <- Map.get(reading, theirs),
         lost when is_integer(lost) <- Map.get(clock, mine) do
      abs(now - was - (lost - Map.get(reading, mine, lost))) <= 1_000
    else
      _no -> false
    end
  end

  defp hourglass?(_clock, _reading), do: false

  defp opposite(:white), do: :black
  defp opposite(:black), do: :white
  defp opposite(other), do: other

  @doc """
  The clock was switched off or unplugged at `t`. Nothing runs and nothing
  is read from it until it reports again; the presses counted so far stay.
  """
  @spec off(t(), integer()) :: t()
  def off(%__MODULE__{at: nil} = clock, _t), do: clock

  def off(%__MODULE__{} = clock, t) do
    now = read(clock, t)

    %{
      clock
      | white_ms: (now && now.white_ms) || clock.white_ms,
        black_ms: (now && now.black_ms) || clock.black_ms,
        running: :none,
        armed: nil,
        started: nil,
        at: t,
        hourglass?: false,
        suspect?: false,
        crossed?: false,
        sure?: false,
        off?: true
    }
  end

  # A running clock reports every second. Past this without a word it is
  # not running out of time, it is not talking: the board went quiet, a
  # cable came loose, the bridge lost it. 2026-11-23, Barco cup round 3:
  # table 3 fell silent with White on 6:22 and we counted White down to a
  # flag that never fell, on every screen in the hall and on the site.
  @stale_ms 10_000

  @doc "How long a running clock may go without a reading before `read/2` stops trusting it."
  def stale_ms, do: @stale_ms

  @doc """
  The clock as it reads at `t`: the running side counted down since the
  last reading.

  A running clock not heard from for longer than `stale_ms/0` is not
  counted down any further: the reading is the last one it actually sent,
  standing still (`running: :none`), with `stale: true`. Whoever shows it
  shows a time the clock really had; whoever writes a move's `[%clk]` from
  it writes nothing (`Alnasl.Session`), because a time made up for a move is
  worse in a PGN than no time. The next reading puts everything back.
  """
  @spec read(t(), integer()) :: reading() | nil
  def read(%__MODULE__{at: nil}, _t), do: nil
  def read(%__MODULE__{off?: true}, _t), do: nil

  def read(%__MODULE__{} = clock, t) do
    gone = max(t - clock.at, 0)

    if clock.running in [:white, :black] and gone > @stale_ms do
      %{white_ms: clock.white_ms, black_ms: clock.black_ms, running: :none, stale: true}
    else
      %{
        white_ms: down(clock.white_ms, clock.running == :white, gone),
        black_ms: down(clock.black_ms, clock.running == :black, gone),
        running: clock.running
      }
    end
  end

  defp down(nil, _running?, _gone), do: nil
  defp down(ms, true, gone), do: max(ms - gone, 0)
  defp down(ms, false, _gone), do: ms

  @doc """
  The side whose time runs, or will run when the clock is started: the
  running side, or on a clock standing still the side its lever is set for.
  `nil` without a clock, and for a clock standing still that does not say.
  """
  @spec first(t()) :: side() | nil
  def first(%__MODULE__{} = clock) do
    cond do
      not present?(clock) -> nil
      clock.running in [:white, :black] -> clock.running
      true -> clock.armed
    end
  end

  @doc """
  The clock's part of the starting-position check, for a game in which
  `to_move` (`:white`, or `:black` for a game from a set position) makes the
  first move:

  - `nil` - no clock attached: nothing to check;
  - `:ok` - the clock is set so that `to_move`'s time runs first: it stands
    still with the lever on that side, or it already runs on that side;
  - `{:wrong, side}` - the other side's time runs or would run first: the
    clock is turned round, or its lever is the wrong way.

  A clock standing still that does not say where its lever is (a simulated
  one) passes.
  """
  @spec start_check(t(), side()) :: nil | :ok | {:wrong, side()}
  def start_check(%__MODULE__{} = clock, to_move \\ :white) do
    cond do
      not present?(clock) -> nil
      first(clock) in [nil, to_move] -> :ok
      true -> {:wrong, first(clock)}
    end
  end

  @doc "`\"1:23:45\"` for a time in milliseconds."
  def format(nil), do: "-:--"

  def format(ms) do
    total = div(max(ms, 0), 1000)
    h = div(total, 3600)
    m = total |> rem(3600) |> div(60)
    s = rem(total, 60)
    pad = &String.pad_leading(Integer.to_string(&1), 2, "0")
    if h > 0, do: "#{h}:#{pad.(m)}:#{pad.(s)}", else: "#{m}:#{pad.(s)}"
  end
end
