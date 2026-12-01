# Bug hunt, December 2026 (Alnasl, OpenPairings, OpenResults, Arkab)

Method: fuzzing parsers with byte-safe mutations of valid seeds, walking each
router with junk path/query values (no 5xx allowed), and reading code for what
could break.

## Fixed (each on its own branch, with a test)

| Where | Finding | Fix |
|---|---|---|
| Alnasl, OpenPairings | A number past 64 bits in an address (`/t/9999999999999999999999/...`) reached SQLite, which raises: a 500 for a mistyped or crawled URL. | `SaneNumbers` plug: 19+ digit path segment or whole query value answers the 404 of an unrouted address. OpenPairings exempts the FIDE lookup, which answers "no match" itself. Router-walking junk test in both. |
| OpenResults | Same, in player history, overlay and broadcast pages. | Bounded parses. |
| OpenPairings | TRF import raised on malformed files (unknown side markers, invalid UTF-8 in names). | Player names scrubbed, unknown markers skipped; test of malformed files. |
| Alnasl | PGN page: boards chosen by hand were overwritten when the page re-matched. | Hand choices are kept; automatic ones follow the match. |
| Alnasl | Simple mode showed things Full mode only could do. | PR 135. |
| Arkab | LiveChess game files were read once a second and moves found together were spaced 300 ms. | Stat every 100 ms, read on change; 150 ms spacing (PR 42). |

## Open, not fixed

- OpenResults accepts a snapshot whose leaves have the wrong type. Opt-in
  `:fuzz` test (`mix test --include fuzz`) shows it.
- `lichess_api` has never been run against the real Lichess; the `lichess_url`
  setting is hidden.
- PGN `[%clk]` is read as h:m:s only.
- SWAR import logs crashes but rescues them.
- Maintainability: `pairings_live.ex` (13.8k lines), `tournaments.ex` (10k),
  `tournament_html.ex` (5k) are too big to reason about; split them.
- OpenPairings has three tests failing on main already (rating-list report,
  SWAR import without FIDE id, upload still arriving).

## Not covered

JSON bodies of the bridge socket and API endpoints, and the hardware drivers,
were not fuzzed.
