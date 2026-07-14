import SpriteKit
import UIKit

// MARK: - UIColor+Lerp

extension UIColor {

    /// Linearly interpolate RGB components toward a target color.
    func lerp(to target: UIColor, t: CGFloat) -> UIColor {
        var r1: CGFloat = 0, g1: CGFloat = 0, b1: CGFloat = 0, a1: CGFloat = 0
        var r2: CGFloat = 0, g2: CGFloat = 0, b2: CGFloat = 0, a2: CGFloat = 0
        getRed(&r1, green: &g1, blue: &b1, alpha: &a1)
        target.getRed(&r2, green: &g2, blue: &b2, alpha: &a2)
        let p = max(0, min(1, t))
        return UIColor(red:   r1 + (r2 - r1) * p,
                       green: g1 + (g2 - g1) * p,
                       blue:  b1 + (b2 - b1) * p,
                       alpha: a1 + (a2 - a1) * p)
    }
}

// MARK: - ConnectionSide

enum ConnectionSide: String, Codable, CaseIterable {
    case top, right, bottom, left

    var opposite: ConnectionSide {
        switch self {
        case .top:    return .bottom
        case .bottom: return .top
        case .left:   return .right
        case .right:  return .left
        }
    }

    var rotatedCW: ConnectionSide {
        switch self {
        case .top:    return .right
        case .right:  return .bottom
        case .bottom: return .left
        case .left:   return .top
        }
    }
}

// MARK: - TileType

enum TileType: String, Codable {
    case end
    case straight
    case corner
    case tee
    case cross
    case empty

    var canonicalConnections: Set<ConnectionSide> {
        switch self {
        case .end:      return [.top]
        case .straight: return [.top, .bottom]
        case .corner:   return [.top, .right]
        case .tee:      return [.top, .right, .bottom]
        case .cross:    return [.top, .right, .bottom, .left]
        case .empty:    return []
        }
    }
}

// MARK: - EnergyColor
//
// Directional energy is tagged with a colour. `.none` represents either an
// un-energised pipe (before the solver has propagated flow into it) or a
// structural-only tile that can carry any colour transparently.
//
// Mixing follows simple subtractive-style rules: red ⊕ blue = purple.
// Purple is an absorbing state — once a path is saturated, it stays purple.

enum EnergyColor: String, Codable {
    case none
    case red
    case blue
    case purple

    /// Combine two flows meeting at a node (a Mixer, or an accidental
    /// collision at a non-mixer tile — the latter will be flagged as a
    /// short-circuit by the solver).
    static func mix(_ a: EnergyColor, _ b: EnergyColor) -> EnergyColor {
        switch (a, b) {
        case (.none, let x), (let x, .none):   return x
        case let (x, y) where x == y:          return x
        case (.red, .blue), (.blue, .red):     return .purple
        default:                               return .purple  // saturated
        }
    }

    /// Design note: these hues are intentionally high-saturation so colour-
    /// blind players can still distinguish purple from red/blue by value.
    var uiColor: UIColor {
        switch self {
        case .none:   return TileNode.colorIdle
        case .red:    return UIColor(red: 0.95, green: 0.28, blue: 0.35, alpha: 1)
        case .blue:   return UIColor(red: 0.30, green: 0.58, blue: 1.00, alpha: 1)
        case .purple: return UIColor(red: 0.74, green: 0.32, blue: 0.92, alpha: 1)
        }
    }
}

// MARK: - TileRole
//
// Role is orthogonal to geometry (TileType). Any geometry can be fragile,
// any geometry can be quantum-linked, etc. The four new mechanics plug in
// here so level authors can compose them freely.

enum TileRole: Equatable {
    /// Plain connective tile — the legacy behaviour.
    case normal

    /// Emits `color` energy out of `side` (canonical, i.e. at rotation 0).
    /// Sources are typically authored as locked `.end` tiles.
    case source(side: ConnectionSide, color: EnergyColor)

    /// Consumes energy and requires `required` colour to arrive at `side`.
    /// Sinks are the win-condition terminals (replaces "single closed loop"
    /// as the goal when any sources are present).
    case sink(side: ConnectionSide, required: EnergyColor)

    /// A 4-way junction that combines all inbound coloured flows and re-
    /// emits their mix on every other face. Geometrically must be `.cross`.
    case mixer

    /// Breaks (becomes non-conducting + visually shattered) after being
    /// rotated more than `limit` times. Forces pre-planning over spinning.
    case fragile(limit: Int)

    /// §5 Diode: conducts energy in one direction only.
    /// Canonical in-face = .bottom, out-face = .top (flows upward at rotation
    /// 0). After N CW rotations both faces rotate accordingly. Topology sees
    /// both faces normally (so neighbours aren't flagged leaky); the solver's
    /// flow pass enforces the one-way constraint.
    ///
    /// Decision forced: the player must orient the diode so current flows
    /// *through* it — a topologically valid but backwards diode leaves the
    /// downstream sink dark. The always-visible arrow overlay makes the
    /// direction unambiguous even before the player taps.
    case diode

    // MARK: §6 Superposition (data-model half — visuals deferred to milestone 1.6)
    //
    // ⚠️  MUTABLE ASSOCIATED VALUE — intentional design exception.
    // This is the ONE place in TileRole where mutable state (collapsed/pickedB)
    // lives inside an enum case. All other roles are fully immutable.  Any future
    // mutation must go through collapseSuperposition(toB:) on TileNode.
    //
    // Geometry contract:
    //   • TileNode.rotationSteps always tracks state A's net rotation.
    //   • stateA / stateB are initial angular offsets (0–3) added on top of
    //     rotationSteps in effectiveConnections so both states advance together
    //     on every CW rotation — rotate() needs no special handling.
    //   • Do NOT combine with .fragile in this milestone; treat the pairing
    //     as undefined behaviour until explicitly designed.
    //
    // JSON encoding:  "superposed:A:B"  (e.g. "superposed:0:2")
    //   A = stateA initial offset (int 0–3)
    //   B = stateB initial offset (int 0–3)
    case superposed(stateA: Int, stateB: Int, collapsed: Bool, pickedB: Bool)

    var isMixer:      Bool { if case .mixer      = self { return true } else { return false } }
    var isSource:     Bool { if case .source     = self { return true } else { return false } }
    var isSink:       Bool { if case .sink       = self { return true } else { return false } }
    var isDiode:      Bool { if case .diode      = self { return true } else { return false } }
    var isSuperposed: Bool { if case .superposed = self { return true } else { return false } }
}

// MARK: - TileNode

final class TileNode: SKNode {

    // MARK: - Colour palette (refined premium palette)

    static let colorIdle      = UIColor(red: 0.38, green: 0.42, blue: 0.56, alpha: 1)
    static let colorConnected = UIColor(red: 0.16, green: 0.85, blue: 0.58, alpha: 1)
    static let colorBG        = UIColor(white: 0.11, alpha: 1)
    static let colorBGStroke  = UIColor(white: 0.22, alpha: 1)
    static let colorAccent    = UIColor(red: 0.35, green: 0.65, blue: 1.0, alpha: 1)
    static let colorGold      = UIColor(red: 1.0, green: 0.80, blue: 0.24, alpha: 1)

    // MARK: - Properties

    let tileType: TileType
    let tileSize: CGFloat
    private(set) var rotationSteps: Int = 0
    private var isAnimating: Bool = false

    private var bgNode: SKShapeNode!
    private var shadowNode: SKShapeNode!
    private var highlightOverlay: SKShapeNode!
    private var pipeNodes: [SKNode] = []
    private var glowNode: SKEffectNode?
    /// §6 Superposition: ghost pipe containers for the two quantum states.
    private var ghostPipeNodes: [SKNode] = []

    /// The rotation that solves the puzzle (from JSON).
    var solutionRotation: Int = 0

    // MARK: New mechanic state (design doc §1–§4)

    /// Role determines directional / colour / fragility behaviour.
    /// Defaults to `.normal` so legacy levels keep working unchanged.
    var role: TileRole = .normal {
        didSet { updateRoleVisuals() }
    }

    /// Opaque tag. Any two tiles sharing a non-nil quantumGroup rotate
    /// together (mechanic §3). Set via level JSON, resolved by GameScene.
    var quantumGroup: String? = nil

    /// Monotonic count of player-initiated rotations this level.
    /// Consulted by the fragile-tile mechanic (§4) and displayed as a
    /// "cracks" meter on fragile tiles.
    private(set) var rotationCount: Int = 0

    /// A broken tile is non-conducting: the solver treats it as if it had
    /// no active connections. Visually shown with a cracked overlay.
    var isBroken: Bool = false {
        didSet {
            guard isBroken != oldValue else { return }
            if isBroken { animateBreak() }
            updateAccessibilityInfo()
        }
    }

    /// Colour currently flowing through this tile, assigned by the solver
    /// on each evaluation pass. Drives pipe tint so the player can read
    /// the live circuit state at a glance.
    var currentEnergy: EnergyColor = .none {
        didSet {
            guard currentEnergy != oldValue else { return }
            applyEnergyTint(animated: true)
        }
    }

    var isLocked: Bool = false {
        didSet {
            updateAccessibilityInfo()
        }
    }

    var isConnected: Bool = false {
        didSet {
            guard isConnected != oldValue else { return }
            animateConnectionChange()
            updateAccessibilityInfo()
        }
    }

    /// §2 Sink satisfaction: set by GameScene from SolveResult.satisfiedSinks.
    /// Fires a one-shot gold celebration pulse on the rising edge only, so
    /// repeated solver passes don't re-trigger the animation.
    var isSinkSatisfied: Bool = false {
        didSet {
            guard isSinkSatisfied != oldValue else { return }
            if isSinkSatisfied { showSinkSatisfiedPulse() }
        }
    }

    // MARK: Derived mechanic queries

    /// Rotation budget remaining before this fragile tile shatters.
    /// `nil` means the tile is not fragile.
    var rotationsRemaining: Int? {
        if case .fragile(let limit) = role {
            return max(0, limit - rotationCount)
        }
        return nil
    }

    /// §5 Diode: in/out faces in world-space for the current rotationSteps.
    /// Canonical: inFace = .bottom, outFace = .top (flows "upward" at rot 0).
    /// Only meaningful when role == .diode; safe to call on any tile.
    var diodeFaces: (inFace: ConnectionSide, outFace: ConnectionSide) {
        var inf:  ConnectionSide = .bottom
        var outf: ConnectionSide = .top
        for _ in 0..<(rotationSteps % 4) {
            inf  = inf.rotatedCW
            outf = outf.rotatedCW
        }
        return (inFace: inf, outFace: outf)
    }

    // MARK: §6 Superposition collapse
    //
    // ⚠️  This is the authorised mutation point for the superposed associated
    // value.  No other code should write to `.superposed` directly.
    //
    // After collapse, effectiveConnections returns only the chosen state.
    // Subsequent player rotations still apply (rotationSteps keeps advancing),
    // so the collapsed tile behaves like a normal tile fixed to one shape.
    //
    // toB = false → collapse to state A (the canonical rotationSteps angle)
    // toB = true  → collapse to state B (rotationSteps + stored stateB offset)
    func collapseSuperposition(toB: Bool) {
        guard case .superposed(let a, let b, false, _) = role else { return }
        // Bake the chosen state's angular offset into rotationSteps so the
        // canonical pipeNodes (rendered at rotationSteps) visually match the
        // collapsed connections without needing any separate rotation animation.
        let offset = toB ? b : a
        rotationSteps = (rotationSteps + offset) % 4
        zRotation = -CGFloat(rotationSteps) * .pi / 2
        // Zero both stored offsets — they are now encoded in rotationSteps.
        // effectiveConnections for collapsed state uses (chosen + rotationSteps)
        // where chosen will be 0, giving connectionsAt(rotationSteps). ✓
        role = .superposed(stateA: 0, stateB: 0, collapsed: true, pickedB: toB)
    }

    /// Connections this tile actually participates in after accounting for
    /// its role. Broken tiles conduct nothing; sources/sinks only expose
    /// their single declared face. This is what the solver must consult,
    /// not the raw `activeConnections`.
    var effectiveConnections: Set<ConnectionSide> {
        if isBroken { return [] }
        switch role {
        case .source(let side, _), .sink(let side, _):
            // Apply current rotation to the canonical side.
            var s = side
            for _ in 0..<(rotationSteps % 4) { s = s.rotatedCW }
            return [s]
        case .normal, .mixer, .fragile, .diode:
            // §5 Diode: exposes both geometric faces for topology so neither
            // neighbour is flagged leaky. Directionality is a flow property
            // enforced by PuzzleSolver Pass 2, not a topology property.
            return activeConnections
        case .superposed(let a, let b, let collapsed, let pickedB):
            // §6 Superposition: uncollapsed → union of both state rotations.
            // Collapsed → single chosen state's connections.
            // rotationSteps advances both states equally (they stay at fixed
            // angular offset relative to each other on every CW rotation).
            if collapsed {
                let chosen = pickedB ? b : a
                return connectionsAt(rotation: chosen + rotationSteps)
            } else {
                return connectionsAt(rotation: a + rotationSteps)
                    .union(connectionsAt(rotation: b + rotationSteps))
            }
        }
    }

    /// Pure computed property — NEVER store connections in a mutable var
    var activeConnections: Set<ConnectionSide> {
        connectionsAt(rotation: rotationSteps)
    }

    /// Connections for an arbitrary rotation value.
    func connectionsAt(rotation: Int) -> Set<ConnectionSide> {
        tileType.canonicalConnections.reduce(into: Set<ConnectionSide>()) { result, side in
            var s = side
            for _ in 0..<(rotation % 4) { s = s.rotatedCW }
            result.insert(s)
        }
    }

    /// Whether the tile is at a rotation that produces the same connections as the solution.
    ///
    /// §5 Diode exception: a straight diode at rotation 1 and 3 exposes the same
    /// two faces but conducts in opposite directions, so connection-set equality
    /// is not enough — diodes require an exact rotation match. Without this the
    /// hint system considers a backwards diode "correct" and never flags it.
    var isCorrectlyRotated: Bool {
        if role.isDiode {
            return (rotationSteps % 4) == (solutionRotation % 4)
        }
        return activeConnections == connectionsAt(rotation: solutionRotation)
    }

    /// True when the tile can accept a player rotation right now.
    /// GameScene must consult this BEFORE pushing an undo entry or counting
    /// a move: `rotate()` silently drops the request while `isAnimating`
    /// (without calling its completion), and no-ops for locked/broken tiles.
    var isRotatable: Bool {
        !isAnimating && !isLocked && !isBroken && tileType != .empty
    }

    // MARK: - Init

    init(type: TileType, size: CGFloat, initialRotation: Int) {
        self.tileType = type
        self.tileSize = size
        super.init()

        self.rotationSteps = initialRotation % 4
        self.isUserInteractionEnabled = false
        self.isLocked = false

        buildVisuals()

        // Apply initial rotation silently (no animation)
        self.zRotation = -CGFloat(rotationSteps) * .pi / 2

        updateAccessibilityInfo()
    }

    required init?(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    // MARK: - Visual construction

    private func buildVisuals() {
        let pipeW = tileSize * 0.22
        let halfTile = tileSize / 2
        let cornerR: CGFloat = 10

        if tileType == .empty {
            // Invisible node to hold space but draw nothing.
            // Still needed to populate `bgNode` for fallback refs although alpha is zero
            bgNode = SKShapeNode(rectOf: CGSize(width: tileSize - 3, height: tileSize - 3), cornerRadius: cornerR)
            bgNode.alpha = 0
            addChild(bgNode)

            // Needs highlightOverlay and shadowNode internally for press states
            highlightOverlay = SKShapeNode(rectOf: CGSize(width: tileSize - 3, height: tileSize - 3), cornerRadius: cornerR)
            highlightOverlay.alpha = 0
            addChild(highlightOverlay)

            shadowNode = SKShapeNode(rectOf: CGSize(width: tileSize - 3, height: tileSize - 3), cornerRadius: cornerR)
            shadowNode.alpha = 0
            addChild(shadowNode)
            return
        }

        // Drop shadow
        shadowNode = SKShapeNode(rectOf: CGSize(width: tileSize - 3, height: tileSize - 3), cornerRadius: cornerR)
        shadowNode.fillColor = UIColor(white: 0.0, alpha: 0.35)
        shadowNode.strokeColor = .clear
        shadowNode.zPosition = -1
        shadowNode.position = CGPoint(x: 2, y: -2)
        addChild(shadowNode)

        // Background tile
        bgNode = SKShapeNode(rectOf: CGSize(width: tileSize - 3, height: tileSize - 3), cornerRadius: cornerR)
        bgNode.fillColor = TileNode.colorBG
        bgNode.strokeColor = TileNode.colorBGStroke
        bgNode.lineWidth = 1.0
        bgNode.zPosition = 0
        addChild(bgNode)

        // Inner subtle gradient border (top highlight for depth)
        let innerHL = SKShapeNode(rectOf: CGSize(width: tileSize - 7, height: tileSize - 7), cornerRadius: cornerR - 2)
        innerHL.fillColor = .clear
        innerHL.strokeColor = UIColor(white: 1.0, alpha: 0.04)
        innerHL.lineWidth = 1.0
        innerHL.zPosition = 0.5
        addChild(innerHL)

        // Highlight overlay
        highlightOverlay = SKShapeNode(rectOf: CGSize(width: tileSize - 3, height: tileSize - 3), cornerRadius: cornerR)
        highlightOverlay.fillColor = UIColor.white.withAlphaComponent(0.18)
        highlightOverlay.strokeColor = .clear
        highlightOverlay.alpha = 0
        highlightOverlay.zPosition = 5
        addChild(highlightOverlay)

        // Hub circle at centre (slightly larger for premium feel)
        let hub = SKShapeNode(circleOfRadius: pipeW * 0.72)
        hub.fillColor = TileNode.colorIdle
        hub.strokeColor = .clear
        hub.zPosition = 2
        hub.name = "pipe"
        addChild(hub)
        pipeNodes.append(hub)

        // Arms for each canonical connection
        let armLen = halfTile
        for side in tileType.canonicalConnections {
            // Arm rectangle with rounded ends
            let arm = SKShapeNode(rectOf: CGSize(width: pipeW, height: armLen), cornerRadius: pipeW * 0.15)
            arm.fillColor = TileNode.colorIdle
            arm.strokeColor = .clear
            arm.zPosition = 1
            arm.name = "pipe"

            // Cap circle at tip
            let cap = SKShapeNode(circleOfRadius: pipeW * 0.52)
            cap.fillColor = TileNode.colorIdle
            cap.strokeColor = .clear
            cap.zPosition = 2
            cap.name = "pipe"

            switch side {
            case .top:
                arm.position = CGPoint(x: 0, y: armLen / 2)
                cap.position = CGPoint(x: 0, y: armLen)
            case .bottom:
                arm.position = CGPoint(x: 0, y: -armLen / 2)
                cap.position = CGPoint(x: 0, y: -armLen)
            case .right:
                arm.position = CGPoint(x: armLen / 2, y: 0)
                arm.zRotation = .pi / 2
                cap.position = CGPoint(x: armLen, y: 0)
            case .left:
                arm.position = CGPoint(x: -armLen / 2, y: 0)
                arm.zRotation = .pi / 2
                cap.position = CGPoint(x: -armLen, y: 0)
            }

            addChild(arm)
            addChild(cap)
            pipeNodes.append(arm)
            pipeNodes.append(cap)
        }
    }

    // MARK: - Rotation

    func rotate(completion: (() -> Void)? = nil) {
        guard !isAnimating else { return }
        // Broken / locked tiles are rotation-inert.
        guard !isBroken, !isLocked else { completion?(); return }

        // §4 Overload: fragile tiles refuse rotations past their limit —
        // the *attempted* rotation is what shatters them. Design choice:
        // we let the attempt happen and then break on the way out, so the
        // player sees the move they just made was the fatal one.
        isAnimating = true
        rotationSteps = (rotationSteps + 1) % 4
        rotationCount += 1

        // Haptic feedback
        let generator = UIImpactFeedbackGenerator(style: .light)
        generator.impactOccurred()

        // Sound
        SoundManager.shared.playRotate()

        // 1. Rotate 90° CW (negative in SpriteKit)
        let rotAction = SKAction.rotate(byAngle: -.pi / 2, duration: 0.16)
        rotAction.timingMode = .easeInEaseOut

        // 2. Scale bounce on bgNode (snappy premium feel)
        let bounceDown = SKAction.scale(to: 0.90, duration: 0.05)
        let bounceUp   = SKAction.scale(to: 1.05, duration: 0.07)
        let bounceBack = SKAction.scale(to: 1.0, duration: 0.06)
        let bounce = SKAction.sequence([bounceDown, bounceUp, bounceBack])

        // 3. White flash on highlight overlay
        let flashIn  = SKAction.fadeAlpha(to: 0.8, duration: 0.03)
        let flashOut = SKAction.fadeAlpha(to: 0.0, duration: 0.13)
        let flash = SKAction.sequence([flashIn, flashOut])

        // 4. Background pulse with smooth lerp
        let bgBase = TileNode.colorBG
        let bgBright = UIColor(white: 0.16, alpha: 1)
        let pulseColor = SKAction.customAction(withDuration: 0.16) { [weak self] _, time in
            guard let self = self else { return }
            let progress = time / 0.16
            if progress < 0.5 {
                self.bgNode.fillColor = bgBase.lerp(to: bgBright, t: progress * 2)
            } else {
                self.bgNode.fillColor = bgBright.lerp(to: bgBase, t: (progress - 0.5) * 2)
            }
        }

        // 5. Shadow squish during rotation
        let shadowSquish = SKAction.sequence([
            SKAction.moveTo(y: -1, duration: 0.05),
            SKAction.moveTo(y: -2, duration: 0.11)
        ])

        // Run all together
        self.run(rotAction)
        bgNode.run(bounce)
        highlightOverlay.run(flash)
        bgNode.run(pulseColor)
        shadowNode.run(shadowSquish)

        // Completion after rotation finishes
        self.run(SKAction.sequence([
            SKAction.wait(forDuration: 0.16),
            SKAction.run { [weak self] in
                guard let self = self else { return }
                self.isAnimating = false

                // §4 Overload evaluation: if we have blown the budget,
                // break the tile now. Setting isBroken triggers the
                // shatter animation via didSet.
                if case .fragile(let limit) = self.role, self.rotationCount > limit {
                    self.isBroken = true
                }

                self.updateAccessibilityInfo()
                completion?()
            }
        ]))
    }

    // MARK: - New mechanic visuals & helpers

    /// Tint every pipe segment to reflect the current energy colour.
    /// Called by the didSet on `currentEnergy` whenever the solver
    /// re-evaluates the board.
    private func applyEnergyTint(animated: Bool) {
        guard !isBroken else { return }
        let target = currentEnergy == .none
            ? (isConnected ? TileNode.colorConnected : TileNode.colorIdle)
            : currentEnergy.uiColor

        for node in pipeNodes {
            guard let shape = node as? SKShapeNode else { continue }
            if animated {
                let from = shape.fillColor
                shape.run(SKAction.customAction(withDuration: 0.22) { n, elapsed in
                    guard let s = n as? SKShapeNode else { return }
                    s.fillColor = from.lerp(to: target, t: CGFloat(elapsed / 0.22))
                })
            } else {
                shape.fillColor = target
            }
        }

        // §5 Diode: keep the directional flow pulse in sync with the live
        // energy state. Pulse speed/colour shift between idle and active so
        // the blocked-vs-conducting distinction is visually unambiguous —
        // no GameScene wiring required.
        if role.isDiode { refreshDiodePulse() }
    }

    /// Refresh all role-specific overlays after a role assignment.
    /// Called by the `role.didSet` observer. Safe to call multiple times.
    private func updateRoleVisuals() {
        // Remove previous diode overlays and superposition ghosts.
        childNode(withName: "diodeArrow")?.removeFromParent()
        childNode(withName: "diodePulse")?.removeFromParent()
        removeGhostPipes()

        if role.isDiode {
            addChild(buildDiodeArrow())
            refreshDiodePulse()
        }

        // §6 Superposition: two ghost overlays when uncollapsed.
        if case .superposed(let a, let b, let collapsed, _) = role, !collapsed {
            // Hide the main pipes — both ghost layers carry the visual instead.
            for node in pipeNodes { node.alpha = 0.0 }
            // Phase-offset the two pulses by 1 s (half of the 2 s cycle) so
            // one ghost brightens as the other dims — the alternating signal
            // that makes the "double-exposed" state unambiguous.
            buildSuperposedGhost(stateOffset: a, phaseOffset: 0.0)
            buildSuperposedGhost(stateOffset: b, phaseOffset: 1.0)
        } else {
            // Collapsed or any non-superposed role — restore main pipe alpha.
            for node in pipeNodes { node.alpha = 1.0 }
        }
    }

    private func removeGhostPipes() {
        for ghost in ghostPipeNodes { ghost.removeFromParent() }
        ghostPipeNodes.removeAll()
    }

    /// Build one ghost pipe layer for `stateOffset` rotations beyond the
    /// tile's current `rotationSteps`. The ghost lives in local space; the
    /// tile's own `zRotation` carries it to world space, so it automatically
    /// advances with every player rotation (no special handling in rotate()).
    private func buildSuperposedGhost(stateOffset: Int, phaseOffset: TimeInterval) {
        guard tileType != .empty else { return }

        let pipeW  = tileSize * 0.22
        let halfT  = tileSize / 2
        let armLen = halfT
        let lavender = UIColor(red: 0.72, green: 0.60, blue: 1.0, alpha: 1)

        let ghost = SKNode()
        ghost.name      = "superposedGhost"
        ghost.zPosition = 1.5
        // Angular offset relative to the tile's own zRotation. Because the
        // tile rotates as a unit, this offset is preserved on every CW step.
        ghost.zRotation = -CGFloat(stateOffset) * .pi / 2

        // Hub
        let hub = SKShapeNode(circleOfRadius: pipeW * 0.72)
        hub.fillColor   = lavender
        hub.strokeColor = .clear
        ghost.addChild(hub)

        // Arms + caps for each canonical connection
        for side in tileType.canonicalConnections {
            let arm = SKShapeNode(rectOf: CGSize(width: pipeW, height: armLen),
                                  cornerRadius: pipeW * 0.15)
            arm.fillColor   = lavender
            arm.strokeColor = .clear

            let cap = SKShapeNode(circleOfRadius: pipeW * 0.52)
            cap.fillColor   = lavender
            cap.strokeColor = .clear

            switch side {
            case .top:
                arm.position = CGPoint(x: 0, y: armLen / 2)
                cap.position = CGPoint(x: 0, y: armLen)
            case .bottom:
                arm.position = CGPoint(x: 0, y: -armLen / 2)
                cap.position = CGPoint(x: 0, y: -armLen)
            case .right:
                arm.position    = CGPoint(x: armLen / 2, y: 0)
                arm.zRotation   = .pi / 2
                cap.position    = CGPoint(x: armLen, y: 0)
            case .left:
                arm.position    = CGPoint(x: -armLen / 2, y: 0)
                arm.zRotation   = .pi / 2
                cap.position    = CGPoint(x: -armLen, y: 0)
            }
            ghost.addChild(arm)
            ghost.addChild(cap)
        }

        ghost.alpha = 0.55
        addChild(ghost)
        ghostPipeNodes.append(ghost)

        // Slow brightness oscillation (2 s cycle). phaseOffset staggers the
        // two ghosts so they alternate rather than pulse in sync.
        let pulse = SKAction.repeatForever(SKAction.sequence([
            SKAction.fadeAlpha(to: 0.35, duration: 1.0),
            SKAction.fadeAlpha(to: 0.70, duration: 1.0)
        ]))
        if phaseOffset > 0 {
            ghost.run(SKAction.sequence([
                SKAction.wait(forDuration: phaseOffset),
                pulse
            ]))
        } else {
            ghost.run(pulse)
        }
    }

    /// §5 Diode: a semi-transparent arrowhead drawn in *local* space pointing
    /// from canonical in-face (.bottom) toward out-face (.top). Because the
    /// tile rotates as a whole via `zRotation`, this single upward arrow
    /// always displays the live flow direction without needing updates on
    /// each rotation. The arrow is always visible (not just when energised)
    /// so the player can read the diode direction on a dark/unconnected tile.
    private func buildDiodeArrow() -> SKNode {
        let container = SKNode()
        container.name = "diodeArrow"
        container.zPosition = 3     // above pipe arms (z 1–2), below highlight (z 5)

        let sz = tileSize
        // Proportional sizing: comfortably readable at the smallest tile size
        // used in levels.json (50pt) and not oversized at 95pt.
        let headH:  CGFloat = sz * 0.22
        let headW:  CGFloat = sz * 0.16
        let stemH:  CGFloat = sz * 0.10
        let stemW:  CGFloat = sz * 0.06
        // Shift the whole arrow up slightly so the stem base clears the hub.
        let offsetY: CGFloat = sz * 0.04

        // Arrowhead triangle: apex up, base below.
        let headPath = CGMutablePath()
        headPath.move(to:     CGPoint(x: 0,          y: offsetY + stemH + headH))
        headPath.addLine(to:  CGPoint(x: -headW / 2, y: offsetY + stemH))
        headPath.addLine(to:  CGPoint(x:  headW / 2, y: offsetY + stemH))
        headPath.closeSubpath()

        let head = SKShapeNode(path: headPath)
        head.fillColor   = UIColor(white: 1.0, alpha: 0.72)
        head.strokeColor = .clear
        container.addChild(head)

        // Stem below the arrowhead.
        let stem = SKShapeNode(rectOf: CGSize(width: stemW, height: stemH),
                               cornerRadius: stemW * 0.3)
        stem.fillColor   = UIColor(white: 1.0, alpha: 0.72)
        stem.strokeColor = .clear
        stem.position    = CGPoint(x: 0, y: offsetY + stemH / 2)
        container.addChild(stem)

        return container
    }

    /// §5 Diode — visual ambiguity fix: directional flow pulse.
    ///
    /// Replaces (or removes) the "diodePulse" child node to reflect the
    /// current `currentEnergy` state. Always removes the old node first so
    /// the method is safe to call on every energy-state transition.
    ///
    /// **Why motion beats a static arrow (Gestalt §5 fix):**
    /// Gestalt's Law of Prägnanz makes the brain lock onto the dominant
    /// "straight pipe" interpretation before examining overlays. A moving
    /// dot is *preattentive* — processed before form — so it bypasses that
    /// suppression entirely. The dot travels from in-face → out-face in
    /// *local* space (bottom→top at rotation 0). The tile's own `zRotation`
    /// carries the animation into world space, so no recomputation is needed
    /// on each rotation step.
    ///
    /// **Dark-board degradation:** when `currentEnergy == .none` the pulse
    /// runs at α=0.28, dim but visible, satisfying design rule §3
    /// (every hidden state has a visual tell).
    ///
    /// **Colour-blind safety:** the signal is entirely shape + motion.
    /// The dot's tint mirrors the pipe colour but is redundant — direction
    /// is encoded purely by movement, not hue.
    ///
    /// **ReduceMotion respect:** when the system accessibility flag is set,
    /// the dot is placed statically at mid-travel so direction is still
    /// legible without animation.
    private func refreshDiodePulse() {
        // Always remove the previous pulse node first so a role change or
        // isBroken transition leaves the tile clean.
        childNode(withName: "diodePulse")?.removeFromParent()
        guard role.isDiode, !isBroken else { return }

        // Pulse parameters shift between idle (dark) and active (energised)
        // states so the visual difference is immediately readable.
        let pulseColor: UIColor
        let baseAlpha:  CGFloat
        let cycleDur:   TimeInterval
        if currentEnergy != .none {
            pulseColor = currentEnergy.uiColor
            baseAlpha  = 0.85
            cycleDur   = 0.55   // faster when live — reinforces active flow
        } else {
            pulseColor = UIColor(white: 1.0, alpha: 1)
            baseAlpha  = 0.28
            cycleDur   = 1.05   // slow idle pulse — readable, not distracting
        }

        let container = SKNode()
        container.name      = "diodePulse"
        container.zPosition = 3.5   // between arrow (z 3) and highlight (z 5)

        let dotRadius: CGFloat = tileSize * 0.055
        let dot = SKShapeNode(circleOfRadius: dotRadius)
        dot.fillColor   = pulseColor.withAlphaComponent(baseAlpha)
        dot.strokeColor = .clear
        container.addChild(dot)

        // Travel path in local space: just below the hub → near the arm tip.
        // Proportional offsets stay within the pipe channel at all tile sizes
        // used in levels.json (50 pt … 95 pt).
        let startY: CGFloat = -(tileSize * 0.10)   // just below hub
        let endY:   CGFloat =   tileSize * 0.38    // near out-face arm tip
        let travel  = endY - startY

        dot.position = CGPoint(x: 0, y: startY)
        dot.alpha    = 0

        // Respect system-level reduce-motion preference: place the dot
        // statically at mid-travel so direction remains legible without
        // requiring motion perception.
        if UIAccessibility.isReduceMotionEnabled {
            dot.position = CGPoint(x: 0, y: startY + travel * 0.5)
            dot.alpha    = baseAlpha * 0.75
            addChild(container)
            return
        }

        // Animate: fade in as dot leaves hub, fade out as it nears the tip.
        let fadeSeq = SKAction.sequence([
            SKAction.fadeAlpha(to: baseAlpha, duration: cycleDur * 0.20),
            SKAction.fadeAlpha(to: baseAlpha, duration: cycleDur * 0.55),
            SKAction.fadeAlpha(to: 0,         duration: cycleDur * 0.25)
        ])
        let moveUp  = SKAction.moveBy(x: 0, y: travel, duration: cycleDur)
        let animate = SKAction.group([moveUp, fadeSeq])
        // [weak dot] breaks the retain cycle: dot → action closure → dot.
        let reset   = SKAction.run { [weak dot] in
            dot?.position = CGPoint(x: 0, y: startY)
            dot?.alpha    = 0
        }
        dot.run(SKAction.repeatForever(SKAction.sequence([animate, reset])))

        addChild(container)
    }

    /// Shatter feedback for fragile tiles that exceeded their rotation
    /// budget. Pipes dim, a crack overlay appears, haptic thumps, and the
    /// tile stops accepting input (guarded by `isBroken` in `rotate`).
    private func animateBreak() {
        SoundManager.shared.playBreak()
        let heavy = UIImpactFeedbackGenerator(style: .heavy)
        heavy.impactOccurred()

        // §5+§4 future composition (fragile diode): kill the flow pulse
        // immediately so the shattered state reads cleanly.
        childNode(withName: "diodePulse")?.removeFromParent()

        // Dim pipes to a muted grey.
        let dead = UIColor(white: 0.28, alpha: 1)
        for node in pipeNodes {
            if let shape = node as? SKShapeNode {
                shape.run(SKAction.customAction(withDuration: 0.25) { n, t in
                    guard let s = n as? SKShapeNode else { return }
                    s.fillColor = (s.fillColor).lerp(to: dead, t: CGFloat(t / 0.25))
                })
            }
        }

        // Crack overlay — simple two-stroke X that reads well at small sizes.
        let crack = SKShapeNode()
        let path = CGMutablePath()
        let h = tileSize * 0.4
        path.move(to: CGPoint(x: -h, y: -h * 0.4))
        path.addLine(to: CGPoint(x: h * 0.2, y: h * 0.1))
        path.addLine(to: CGPoint(x: -h * 0.1, y: h * 0.4))
        path.move(to: CGPoint(x: h * 0.4, y: -h))
        path.addLine(to: CGPoint(x: -h * 0.1, y: -h * 0.1))
        path.addLine(to: CGPoint(x: h * 0.3, y: h * 0.3))
        crack.path = path
        crack.strokeColor = UIColor(white: 0.92, alpha: 0.9)
        crack.lineWidth = 2.2
        crack.zPosition = 6
        crack.alpha = 0
        crack.name = "crackOverlay"
        addChild(crack)
        crack.run(SKAction.fadeAlpha(to: 0.85, duration: 0.18))

        // One-shot jolt.
        run(SKAction.sequence([
            SKAction.rotate(byAngle: 0.08, duration: 0.04),
            SKAction.rotate(byAngle: -0.16, duration: 0.06),
            SKAction.rotate(byAngle: 0.08, duration: 0.04)
        ]))
    }

    /// §3 Quantum link: rotate every tile in `group` as a single atomic
    /// action. Called by GameScene when the player taps any member of the
    /// group. Exposed as a static utility so the scene doesn't need to
    /// know how individual TileNodes animate.
    static func rotateQuantumGroup(_ group: [TileNode], completion: (() -> Void)? = nil) {
        guard !group.isEmpty else { completion?(); return }
        // Gate on the "slowest" member so callers get one completion.
        var remaining = group.count
        for t in group {
            t.rotate {
                remaining -= 1
                if remaining == 0 { completion?() }
            }
        }
    }

    /// Set rotation directly without animation (for undo)
    func setRotation(_ steps: Int) {
        rotationSteps = steps % 4
        self.zRotation = -CGFloat(rotationSteps) * .pi / 2
        updateAccessibilityInfo()
    }

    // MARK: - Press state feedback

    func applyPressState() {
        bgNode.run(SKAction.scale(to: 0.94, duration: 0.06), withKey: "press")
        shadowNode.run(SKAction.group([
            SKAction.moveTo(x: 1, duration: 0.06),
            SKAction.moveTo(y: -1, duration: 0.06)
        ]), withKey: "pressShadow")
        highlightOverlay.run(SKAction.fadeAlpha(to: 0.12, duration: 0.06), withKey: "pressHL")
    }

    func releasePressState() {
        bgNode.run(SKAction.scale(to: 1.0, duration: 0.06), withKey: "press")
        shadowNode.run(SKAction.group([
            SKAction.moveTo(x: 2, duration: 0.06),
            SKAction.moveTo(y: -2, duration: 0.06)
        ]), withKey: "pressShadow")
        highlightOverlay.run(SKAction.fadeAlpha(to: 0.0, duration: 0.06), withKey: "pressHL")
    }

    // MARK: - Hint pulse

    func showHintPulse() {
        let border = SKShapeNode(rectOf: CGSize(width: tileSize - 1, height: tileSize - 1), cornerRadius: 10)
        border.fillColor = .clear
        border.strokeColor = TileNode.colorAccent
        border.lineWidth = 3.0
        border.zPosition = 6
        border.alpha = 0
        addChild(border)

        let pulse = SKAction.sequence([
            SKAction.fadeAlpha(to: 1.0, duration: 0.15),
            SKAction.fadeAlpha(to: 0.2, duration: 0.25),
            SKAction.fadeAlpha(to: 1.0, duration: 0.15),
            SKAction.fadeAlpha(to: 0.2, duration: 0.25),
            SKAction.fadeAlpha(to: 1.0, duration: 0.15),
            SKAction.fadeOut(withDuration: 0.3)
        ])
        border.run(pulse) {
            border.removeFromParent()
        }
    }

    /// §5 Diode — pedagogical rejection pulse.
    ///
    /// Fired by GameScene when the solver records this diode in
    /// `SolveResult.blockedDiodes` (energy arrived at the outFace and was
    /// dropped). Three simultaneous signals:
    ///
    ///   1. Amber border flash — colour-coded warning on the tile perimeter.
    ///   2. Expanding burst ring at the canonical inFace tip (local y = −halfTile).
    ///      Because the animation lives in *local* space, `zRotation` carries
    ///      it to the correct world-space entry face automatically.
    ///   3. bgNode scale clench — tactile "blocked by a barrier" feel without
    ///      shifting the tile's grid position.
    ///
    /// One-shot (no repeat). Safe to call repeatedly — each call is
    /// independent (uses withKey to cancel any in-flight instance).
    func showRejectionPulse() {
        guard role.isDiode, !isBroken else { return }

        let amber = UIColor(red: 1.0, green: 0.55, blue: 0.10, alpha: 1)

        // 1. Amber border flash on bgNode stroke.
        let flashIn  = SKAction.customAction(withDuration: 0.20) { [weak self] _, elapsed in
            guard let self = self else { return }
            let t = CGFloat(elapsed / 0.20)
            self.bgNode.strokeColor = TileNode.colorBGStroke.lerp(to: amber, t: t)
        }
        let flashOut = SKAction.customAction(withDuration: 0.30) { [weak self] _, elapsed in
            guard let self = self else { return }
            let t = CGFloat(elapsed / 0.30)
            self.bgNode.strokeColor = amber.lerp(to: TileNode.colorBGStroke, t: t)
        }
        bgNode.run(SKAction.sequence([flashIn, flashOut]), withKey: "rejectionBorder")

        // 2. Expanding ring at the canonical inFace tip (local-space y = −halfTile).
        //    The ring stays in local space; zRotation maps it to world-space inFace.
        let ring = SKShapeNode(circleOfRadius: tileSize * 0.10)
        ring.fillColor   = .clear
        ring.strokeColor = amber.withAlphaComponent(0.85)
        ring.lineWidth   = 1.8
        ring.position    = CGPoint(x: 0, y: -tileSize / 2)
        ring.zPosition   = 6
        ring.name        = "rejectionRing"
        addChild(ring)

        let expand = SKAction.scale(to: 2.4, duration: 0.38)
        expand.timingMode = .easeOut
        ring.run(SKAction.group([expand, SKAction.fadeOut(withDuration: 0.38)])) {
            ring.removeFromParent()
        }

        // 3. bgNode scale clench: tile briefly "resists" the blocked energy.
        bgNode.run(SKAction.sequence([
            SKAction.scale(to: 0.95, duration: 0.06),
            SKAction.scale(to: 1.03, duration: 0.06),
            SKAction.scale(to: 1.00, duration: 0.05)
        ]), withKey: "rejectionClench")

        SoundManager.shared.playBlocked()
    }

    /// §1 Short circuit: two different colours collided on this plain wire.
    /// Red border flash + horizontal jitter. One-shot; `withKey` cancels any
    /// in-flight instance so repeated solver passes stay clean.
    func showShortPulse() {
        guard !isBroken else { return }

        let danger = UIColor(red: 0.98, green: 0.25, blue: 0.30, alpha: 1)

        let flashIn = SKAction.customAction(withDuration: 0.15) { [weak self] _, elapsed in
            guard let self = self else { return }
            self.bgNode.strokeColor = TileNode.colorBGStroke.lerp(to: danger, t: CGFloat(elapsed / 0.15))
        }
        let flashOut = SKAction.customAction(withDuration: 0.35) { [weak self] _, elapsed in
            guard let self = self else { return }
            self.bgNode.strokeColor = danger.lerp(to: TileNode.colorBGStroke, t: CGFloat(elapsed / 0.35))
        }
        bgNode.run(SKAction.sequence([flashIn, flashOut]), withKey: "shortBorder")

        bgNode.run(SKAction.sequence([
            SKAction.moveBy(x: -3, y: 0, duration: 0.035),
            SKAction.moveBy(x: 6, y: 0, duration: 0.035),
            SKAction.moveBy(x: -6, y: 0, duration: 0.035),
            SKAction.moveBy(x: 3, y: 0, duration: 0.035)
        ]), withKey: "shortJitter")

        SoundManager.shared.playShort()
    }

    /// §2 Sink celebration: gold expanding ring + brief stroke glow when the
    /// sink first receives its required colour. Fired by the rising edge of
    /// `isSinkSatisfied`.
    func showSinkSatisfiedPulse() {
        let ring = SKShapeNode(rectOf: CGSize(width: tileSize - 3, height: tileSize - 3),
                               cornerRadius: 10)
        ring.fillColor   = .clear
        ring.strokeColor = TileNode.colorGold.withAlphaComponent(0.85)
        ring.lineWidth   = 2.5
        ring.zPosition   = 6
        addChild(ring)

        let expand = SKAction.scale(to: 1.45, duration: 0.45)
        expand.timingMode = .easeOut
        ring.run(SKAction.group([expand, SKAction.fadeOut(withDuration: 0.45)])) {
            ring.removeFromParent()
        }

        let strokeFrom = TileNode.colorGold.withAlphaComponent(0.8)
        bgNode.run(SKAction.customAction(withDuration: 0.5) { [weak self] _, elapsed in
            guard let self = self else { return }
            self.bgNode.strokeColor = strokeFrom.lerp(to: TileNode.colorBGStroke, t: CGFloat(elapsed / 0.5))
        }, withKey: "sinkGlow")

        SoundManager.shared.playConnect()
    }

    // MARK: - Connection animation

    private func animateConnectionChange() {
        let fromColor = isConnected ? TileNode.colorIdle : TileNode.colorConnected
        let targetColor = isConnected ? TileNode.colorConnected : TileNode.colorIdle
        let dur: TimeInterval = 0.22

        // Staggered colour sweep with smooth RGB lerp
        for (index, node) in pipeNodes.enumerated() {
            let delay = Double(index) * 0.02
            node.run(SKAction.sequence([
                SKAction.wait(forDuration: delay),
                SKAction.customAction(withDuration: dur) { node, elapsed in
                    if let shape = node as? SKShapeNode {
                        let t = CGFloat(elapsed / dur)
                        shape.fillColor = fromColor.lerp(to: targetColor, t: t)
                    }
                }
            ]))
        }

        // Glow ring on connection
        if isConnected {
            SoundManager.shared.playConnect()

            let glowSize = tileSize - 3
            let glow = SKShapeNode(rectOf: CGSize(width: glowSize, height: glowSize), cornerRadius: 10)
            glow.fillColor = .clear
            glow.strokeColor = TileNode.colorConnected.withAlphaComponent(0.5)
            glow.lineWidth = 3.0
            glow.zPosition = 4
            glow.setScale(1.0)
            glow.alpha = 0.9
            addChild(glow)

            let expand = SKAction.scale(to: 1.35, duration: 0.35)
            expand.timingMode = .easeOut
            let fadeOut = SKAction.fadeOut(withDuration: 0.35)
            glow.run(SKAction.group([expand, fadeOut])) {
                glow.removeFromParent()
            }

            // Tile bg stroke glow with smooth lerp
            let strokeFrom = TileNode.colorConnected.withAlphaComponent(0.6)
            let strokeTo = TileNode.colorBGStroke
            let strokeAnim = SKAction.customAction(withDuration: 0.4) { [weak self] _, elapsed in
                guard let self = self else { return }
                let t = CGFloat(elapsed / 0.4)
                self.bgNode.strokeColor = strokeFrom.lerp(to: strokeTo, t: t)
            }
            bgNode.run(strokeAnim)
        } else {
            bgNode.strokeColor = TileNode.colorBGStroke
        }
    }

    // MARK: - Accessibility

    private func updateAccessibilityInfo() {
        isAccessibilityElement = true
        accessibilityTraits = .button
        let connState = isConnected ? "connected" : "not connected"
        if case .superposed(_, _, let collapsed, _) = role, !collapsed {
            accessibilityLabel = "\(tileType.rawValue) tile, superposed, double tap to rotate, long press to collapse, \(connState)"
            accessibilityHint = "Long press to collapse to one state"
        } else {
            accessibilityLabel = "\(tileType.rawValue) tile, rotation \(rotationSteps) of 4, \(connState)"
            accessibilityHint = !isLocked ? "Double tap to rotate" : "Locked tile"
        }
    }

    // MARK: - Node recycling

    /// Reset tile state for reuse without rebuilding the node tree.
    func resetForRecycling(rotation: Int, solutionRotation sol: Int) {
        solutionRotation = sol
        isConnected = false
        isSinkSatisfied = false
        isAnimating = false
        rotationSteps = rotation % 4
        zRotation = -CGFloat(rotationSteps) * .pi / 2
        alpha = 1
        setScale(1)
        // A hinted tile is elevated to z 145 by the hint spotlight; the pool
        // is static across scenes, so the elevation must be cleared here.
        zPosition = 0
        isLocked = false

        // Reset new mechanic state (§1–§5).
        // Note: setting role = .normal triggers updateRoleVisuals() via didSet,
        // which removes the diode arrow and diodePulse overlays. crackOverlay
        // is separate (added by animateBreak, not role-driven) so it needs
        // its own explicit removal.
        // §6 Superposition: remove ghost overlays and restore pipe alpha before
        // setting role = .normal (which would also call updateRoleVisuals, but
        // removeGhostPipes is idempotent so the double-call is safe).
        removeGhostPipes()
        for node in pipeNodes { node.alpha = 1.0 }

        role = .normal
        quantumGroup = nil
        rotationCount = 0
        isBroken = false
        currentEnergy = .none
        childNode(withName: "crackOverlay")?.removeFromParent()

        for node in pipeNodes {
            if let shape = node as? SKShapeNode {
                shape.fillColor = TileNode.colorIdle
            }
        }
        bgNode.fillColor = TileNode.colorBG
        bgNode.strokeColor = TileNode.colorBGStroke
        bgNode.setScale(1.0)
        shadowNode.position = CGPoint(x: 2, y: -2)
        highlightOverlay.alpha = 0

        updateAccessibilityInfo()
    }
}
