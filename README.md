# Circinus

**Close the circuit.** A premium pipe-rotation puzzle for iOS, built with SpriteKit.
Tap tiles to rotate them 90° and connect every pipe into one sealed circuit — or,
in later levels, route coloured energy from sources to sinks through diodes,
mixers, fragile tiles, quantum-linked groups and superposed tiles.

## Architecture

The game is a small, dependency-free SpriteKit app. Every module is a plain
Swift file in `Circinus/`; there are no external packages.

```
GameViewController        App shell: scene routing (Menu → LevelSelect → Game),
 ├─ MenuScene             level pack loading, progress persistence callbacks
 ├─ LevelSelectScene      Scrollable level grid with dual star ratings (M/E)
 └─ GameScene             Play field: HUD, touch handling, undo, hints,
     │                    win sequence, overlays (tutorial/collapse/confirm)
     ├─ TileNode          One grid cell: geometry (TileType), behaviour
     │                    (TileRole), rotation state, all tile-local visuals
     ├─ PuzzleSolver      Pure board evaluation (3 passes, see below)
     ├─ LevelLoader       levels.json → LevelData/TileData (Codable)
     ├─ MoveTrace         Append-only per-attempt action log
     ├─ ChoreographyAnalyzer  Post-win "Elegance" scoring from the MoveTrace
     ├─ TutorialOverlay   First-run 5-step onboarding
     └─ SoundManager      Synthesized SFX via AVAudioEngine (no asset files)
```

### Core model

* **`TileType`** — geometry only: `end`, `straight`, `corner`, `tee`, `cross`,
  `empty`. Each declares `canonicalConnections` (faces exposed at rotation 0).
* **`TileRole`** — behaviour, orthogonal to geometry:
  * `normal` — plain connective tile (legacy behaviour).
  * `source(side:color:)` / `sink(side:required:)` — §1/§2 energy endpoints.
    When any sink exists, the win condition becomes "all sinks satisfied"
    instead of the legacy single-closed-loop rule.
  * `mixer` — 4-way junction that mixes inbound colours (red ⊕ blue = purple).
  * `fragile(limit:)` — §4 shatters after too many rotations.
  * `diode` — §5 conducts one way only (canonical bottom→top; rotates with
    the tile). Topology sees both faces; directionality is enforced in the
    solver's flow pass.
  * `superposed(stateA:stateB:collapsed:pickedB:)` — §6 exists in two
    rotation states at once until the player long-presses to collapse it.
* **`quantumGroup`** — §3 tag; all tiles sharing a tag rotate atomically.

### Solver (PuzzleSolver)

Runs after every move (debounced 0.2 s):

1. **Topology** — adjacency edges where both tiles expose the shared face via
   `effectiveConnections`; dangling faces mark tiles *leaky*.
2. **Flow** — worklist fixed-point colour propagation from sources; mixers
   combine colours, colour collisions on plain wires flag *shorts*, diodes
   drop backwards flow (recorded in `blockedDiodes` for the rejection pulse).
3. **Goal** — sinks present: all satisfied + no leaks/shorts. No sinks:
   legacy "every non-empty tile in one connected component".

Uncollapsed superposed tiles cause branching over all 2^N state
combinations (design contract: N ≤ 4; the branching set is clamped in
release builds).

### Level format (levels.json)

```json
{ "type": "straight", "rotation": 1, "locked": false,
  "role": "diode", "quantumGroup": "g1", "fragileLimit": 3 }
```

`rotation` is the **solution** rotation; the scene scrambles non-locked tiles
at load to a rotation whose connection set differs from the solution (exact
rotation for diodes, since direction matters). Role strings:
`diode`, `mixer`, `fragile`, `source:<side>:<color>`, `sink:<side>:<color>`,
`superposed:<A>:<B>`.

### Scoring & persistence

* **Moves stars** (gold): ≤ par → 3★, ≤ 2×par → 2★, else 1★. Hints cost +2 moves.
* **Elegance stars** (blue): `ChoreographyAnalyzer` detects mirrored pairs,
  palindromic rotation runs, rhythmic cadence and contiguous closing paths in
  the `MoveTrace`; points map to 1–3★.
* Progress lives in `UserDefaults` (`level_N_stars`, `level_N_best`,
  `cho_pts_N`, `cho_stars_N`); a level unlocks when its predecessor has ≥ 1★.

### Design rules the code relies on

* `TileNode` visuals are drawn in **local space** so the node's `zRotation`
  carries overlays (diode arrow, flow pulse, ghosts) to world space with no
  per-rotation bookkeeping.
* `rotate()` refuses input while animating and for locked/broken tiles —
  callers must check `isRotatable` **before** pushing undo entries or
  counting moves.
* `TileRole.superposed` holds the game's only mutable enum payload; the sole
  authorised mutation point is `TileNode.collapseSuperposition(toB:)`.
* Tile nodes are pooled in `GameScene.tilePool` across scenes;
  `resetForRecycling` must clear **all** per-level state (including
  `zPosition`, role overlays and energy tint).

## Building

Open `Circinus.xcodeproj` in Xcode and run the `Circinus` scheme on an iOS
simulator or device. CI builds and tests on every push/PR to `main`
(`.github/workflows/ios.yml`).
