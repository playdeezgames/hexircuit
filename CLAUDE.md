# CLAUDE.md

**Hexircuit** is Poips! (`/home/yermom/git/poips`) on a hex grid: turn six-sided pipe tiles until every one lights up from the source. Odin compiled to `js_wasm32`, on a 2D canvas. Copied from Poips! on December 25, 2026; a fix in one may be wanted in the other.

`DESIGN.md` says what the user decided and what the agent filled in. The vault at `/home/yermom/git/bok-of-splorr/splorr/` holds the standing rules for all SPLORR!! games; read its `Home.md` first. The game note is `Games/Hexircuit.md`.

## Commands

```bash
tools/test.sh            # rules natively, then a wasm type check
tools/build.sh [--size]  # wasm build into build/web
tools/pages.sh           # size build copied into docs/ for GitHub Pages; never commits or pushes
```

## Layout

- `game/`: rules and state, no JS. Pipe arms are bits, clockwise from north-east; `DX` depends on whether the row is odd.
- `src/web/main.odin` (`#+build js`): the camera, six-sided blocks, picking tiles, HUD and saving.
- `web/index.html`: drawing calls, sounds (in the order of `game.Sound`) and input (as `game.Command`).
- The browser pane throttles frames: `memory.exports.qa_advance(secs)` steps and draws, `press(cmd)` sends a command, `qa_nearly_solve()` leaves one tile wrong with the cursor on it (E then wins).

## Rules

- On GitHub Pages since December 26, 2026: https://playdeezgames.github.io/hexircuit/ (public repo, `main` `/docs`). To update it run `tools/pages.sh`, commit `docs/` and push, on the user's word. No itch.io page or booking.
- Never `git push` or ship unless the user says so.
- In page copy it is a "Metaphor", never a "Game".
