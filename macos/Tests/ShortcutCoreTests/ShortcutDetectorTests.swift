import Foundation
import Testing
@testable import ShortcutCore

// CGEventFlags raw values: device-independent bit | side bit.
let cmdL: UInt64 = 0x100000 | 0x8, cmdR: UInt64 = 0x100000 | 0x10
let optL: UInt64 = 0x80000 | 0x20, optR: UInt64 = 0x80000 | 0x40
let ctrlL: UInt64 = 0x40000 | 0x1, shiftL: UInt64 = 0x20000 | 0x2
let kL: UInt16 = 37, kK: UInt16 = 40, kC: UInt16 = 8, kE: UInt16 = 14

/// Drives a detector with a fake clock.
final class Rig {
    var now = 0.0
    var fired = 0
    private var timers: [(at: Double, work: () -> Void)] = []
    let d: ShortcutDetector

    init(_ s: Shortcut) {
        var scheduleRef: ((Double, @escaping () -> Void) -> Void)!
        d = ShortcutDetector(schedule: { scheduleRef($0, $1) })
        scheduleRef = { [unowned self] delay, work in self.timers.append((self.now + delay, work)) }
        d.shortcut = s
        d.onFire = { [unowned self] in self.fired += 1 }
    }

    func wait(_ s: Double) {
        let end = now + s
        while let i = timers.indices.filter({ timers[$0].at <= end }).min(by: { timers[$0].at < timers[$1].at }) {
            let t = timers.remove(at: i)
            now = t.at
            t.work()
        }
        now = end
    }

    func flags(_ f: UInt64) { d.handle(.flagsChanged(flags: f, time: now)) }
    func down(_ code: UInt16, _ f: UInt64 = 0, repeat r: Bool = false) { d.handle(.keyDown(code: code, flags: f, isRepeat: r, time: now)) }
    func up(_ code: UInt16) { d.handle(.keyUp(code: code, time: now)) }

    /// Press and release a key with modifiers held around it.
    func chord(_ code: UInt16, _ f: UInt64, hold: Double = 0.05) {
        flags(f); down(code, f); wait(hold); up(code); flags(0)
    }

    /// Tap modifiers alone.
    func tap(_ f: UInt64, hold: Double = 0.08) { flags(f); wait(hold); flags(0) }
}

let showPad = Shortcut(keyCode: kL, keyLabel: "L", modifiers: [.control: .left, .option: .left, .command: .left])
func with(_ s: Shortcut, _ t: Shortcut.Trigger, sides: Bool = false) -> Shortcut {
    var s = s; s.trigger = t; s.sideSpecific = sides; return s
}
let cmdOnly = Shortcut(keyCode: nil, keyLabel: nil, modifiers: [.command: .left])
let rightOpt = Shortcut(keyCode: nil, keyLabel: nil, modifiers: [.option: .right])

@Suite struct KeyShortcuts {
    @Test func pressFiresOnExactModifiersOnly() {
        let r = Rig(showPad)
        r.chord(kL, ctrlL | optL | cmdL)
        #expect(r.fired == 1)
        r.down(kL, ctrlL | optL | cmdL, repeat: true)
        #expect(r.fired == 1, "key repeat isn't a new press")
        r.chord(kL, ctrlL | cmdL)
        r.chord(kL, ctrlL | optL | cmdL | shiftL)
        #expect(r.fired == 1, "missing or extra modifiers don't match")
    }

    @Test func doubleTapNeedsTwoHitsCloseTogether() {
        let r = Rig(with(showPad, .doubleTap))
        let m = ctrlL | optL | cmdL
        r.chord(kL, m); r.wait(0.1); r.chord(kL, m)
        #expect(r.fired == 1)
        r.wait(1); r.chord(kL, m); r.wait(0.5); r.chord(kL, m)
        #expect(r.fired == 1, "too slow")
        r.wait(1); r.chord(kL, m); r.down(kK, m); r.chord(kL, m)
        #expect(r.fired == 1, "another key in between resets")
    }

    @Test func doubleTapWithModifiersHeldThroughout() {
        let r = Rig(with(showPad, .doubleTap))
        let m = ctrlL | optL | cmdL
        r.flags(m); r.down(kL, m); r.up(kL); r.wait(0.15); r.down(kL, m); r.up(kL); r.flags(0)
        #expect(r.fired == 1)
    }

    @Test func tripleTapFiresOnTheThirdAndStartsOver() {
        let r = Rig(with(showPad, .tripleTap))
        let m = ctrlL | optL | cmdL
        r.chord(kL, m); r.wait(0.1); r.chord(kL, m)
        #expect(r.fired == 0)
        r.wait(0.1); r.chord(kL, m)
        #expect(r.fired == 1)
        r.wait(0.1); r.chord(kL, m)
        #expect(r.fired == 1, "a fourth tap starts a new count")
    }

    @Test func longPressFiresOnlyIfHeld() {
        let s = Shortcut(keyCode: kK, keyLabel: "K", modifiers: [.command: .left], trigger: .longPress)
        let r = Rig(s)
        r.flags(cmdL); r.down(kK, cmdL); r.wait(0.3)
        #expect(r.fired == 0)
        r.wait(0.3)
        #expect(r.fired == 1)
        r.up(kK); r.flags(0)

        r.flags(cmdL); r.down(kK, cmdL); r.wait(0.2); r.up(kK); r.wait(1)
        #expect(r.fired == 1, "released early")
        r.flags(0)
        r.flags(cmdL); r.down(kK, cmdL); r.wait(0.2); r.flags(cmdL | shiftL); r.wait(1)
        #expect(r.fired == 1, "modifiers changed")
    }
}

@Suite struct ModifierOnlyShortcuts {
    @Test func doubleTapCommand() {
        let r = Rig(with(cmdOnly, .doubleTap))
        r.tap(cmdL); r.wait(0.15); r.tap(cmdL)
        #expect(r.fired == 1)
    }

    @Test func gapIsMeasuredFromReleaseToNextPress() {
        // Each press lasts 0.3s; the gap between taps is 0.2s. Release-to-release
        // would be 0.5s, longer than the 0.35s interval, and must not be what counts.
        let r = Rig(with(cmdOnly, .doubleTap))
        r.tap(cmdL, hold: 0.3); r.wait(0.2); r.tap(cmdL, hold: 0.3)
        #expect(r.fired == 1)
    }

    @Test func commandShortcutsAreNotTaps() {
        let r = Rig(with(cmdOnly, .doubleTap))
        r.flags(cmdL); r.down(kC, cmdL); r.up(kC); r.flags(0)   // ⌘C
        r.wait(0.1); r.tap(cmdL)
        #expect(r.fired == 0)
        r.wait(1)
        r.tap(cmdL); r.wait(0.1); r.flags(cmdL); r.flags(cmdL | shiftL); r.flags(0)  // ⌘ then ⌘⇧
        #expect(r.fired == 0, "adding a modifier spoils the tap")
    }

    @Test func slowOrSpacedTapsDontCount() {
        let r = Rig(with(cmdOnly, .doubleTap))
        r.tap(cmdL, hold: 0.6); r.wait(0.1); r.tap(cmdL)
        #expect(r.fired == 0, "holding too long isn't a tap")
        r.wait(1)
        r.tap(cmdL); r.wait(0.5); r.tap(cmdL)
        #expect(r.fired == 0, "taps too far apart")
        r.wait(1)
        r.tap(cmdL); r.down(kE); r.wait(0.05); r.tap(cmdL)
        #expect(r.fired == 0, "typing between taps resets")
    }

    @Test func singleTapAndMultiModifierRelease() {
        let s = Shortcut(keyCode: nil, keyLabel: nil, modifiers: [.control: .left, .option: .left])
        let r = Rig(s)
        r.flags(ctrlL); r.flags(ctrlL | optL); r.wait(0.1); r.flags(ctrlL); r.flags(0)
        #expect(r.fired == 1, "releasing the modifiers one at a time still counts")
    }

    @Test func holdOption() {
        let r = Rig(with(rightOpt, .longPress))
        r.flags(optR); r.wait(0.6)
        #expect(r.fired == 1)
        r.flags(0)
        r.flags(optR); r.wait(0.2); r.flags(0); r.wait(1)
        #expect(r.fired == 1, "released early")
        r.flags(optR); r.down(kE, optR); r.wait(1)
        #expect(r.fired == 1, "typing ⌥E isn't a hold")
    }
}

@Suite struct Sides {
    @Test func sideSpecificMatchesOnlyThatSide() {
        let r = Rig(with(rightOpt, .doubleTap, sides: true))
        r.tap(optL); r.wait(0.1); r.tap(optL)
        #expect(r.fired == 0)
        r.wait(1); r.tap(optR); r.wait(0.1); r.tap(optR)
        #expect(r.fired == 1)
        r.wait(1); r.tap(optR | optL); r.wait(0.1); r.tap(optR | optL)
        #expect(r.fired == 1, "both sides down isn't right-only")
    }

    @Test func eitherSideMatchesBoth() {
        let r = Rig(with(rightOpt, .doubleTap))
        r.tap(optL); r.wait(0.1); r.tap(optR)
        #expect(r.fired == 1)
    }

    @Test func keyboardsWithoutSideBits() {
        let anyCmd: UInt64 = 0x100000
        #expect(ModifierState(flags: anyCmd).matches(cmdOnly))
        #expect(!ModifierState(flags: anyCmd).matches(with(cmdOnly, .press, sides: true)))
    }
}

@Suite struct Display {
    @Test func labels() {
        #expect(showPad.keys == "⌃⌥⌘L")
        #expect(with(showPad, .doubleTap).summary == "Double-tap ⌃⌥⌘L")
        #expect(with(rightOpt, .longPress, sides: true).summary == "Hold R⌥")
        #expect(with(showPad, .press, sides: true).keys == "L⌃ L⌥ L⌘ L")
        #expect(with(cmdOnly, .tripleTap).summary == "Triple-tap ⌘")
    }

    @Test func onlyPlainPressesAvoidTheEventTap() {
        #expect(!showPad.needsEventTap)
        #expect(with(showPad, .doubleTap).needsEventTap)
        #expect(with(showPad, .press, sides: true).needsEventTap)
        #expect(cmdOnly.needsEventTap)
    }

    @Test func codableRoundTrip() throws {
        let s = with(rightOpt, .tripleTap, sides: true)
        let back = try JSONDecoder().decode(Shortcut.self, from: JSONEncoder().encode(s))
        #expect(back == s)
    }
}

@Suite struct KeyBlocking {
    let cmdOptL = Shortcut(keyCode: 37, keyLabel: "L", modifiers: [.command: .left, .option: .left], sideSpecific: false, trigger: .tripleTap)
    let cmdOpt: UInt64 = 0x100000 | 0x80000 | 0x8 | 0x20

    @Test func blocksTheShortcutsKeyDownAndItsKeyUp() {
        let b = KeyBlocker(shortcut: cmdOptL)
        #expect(b.shouldBlock(.keyDown(code: 37, flags: cmdOpt, isRepeat: false, time: 0)))
        #expect(b.shouldBlock(.keyDown(code: 37, flags: cmdOpt, isRepeat: true, time: 0.1)))
        #expect(b.shouldBlock(.keyUp(code: 37, time: 0.2)))
    }

    @Test func letsOtherKeysAndPlainLThrough() {
        let b = KeyBlocker(shortcut: cmdOptL)
        #expect(!b.shouldBlock(.keyDown(code: 37, flags: 0, isRepeat: false, time: 0)))
        #expect(!b.shouldBlock(.keyUp(code: 37, time: 0.1)))
        #expect(!b.shouldBlock(.keyDown(code: 38, flags: cmdOpt, isRepeat: false, time: 0.2)))
        #expect(!b.shouldBlock(.flagsChanged(flags: cmdOpt, time: 0.3)))
    }

    @Test func neverBlocksModifierOnlyShortcuts() {
        let b = KeyBlocker(shortcut: Shortcut(keyCode: nil, keyLabel: nil, modifiers: [.command: .left], sideSpecific: false, trigger: .doubleTap))
        #expect(!b.shouldBlock(.keyDown(code: 37, flags: 0x100008, isRepeat: false, time: 0)))
    }
}
