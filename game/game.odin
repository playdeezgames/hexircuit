// Rules and state for Hexircuit: Poips! on hexes. Turn the six-sided tiles until every one connects to the
// source. No JS here; the browser layer in src/web draws it in wireframe 3D and routes input.
package game

import "core:math/bits"

// Board sizes offered on the title (columns by rows), as in Poips!. Every other row sits half a tile right.
SIZES := [3][2]int{{8, 6}, {12, 9}, {16, 12}}
MAX_W :: 16
MAX_H :: 12
MAX_CELLS :: MAX_W * MAX_H

// Pipe directions as bits, clockwise. The tiles stand on a point, so none faces straight north.
SIDES :: 6
TURN_DEG :: 360 / SIDES
NE :: u8(1)
E :: u8(2)
SE :: u8(4)
SW :: u8(8)
W :: u8(16)
NW :: u8(32)
DX := [2][SIDES]int{{0, 1, 0, -1, -1, -1}, {1, 1, 1, 0, -1, 0}} // from an even row, from an odd one
DZ := [SIDES]int{-1, 0, 1, 1, 0, -1}

Cell :: struct {
	mask:   u8, // the pipe arms it has now
	sol:    u8, // the arms in the generated maze (one solution)
	locked: bool,
	lit:    bool,
	spin:   f32, // degrees still to turn in the picture (the turn animates; the mask already changed)
}

Phase :: enum u8 {
	Title,
	Play,
	Won,
}

// Order matches the page's command constants (web/index.html).
Command :: enum u8 {
	Up,
	Down,
	Left,
	Right,
	Turn, // clockwise
	Back, // anticlockwise
	Lock,
	New,
}

// Order matches SOUNDS in web/index.html.
Sound :: enum u8 {
	Step,
	Bump,
	Turn,
	Lock,
	Unlock,
	Won,
	Deal,
	Connect,
}

NOTE_SECS :: 3.0
SPIN_SPEED :: 600 // degrees a second

Game :: struct {
	phase:     Phase,
	size:      int, // index into SIZES
	w, h:      int, // columns, rows
	cells:     [MAX_CELLS]Cell,
	source:    int,
	cursor:    int,
	moves:     int,
	time:      f32,
	new_armed: bool,
	cleared:   [len(SIZES)]int, // boards cleared at each size, ever (kept by the page)
	best:      [len(SIZES)]f32, // fastest clear in seconds at each size, 0 none (kept by the page)
	new_best:  bool,
	note:      string,
	note_t:    f32,
	rng:       u64,
	sounds:    [16]Sound,
	n_sounds:  int,
}

new_game :: proc(seed: u64, size := 1) -> Game {
	g: Game
	g.rng = seed ~ 0x9e3779b97f4a7c15
	g.size = clamp(size, 0, len(SIZES) - 1)
	new_deal(&g)
	g.phase = .Title
	return g
}

// --- Random numbers (splitmix64; no core:math/rand, see the vault's Gotchas on wasm RNG) ---------

next :: proc(g: ^Game) -> u64 {
	g.rng += 0x9e3779b97f4a7c15
	z := g.rng
	z = (z ~ (z >> 30)) * 0xbf58476d1ce4e5b9
	z = (z ~ (z >> 27)) * 0x94d049bb133111eb
	return z ~ (z >> 31)
}

below :: proc(g: ^Game, n: int) -> int {
	if n <= 1 {return 0}
	return int(next(g) % u64(n)) // modulo in u64: int is 32 bits on wasm
}

// --- Pipes -----------------------------------------------------------------------------------

rotate_cw :: proc(m: u8) -> u8 {return ((m << 1) | (m >> 5)) & 0x3f}
rotate_ccw :: proc(m: u8) -> u8 {return ((m >> 1) | (m << 5)) & 0x3f}

arms :: proc(m: u8) -> int {return int(bits.count_ones(m))}

cell_count :: proc(g: ^Game) -> int {return g.w * g.h}

neighbour :: proc(g: ^Game, i, d: int) -> int {
	z := i / g.w
	x := i % g.w + DX[z % 2][d]
	z += DZ[d]
	if x < 0 || x >= g.w || z < 0 || z >= g.h {return -1}
	return z * g.w + x
}

// Lights every tile joined to the source by arms that meet; returns how many are lit.
relight :: proc(g: ^Game) -> int {
	n := cell_count(g)
	for i in 0 ..< n {g.cells[i].lit = false}
	stack: [MAX_CELLS]int
	stack[0] = g.source
	top := 1
	g.cells[g.source].lit = true
	lit := 1
	for top > 0 {
		top -= 1
		i := stack[top]
		for d in 0 ..< SIDES {
			if g.cells[i].mask & (1 << u8(d)) == 0 {continue}
			j := neighbour(g, i, d)
			if j < 0 || g.cells[j].lit {continue}
			if g.cells[j].mask & (1 << u8((d + 3) % SIDES)) == 0 {continue}
			g.cells[j].lit = true
			lit += 1
			stack[top] = j
			top += 1
		}
	}
	return lit
}

lit_count :: proc(g: ^Game) -> int {
	n := 0
	for i in 0 ..< cell_count(g) {if g.cells[i].lit {n += 1}}
	return n
}

// --- Dealing ---------------------------------------------------------------------------------

// A random spanning tree over the grid (randomised Prim's, as the original's maze generator), so the
// unscrambled board lights every tile.
make_maze :: proc(g: ^Game) {
	n := cell_count(g)
	inside: [MAX_CELLS]bool
	queued: [MAX_CELLS]bool
	frontier: [MAX_CELLS]int
	nf := 0
	for i in 0 ..< n {g.cells[i] = {}}
	add :: proc(g: ^Game, i: int, inside, queued: ^[MAX_CELLS]bool, frontier: ^[MAX_CELLS]int, nf: ^int) {
		inside[i] = true
		for d in 0 ..< SIDES {
			j := neighbour(g, i, d)
			if j >= 0 && !inside[j] && !queued[j] {
				queued[j] = true
				frontier[nf^] = j
				nf^ += 1
			}
		}
	}
	add(g, below(g, n), &inside, &queued, &frontier, &nf)
	for nf > 0 {
		k := below(g, nf)
		i := frontier[k]
		frontier[k] = frontier[nf - 1]
		nf -= 1
		dirs: [SIDES]int
		nd := 0
		for d in 0 ..< SIDES {
			j := neighbour(g, i, d)
			if j >= 0 && inside[j] {
				dirs[nd] = d
				nd += 1
			}
		}
		d := dirs[below(g, nd)]
		j := neighbour(g, i, d)
		g.cells[i].sol |= 1 << u8(d)
		g.cells[j].sol |= 1 << u8((d + 3) % SIDES)
		add(g, i, &inside, &queued, &frontier, &nf)
	}
}

new_deal :: proc(g: ^Game) {
	g.w, g.h = SIZES[g.size][0], SIZES[g.size][1]
	n := cell_count(g)
	make_maze(g)
	g.source = below(g, n)
	for {
		for i in 0 ..< n {
			c := &g.cells[i]
			c.mask = c.sol
			c.locked = arms(c.sol) == SIDES // a star looks the same every way, so it starts locked (as the original)
			if c.locked {continue}
			// Every other tile starts facing the wrong way, as in Poips!: one to five turns, and one more
			// for a pipe that looks right again before it has gone all the way round.
			for _ in 0 ..< 1 + below(g, SIDES - 1) {c.mask = rotate_cw(c.mask)}
			if c.mask == c.sol {c.mask = rotate_cw(c.mask)}
		}
		if relight(g) < n {break}
	}
	g.phase = .Play
	g.cursor = g.source
	g.moves, g.time = 0, 0
	g.new_armed = false
	g.new_best = false
	g.note, g.note_t = "", 0
}

// --- Commands --------------------------------------------------------------------------------

sound :: proc(g: ^Game, s: Sound) {
	if g.n_sounds < len(g.sounds) {
		g.sounds[g.n_sounds] = s
		g.n_sounds += 1
	}
}

take_sounds :: proc(g: ^Game) -> []Sound {
	n := g.n_sounds
	g.n_sounds = 0
	return g.sounds[:n]
}

say :: proc(g: ^Game, s: string) {
	g.note, g.note_t = s, NOTE_SECS
}

// Picks a board size on the title; a new size deals a fresh board behind the title.
choose_size :: proc(g: ^Game, want: int) {
	size := clamp(want, 0, len(SIZES) - 1)
	if size == g.size {return}
	g.size = size
	new_deal(g)
	g.phase = .Title
	sound(g, .Step)
}

press :: proc(g: ^Game, cmd: Command) {
	switch g.phase {
	case .Title:
		#partial switch cmd {
		case .Left, .Up:
			choose_size(g, g.size - 1)
		case .Right, .Down:
			choose_size(g, g.size + 1)
		case .Turn, .Back, .Lock:
			g.phase = .Play
			sound(g, .Deal)
		}
		return
	case .Won:
		#partial switch cmd {
		case .Turn, .Lock:
			new_deal(g)
			sound(g, .Deal)
		case .New, .Back:
			new_deal(g)
			g.phase = .Title
			sound(g, .Step)
		}
		return
	case .Play:
	}
	if cmd != .New {g.new_armed = false}
	switch cmd {
	case .Up: // straight up is north-east from an even row and north-west from an odd one
		move_cursor(g, 0 if g.cursor / g.w % 2 == 0 else 5)
	case .Right:
		move_cursor(g, 1)
	case .Down:
		move_cursor(g, 2 if g.cursor / g.w % 2 == 0 else 3)
	case .Left:
		move_cursor(g, 4)
	case .Turn:
		turn(g, g.cursor, true)
	case .Back:
		turn(g, g.cursor, false)
	case .Lock:
		toggle_lock(g, g.cursor)
	case .New:
		if g.new_armed || g.moves == 0 {
			new_deal(g)
			g.phase = .Title
			sound(g, .Step)
		} else {
			g.new_armed = true
			sound(g, .Bump)
			say(g, "Press N again to give up this board.")
		}
	}
}

move_cursor :: proc(g: ^Game, d: int) {
	j := neighbour(g, g.cursor, d)
	if j < 0 {
		sound(g, .Bump)
		return
	}
	g.cursor = j
	sound(g, .Step)
}

turn :: proc(g: ^Game, i: int, clockwise: bool) {
	if i < 0 || i >= cell_count(g) {return}
	c := &g.cells[i]
	if c.locked {
		sound(g, .Bump)
		say(g, "Locked. Space unlocks it." if arms(c.mask) < SIDES else "All six ways: turning it changes nothing.")
		return
	}
	before := lit_count(g)
	if clockwise {
		c.mask = rotate_cw(c.mask)
		c.spin -= TURN_DEG
	} else {
		c.mask = rotate_ccw(c.mask)
		c.spin += TURN_DEG
	}
	g.moves += 1
	after_moved(g, before)
}

// Lights up after a change; wins when every tile is lit.
after_moved :: proc(g: ^Game, before: int) {
	lit := relight(g)
	if lit == cell_count(g) {
		win(g)
		return
	}
	sound(g, .Connect if lit > before else .Turn)
}

toggle_lock :: proc(g: ^Game, i: int) {
	if i < 0 || i >= cell_count(g) {return}
	c := &g.cells[i]
	if arms(c.mask) == SIDES {
		sound(g, .Bump)
		say(g, "All six ways: it stays locked.")
		return
	}
	c.locked = !c.locked
	sound(g, .Lock if c.locked else .Unlock)
}

// Points at a tile and turns it (a click); clockwise false turns it left, lock toggles its lock.
click :: proc(g: ^Game, i: int, clockwise: bool, lock: bool) {
	if g.phase != .Play {
		press(g, .Turn)
		return
	}
	if i < 0 || i >= cell_count(g) {return}
	g.new_armed = false
	g.cursor = i
	if lock {
		toggle_lock(g, i)
	} else {
		turn(g, i, clockwise)
	}
}

win :: proc(g: ^Game) {
	g.phase = .Won
	g.cleared[g.size] += 1
	g.new_best = g.best[g.size] == 0 || g.time < g.best[g.size]
	if g.new_best {g.best[g.size] = g.time}
	sound(g, .Won)
}

update :: proc(g: ^Game, dt: f32) {
	if g.phase == .Play {g.time += dt}
	g.note_t = max(0, g.note_t - dt)
	step := SPIN_SPEED * dt
	for i in 0 ..< cell_count(g) {
		c := &g.cells[i]
		if c.spin > 0 {c.spin = max(0, c.spin - step)}
		if c.spin < 0 {c.spin = min(0, c.spin + step)}
	}
}

// The bottom line: what pressing would do now.
status :: proc(g: ^Game) -> string {
	if g.note_t > 0 {return g.note}
	if g.new_armed {return "Press N again to give up this board."}
	if g.cursor < 0 {return ""}
	c := g.cells[g.cursor]
	if arms(c.mask) == SIDES {return "All six ways: it always fits."}
	if c.locked {return "Locked. Space unlocks it."}
	if g.cursor == g.source {return "The source. Q turns it left, E right, Space locks."}
	return "Q turns it left, E turns it right, Space locks it."
}
