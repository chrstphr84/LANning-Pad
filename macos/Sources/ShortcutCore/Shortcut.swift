// Shortcut model and trigger detection, free of AppKit so it can be unit-tested.

public enum ModifierKind: String, Codable, CaseIterable, Sendable {
    // Declared in the order macOS displays them: ⌃⌥⇧⌘.
    case control, option, shift, command

    public var symbol: String {
        switch self {
        case .control: "⌃"
        case .option: "⌥"
        case .shift: "⇧"
        case .command: "⌘"
        }
    }
}

public enum Side: String, Codable, Sendable {
    case left, right
}

public struct Shortcut: Codable, Equatable, Sendable {
    public enum Trigger: String, Codable, CaseIterable, Sendable {
        case press, doubleTap, tripleTap, longPress

        public var title: String {
            switch self {
            case .press: "Press"
            case .doubleTap: "Double-tap"
            case .tripleTap: "Triple-tap"
            case .longPress: "Long press"
            }
        }

        var taps: Int {
            switch self {
            case .press, .longPress: 1
            case .doubleTap: 2
            case .tripleTap: 3
            }
        }
    }

    /// nil for a modifier-only shortcut, such as double-tapping ⌘.
    public var keyCode: UInt16?
    public var keyLabel: String?
    /// Each modifier in the shortcut and the side it was recorded with.
    public var modifiers: [ModifierKind: Side]
    /// When false, either side of each modifier matches.
    public var sideSpecific: Bool
    public var trigger: Trigger

    public init(keyCode: UInt16?, keyLabel: String?, modifiers: [ModifierKind: Side],
                sideSpecific: Bool = false, trigger: Trigger = .press) {
        self.keyCode = keyCode
        self.keyLabel = keyLabel
        self.modifiers = modifiers
        self.sideSpecific = sideSpecific
        self.trigger = trigger
    }

    public var isModifierOnly: Bool { keyCode == nil }

    /// Carbon hot keys can only do a plain press of a key with either-side modifiers.
    public var needsEventTap: Bool { trigger != .press || isModifierOnly || sideSpecific }

    /// The modifiers in display order, each with its side when sides matter.
    public var modifierGlyphs: [(symbol: String, side: Side?)] {
        ModifierKind.allCases.compactMap { kind in
            modifiers[kind].map { (kind.symbol, sideSpecific ? $0 : nil) }
        }
    }

    /// Plain-text form for menus: "⌃⌥⌘L", or with sides "R⌥" and "L⌃ L⌘ J".
    public var keys: String {
        if !sideSpecific { return modifierGlyphs.map(\.symbol).joined() + (keyLabel ?? "") }
        let mods = modifierGlyphs.map { ($0.side == .right ? "R" : "L") + $0.symbol }
        return (mods + [keyLabel].compactMap { $0 }).joined(separator: " ")
    }

    /// Keys plus trigger, for menus: "⌃⌥⌘L", "Double-tap Right ⌥", "Hold ⌘K".
    public var summary: String {
        switch trigger {
        case .press: keys
        case .doubleTap: "Double-tap \(keys)"
        case .tripleTap: "Triple-tap \(keys)"
        case .longPress: "Hold \(keys)"
        }
    }
}

/// Which modifiers are down, per side, decoded from CGEventFlags' raw value.
public struct ModifierState: Equatable, Sendable {
    public var held: [ModifierKind: Set<Side>] = [:]

    // Device-dependent bits (IOKit's NX_DEVICE*KEYMASK) say which side is down;
    // the device-independent bits say the modifier is down at all.
    private static let bits: [(ModifierKind, independent: UInt64, left: UInt64, right: UInt64)] = [
        (.control, 0x40000, 0x1, 0x2000),
        (.option, 0x80000, 0x20, 0x40),
        (.shift, 0x20000, 0x2, 0x4),
        (.command, 0x100000, 0x8, 0x10),
    ]

    public init(flags: UInt64) {
        for (kind, any, left, right) in Self.bits where flags & any != 0 {
            var sides: Set<Side> = []
            if flags & left != 0 { sides.insert(.left) }
            if flags & right != 0 { sides.insert(.right) }
            held[kind] = sides // empty = down, side unknown (some keyboards don't report it)
        }
    }

    public init(_ held: [ModifierKind: Set<Side>]) { self.held = held }

    public var isEmpty: Bool { held.isEmpty }

    /// Exactly the shortcut's modifiers are down; with sides, exactly the recorded side of each.
    public func matches(_ s: Shortcut) -> Bool {
        guard Set(held.keys) == Set(s.modifiers.keys) else { return false }
        guard s.sideSpecific else { return true }
        return s.modifiers.allSatisfy { kind, side in held[kind] == [side] }
    }

    /// Every held modifier is part of the shortcut (true while releasing it).
    func isSubset(of s: Shortcut) -> Bool { Set(held.keys).isSubset(of: Set(s.modifiers.keys)) }
}

public enum KeyEvent: Sendable {
    case keyDown(code: UInt16, flags: UInt64, isRepeat: Bool, time: Double)
    case keyUp(code: UInt16, time: Double)
    case flagsChanged(flags: UInt64, time: Double)
}

/// Turns a stream of key events into "fire" calls for one shortcut.
///
/// - Key shortcuts: each non-repeat keyDown of the key with exactly the right
///   modifiers is a hit. Taps must follow within `tapInterval`; any other key resets.
/// - Modifier-only shortcuts: a tap is pressing exactly the shortcut's modifiers and
///   releasing them all within `holdDelay`, with no key or extra modifier in between,
///   so ⌘C never counts as a tap of ⌘. The gap is measured from release to next press.
/// - Long press fires after `holdDelay` of holding, unless anything changes first.
public final class ShortcutDetector {
    public var shortcut: Shortcut? { didSet { reset() } }
    public var tapInterval: Double = 0.35
    public var holdDelay: Double = 0.5
    public var onFire: () -> Void = {}

    private let schedule: (Double, @escaping () -> Void) -> Void
    private var taps = 0
    private var lastTap = -Double.infinity  // time of the last hit (keys) or release (modifiers)
    private var holdGeneration = 0
    private var holdPending = false
    // Modifier-only state.
    private var candidateStart: Double?
    private var candidateDirty = false
    private var candidateContinues = false

    /// `schedule(delay, work)` runs work after delay seconds (DispatchQueue in the app, a fake clock in tests).
    public init(schedule: @escaping (Double, @escaping () -> Void) -> Void) {
        self.schedule = schedule
    }

    public func reset() {
        taps = 0
        lastTap = -.infinity
        cancelHold()
        candidateStart = nil
        candidateDirty = false
    }

    public func handle(_ e: KeyEvent) {
        guard let s = shortcut else { return }
        if s.isModifierOnly { handleModifierOnly(e, s) } else { handleKey(e, s) }
    }

    private func handleKey(_ e: KeyEvent, _ s: Shortcut) {
        switch e {
        case let .keyDown(code, flags, isRepeat, time):
            if isRepeat { return }
            guard code == s.keyCode, ModifierState(flags: flags).matches(s) else {
                taps = 0
                cancelHold()
                return
            }
            hit(s, at: time)
        case let .keyUp(code, _):
            if code == s.keyCode { cancelHold() }
        case let .flagsChanged(flags, _):
            if holdPending && !ModifierState(flags: flags).matches(s) { cancelHold() }
        }
    }

    private func handleModifierOnly(_ e: KeyEvent, _ s: Shortcut) {
        switch e {
        case .keyDown:
            // Typing, or a modifier+key shortcut: not a tap, and it breaks a tap sequence.
            candidateDirty = true
            taps = 0
            cancelHold()
        case .keyUp:
            break
        case let .flagsChanged(flags, time):
            let state = ModifierState(flags: flags)
            if state.matches(s) {
                if candidateStart == nil {
                    candidateStart = time
                    candidateDirty = false
                    candidateContinues = time - lastTap <= tapInterval
                    if s.trigger == .longPress { startHold() }
                }
            } else if state.isEmpty {
                if let start = candidateStart, !candidateDirty, s.trigger != .longPress, time - start < holdDelay {
                    countTap(s, continues: candidateContinues, at: time)
                }
                candidateStart = nil
                cancelHold()
            } else if candidateStart != nil {
                cancelHold()
                // Letting go of the shortcut's modifiers one by one is fine; adding another isn't.
                if !state.isSubset(of: s) { candidateDirty = true }
            }
        }
    }

    private func hit(_ s: Shortcut, at time: Double) {
        if s.trigger == .longPress {
            startHold()
            return
        }
        countTap(s, continues: time - lastTap <= tapInterval, at: time)
    }

    private func countTap(_ s: Shortcut, continues: Bool, at time: Double) {
        taps = continues ? taps + 1 : 1
        lastTap = time
        if taps >= s.trigger.taps {
            taps = 0
            lastTap = -.infinity
            onFire()
        }
    }

    private func startHold() {
        holdGeneration += 1
        holdPending = true
        let generation = holdGeneration
        schedule(holdDelay) { [weak self] in
            guard let self, self.holdPending, self.holdGeneration == generation else { return }
            self.holdPending = false
            self.onFire()
        }
    }

    private func cancelHold() {
        holdPending = false
        holdGeneration += 1
    }
}

/// Decides which key events an active event tap should keep from other apps: the shortcut's
/// own key presses, so the app in front doesn't play its alert sound for a key it doesn't use.
/// Modifier-only shortcuts aren't blocked; modifier presses alone don't make that sound.
public final class KeyBlocker {
    public var shortcut: Shortcut? { didSet { blocking = false } }
    private var blocking = false // the matching keyDown was blocked, so block its keyUp too

    public init(shortcut: Shortcut? = nil) { self.shortcut = shortcut }

    public func shouldBlock(_ e: KeyEvent) -> Bool {
        guard let s = shortcut, let code = s.keyCode else { return false }
        switch e {
        case let .keyDown(c, flags, _, _):
            guard c == code else { return false }
            blocking = ModifierState(flags: flags).matches(s)
            return blocking
        case let .keyUp(c, _):
            guard c == code, blocking else { return false }
            blocking = false
            return true
        case .flagsChanged:
            return false
        }
    }
}
