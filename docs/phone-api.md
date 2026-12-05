# Phone API

What an arbiter's phone app (Manubrium) uses to number, link and repair the
boards of a hall without a browser. JSON over the same address and port as
the site, under `/api/phone/v1`. The box has to let other machines in (Setup,
Access), like for a browser.

Code: `AlnaslWeb.PhoneController` (who gets in), `AlnaslWeb.PhoneState` (what
is shown), `AlnaslWeb.PhoneActions` (what is changed).

## Rules

- Every `POST` and `DELETE` says `Content-Type: application/json`, also with an
  empty `{}`. Otherwise `415`: a web page elsewhere cannot send these with a
  form.
- No cookie, no CSRF token, no loopback exemption. All but the first two calls
  carry `Authorization: Bearer <token>`.
- `Accept-Language: en` or `nl` picks the language of the sentences; anything
  else gets the box's.
- The connection is the hall's own network, plain HTTP, as the site is.

## Getting in

`GET /api/phone/v1` (no token):

    {"api": 1, "app": "alnasl", "name": "...", "version": "...", "sign_in": "pin"}

`sign_in` is `pin` on a box with no accounts and `code` on one with accounts.

`POST /session` with `{"pin": "..."}` or `{"code": "..."}` answers `201
{"token": "..."}`. The code is the last part of the sign-in link in the QR on
Setup: good once, for five minutes. Errors: `401` `wrong_pin`, `pin_needed`,
`bad_code`; `429` `wait` with `Retry-After`. PINs are counted by the same
`Alnasl.DoorGuard` as at the door.

A token lasts at most 30 days. A PIN token is void when the PIN changes or
accounts are made; an account token when the account signs out or changes its
password. `DELETE /session` signs out.

## Reading

`GET /state`:

- `boards`: each as in the board link's `tables` (`board`, `name`, `table`,
  `serial`, `round`, `board_no`, `connected`, `state`, `flipped`, `alarms`,
  `draft`, `guessed_plies`, `fen`, `last_move`, `white_ms`, `black_ms`,
  `running`) and `id`, `enabled`, `driver`, `tournament`, `linked`,
  `game_status`, `game_no`, `result`, `official`, `suggestion`, `paused`,
  `pairing_flag`, `move_missing`, `missing[{square,text,ack}]`,
  `start_wrong{findings,startable}`, `no_clock`, `clock_check`, `white`,
  `black`, `notes`.
- `tournaments`: `id`, `name`, `linked`, `round`, `remote_round`, `no_clock`,
  `pairings[{board,label,white,black,result,board_id}]`,
  `changes[{board_no,was,now,adoptable}]`,
  `checks[{level,tone,text,board_id}]`.
- `walk`: numbering by touch, `null` when none runs: `next`, `first`,
  `skipped`, `total`, `done[{board_id,table,name,serial}]` newest first.
- `last_touch`: `{board_id, ms_ago}`, the board somebody just touched.
- `may`: `change`, `add_boards`.

`GET /boards/:id` adds `plies[{san,flags}]`, `start_fen` and
`games[{game_no,status,result,plies}]`.

`GET /boards/:id/alternatives?ply=n`: `{ply, from, to, current, options}`.

`GET /ports`: `{serial, ports[{port,description,used_by}]}`.

## Changing

Each is a button of the site and asks the same permission. `200 {"ok": true,
"message": "..."}` (the message only when there is something to say).

Actions on a game may carry `game_no`, the game the phone was looking at; if
the board is on another by now: `409` `changed`, and nothing happens.

`POST /boards/:id/<action>`:

| action | body |
|---|---|
| `link` | `board_no`, `round` (default: the tournament's), `move` |
| `unlink`, `restart`, `flip`, `back_to_table`, `read_as_loop`, `delete` | |
| `table` | `table_no` (1 to 9999, or `null`) |
| `rename` | `name` |
| `enable` | `on` |
| `resync`, `undo`, `start_from_board`, `dismiss_missing`, `turn_clock`, `missing_ack`, `play_without`, `reopen`, `adopt_pairing`, `set_aside` | |
| `type_moves` | `moves` (text) |
| `edit_move` | `ply`, `san` |
| `set_fen` | `fen` |
| `new_game` | `kind`: `auto`, `extra`, `replace` |
| `pause` | `paused` |
| `draft` | `do`: `accept` or `dismiss`; `draft` (its id) |
| `choose` | `ply`, `moves` (one of the `options`) |
| `result` | `result`: `1-0`, `0-1`, `1/2-1/2`, `*` |
| `end_here` | `keep` (moves that stay); answers `removed` and `undo` |
| `put_back` | `undo`, as `end_here` gave it (an hour) |
| `send_this` | `game` (its number) |

`link` without `move: true` onto a board number another board feeds answers
`409 {"error": "occupied", "by": "<its name>"}`.

`POST /tournaments/:id/<action>`: `start_round {round}`, `follow`,
`no_clock {on}`, `refresh`, `adopt_all_pairings`,
`assign_tables {from, to}` (`from: null` takes the range away).

`POST /hall/<action>`: `number_in_order {first, tournament}`, `clear_remaps`,
`swap {a, b}`, `walk {do: start|undo|skip|stop, first}`,
`add_board {port, name}`, `add_code {code}` (an OpenPairings connect code; it
is a secret and appears in no answer and no log).

## Errors

`{"error": code, "message": sentence}`. `401 unauthorized`, `403 forbidden`,
`404 not_found`, `415 json_only`, `422 bad_args`, `409` for the rest
(`refused`, `changed`, `not_running`, `no_game`, `not_guessed`, `occupied`).

## Not here

The box's own business stays in the browser: the PIN, other machines, updates,
tracker timings, accounts and halls, bridges, deleting a game, PGN files,
recordings, fair play.

With accounts, a phone acts in the hall the account looked at last.
