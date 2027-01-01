// SP11 touch keyboard modelled on the Surface Pro Flex Keyboard (US), key widths
// measured from Microsoft's top-down product photo (1u = 160 weight, rows = 14.4u):
//   half-height  Esc F1..F12 Del (+ hide)
//   ` 1..= Backspace(1.4) / Tab Q..] \(1.4) / Caps(1.6) A..' Enter(1.8)
//   Shift(1.8) Z../ Shift(2.6) / Ctrl Fn Win Alt Space(4.4) ?123 emoji mic  <- up/down ->
// Ctrl/Alt/Win are sticky: tap = next key, double-tap = locked (Win: 2nd tap = Win alone).
// Combos are sent as real key events via ~/.local/bin/sp11-key (ydotool), because the
// Wayland input-method protocol drops modifiers. Fn: arrows -> Home/PgUp/PgDn/End.
// Installed by scripts/install-sp11-keyboard.sh.
// Based on Qt's fallback layout (SPDX: LicenseRef-Qt-Commercial OR GPL-3.0-only).

import QtQuick
import QtQuick.Layouts
import QtQuick.VirtualKeyboard
import QtQuick.VirtualKeyboard.Components
import "EmojiData.js" as Emoji

KeyboardLayout {
    id: kb
    inputMode: InputEngine.InputMode.Latin
    keyWeight: 160

    // ---- modifier state: 0 = off, 1 = next key only, 2 = locked ----
    property int ctrlState: 0
    property int altState: 0
    property int metaState: 0
    property bool fn: false
    property var lastTap: ({ ctrl: 0, alt: 0, meta: 0 })

    readonly property int mods: (ctrlState ? Qt.ControlModifier : 0) | (altState ? Qt.AltModifier : 0)
                                | (metaState ? Qt.MetaModifier : 0)

    // Qt key -> Linux evdev keycode (US layout)
    readonly property var evdev: ({
        0x41: 30, 0x42: 48, 0x43: 46, 0x44: 32, 0x45: 18, 0x46: 33, 0x47: 34, 0x48: 35, 0x49: 23,
        0x4a: 36, 0x4b: 37, 0x4c: 38, 0x4d: 50, 0x4e: 49, 0x4f: 24, 0x50: 25, 0x51: 16, 0x52: 19,
        0x53: 31, 0x54: 20, 0x55: 22, 0x56: 47, 0x57: 17, 0x58: 45, 0x59: 21, 0x5a: 44,
        0x31: 2, 0x32: 3, 0x33: 4, 0x34: 5, 0x35: 6, 0x36: 7, 0x37: 8, 0x38: 9, 0x39: 10, 0x30: 11,
        0x60: 41, 0x2d: 12, 0x3d: 13, 0x5b: 26, 0x5d: 27, 0x5c: 43, 0x3b: 39, 0x27: 40,
        0x2c: 51, 0x2e: 52, 0x2f: 53,
        0x01000000: 1, 0x01000001: 15, 0x01000003: 14, 0x01000004: 28, 0x01000007: 111,
        0x20: 57, 0x01000010: 102, 0x01000011: 107, 0x01000012: 105, 0x01000013: 103,
        0x01000014: 106, 0x01000015: 108, 0x01000016: 104, 0x01000017: 109,
        0x01000030: 59, 0x01000031: 60, 0x01000032: 61, 0x01000033: 62, 0x01000034: 63,
        0x01000035: 64, 0x01000036: 65, 0x01000037: 66, 0x01000038: 67, 0x01000039: 68,
        0x0100003a: 87, 0x0100003b: 88
    })

    function tapMod(name) {
        var prop = name + "State"
        var now = Date.now()
        var cur = kb[prop]
        var next = 0
        if (cur === 0)
            next = 1
        else if (cur === 1 && now - lastTap[name] < 500)
            next = 2
        lastTap[name] = now
        kb[prop] = next
    }

    function tapWin() {
        if (metaState === 1) {          // second tap: press Win on its own (opens the launcher)
            metaState = 0
            Qt.openUrlExternally("sp11-key://125")
        } else {
            metaState = metaState === 0 ? 1 : 0
        }
    }

    function sendMod(k, t, upper) {
        var code = evdev[k] !== undefined ? evdev[k] : evdev[String(t).toUpperCase().charCodeAt(0)]
        if (code !== undefined) {
            var seq = []
            if (ctrlState) seq.push(29)
            if (altState) seq.push(56)
            if (metaState) seq.push(125)
            if (upper) seq.push(42)
            seq.push(code)
            Qt.openUrlExternally("sp11-key://" + seq.join(","))
        }
        if (ctrlState === 1) ctrlState = 0
        if (altState === 1) altState = 0
        if (metaState === 1) metaState = 0
    }

    function toggleCaps() {
        var h = InputContext.priv.shiftHandler
        if (InputContext.capsLockActive) {
            h.toggleShift()
        } else {
            h.toggleShift()
            h.toggleShift()   // two quick toggles = caps lock in Qt VKB
        }
    }

    onVisibleChanged: if (!visible) { ctrlState = 0; altState = 0; metaState = 0; fn = false }

    // NOTE: inline components cannot see this file's ids, so keys find the layout
    // (the ancestor with a "mods" property) through their parent chain.

    // Character key: normal typing, but with Ctrl/Alt/Win armed it sends a real combo.
    component CKey: Key {
        readonly property var lay: { var p = parent; while (p && p.mods === undefined) p = p.parent; return p }
        readonly property int armed: lay ? lay.mods : 0
        noKeyEvent: armed !== 0
        onClicked: if (armed !== 0) lay.sendMod(key, text, uppercased)
    }

    // Function key (Esc, Tab, F-keys, arrows...): no text, optional auto-repeat.
    component FKey: Key {
        readonly property var lay: { var p = parent; while (p && p.mods === undefined) p = p.parent; return p }
        readonly property int armed: lay ? lay.mods : 0
        functionKey: true
        highlighted: true
        noModifier: true
        noKeyEvent: armed !== 0
        keyPanelDelegate: keyboard.style ? keyboard.style.symbolKeyPanel : undefined
        onClicked: if (armed !== 0 && key !== Qt.Key_unknown) lay.sendMod(key, "", false)
    }

    // Sticky toggle key (Ctrl, Alt, Win, Fn, Caps).
    component ModKey: BaseKey {
        property string label
        property int st: 0
        property bool mode: st !== 0
        keyType: QtVirtualKeyboard.KeyType.ModeKey
        displayText: label + (st === 2 ? " ●" : "")
        functionKey: true
        highlighted: true
        noKeyEvent: true
        keyPanelDelegate: keyboard.style ? keyboard.style.modeKeyPanel : undefined
    }

    // ---- Row 0 (half height): Esc, F1-F12, Del, hide ----
    KeyboardRow {
        Layout.fillHeight: false
        Layout.preferredHeight: kb.height * 0.6 / 5.6
        FKey { key: Qt.Key_Escape; displayText: "Esc"; weight: 168 }
        FKey { key: Qt.Key_F1; displayText: "F1"; weight: 152 }
        FKey { key: Qt.Key_F2; displayText: "F2"; weight: 152 }
        FKey { key: Qt.Key_F3; displayText: "F3"; weight: 152 }
        FKey { key: Qt.Key_F4; displayText: "F4"; weight: 152 }
        FKey { key: Qt.Key_F5; displayText: "F5"; weight: 152 }
        FKey { key: Qt.Key_F6; displayText: "F6"; weight: 152 }
        FKey { key: Qt.Key_F7; displayText: "F7"; weight: 152 }
        FKey { key: Qt.Key_F8; displayText: "F8"; weight: 152 }
        FKey { key: Qt.Key_F9; displayText: "F9"; weight: 152 }
        FKey { key: Qt.Key_F10; displayText: "F10"; weight: 152 }
        FKey { key: Qt.Key_F11; displayText: "F11"; weight: 152 }
        FKey { key: Qt.Key_F12; displayText: "F12"; weight: 152 }
        FKey { key: Qt.Key_Delete; displayText: "Del"; weight: 152; repeat: true }
        HideKeyboardKey { weight: 160 }
    }

    // ---- Row 1: number row ----
    KeyboardRow {
        CKey { text: "`" }
        CKey { text: "1" }
        CKey { text: "2" }
        CKey { text: "3" }
        CKey { text: "4" }
        CKey { text: "5" }
        CKey { text: "6" }
        CKey { text: "7" }
        CKey { text: "8" }
        CKey { text: "9" }
        CKey { text: "0" }
        CKey { text: "-" }
        CKey { text: "=" }
        BackspaceKey { weight: 224 }
    }

    // ---- Row 2 ----
    KeyboardRow {
        FKey { key: Qt.Key_Tab; displayText: "Tab" }
        CKey { text: "q" }
        CKey { text: "w" }
        CKey { text: "e"; alternativeKeys: "êe3ëèé" }
        CKey { text: "r"; alternativeKeys: "ŕrř" }
        CKey { text: "t"; alternativeKeys: "ţtŧť" }
        CKey { text: "y"; alternativeKeys: "ÿyýŷ" }
        CKey { text: "u"; alternativeKeys: "űūũûüuùúů" }
        CKey { text: "i"; alternativeKeys: "îïīĩiìí" }
        CKey { text: "o"; alternativeKeys: "œøõôöòóo" }
        CKey { text: "p" }
        CKey { text: "[" }
        CKey { text: "]" }
        CKey { text: "\\"; weight: 224 }
    }

    // ---- Row 3 ----
    KeyboardRow {
        ModKey { label: "Caps"; st: InputContext.capsLockActive ? 2 : 0; weight: 256; onClicked: kb.toggleCaps() }
        CKey { text: "a"; alternativeKeys: "aäåãâàá" }
        CKey { text: "s"; alternativeKeys: "šsşś" }
        CKey { text: "d"; alternativeKeys: "dđď" }
        CKey { text: "f" }
        CKey { text: "g"; alternativeKeys: "ġgģĝğ" }
        CKey { text: "h" }
        CKey { text: "j" }
        CKey { text: "k" }
        CKey { text: "l"; alternativeKeys: "ĺŀłļľl" }
        CKey { text: ";" }
        CKey { text: "'" }
        EnterKey { weight: 288 }
    }

    // ---- Row 4 ----
    KeyboardRow {
        ShiftKey { weight: 288 }
        CKey { text: "z"; alternativeKeys: "zžż" }
        CKey { text: "x" }
        CKey { text: "c"; alternativeKeys: "çcċčć" }
        CKey { text: "v" }
        CKey { text: "b" }
        CKey { text: "n"; alternativeKeys: "ņńnň" }
        CKey { text: "m" }
        CKey { text: "," }
        CKey { text: "."; alternativeKeys: "!.?"; smallText: "!?"; smallTextVisible: true }
        CKey { text: "/" }
        ShiftKey { weight: 416 }
    }

    // ---- Row 5: Ctrl Fn Win Alt Space ?123 emoji mic, arrows ----
    KeyboardRow {
        ModKey { label: "Ctrl"; st: kb.ctrlState; onClicked: kb.tapMod("ctrl") }
        ModKey { label: "Fn"; st: kb.fn ? 1 : 0; onClicked: kb.fn = !kb.fn }
        ModKey { label: "⊞"; st: kb.metaState; onClicked: kb.tapWin() }
        ModKey { label: "Alt"; st: kb.altState; onClicked: kb.tapMod("alt") }
        SpaceKey { weight: 704 }
        SymbolModeKey { }
        FKey {
            displayText: "\u{1F600}"; noKeyEvent: true
            onClicked: { Emoji.startTab = Emoji.recent.length ? 1 : 2; keyboard.symbolMode = true }
        }
        FKey {
            displayText: "\u{1F3A4}"; noKeyEvent: true
            onClicked: Qt.openUrlExternally("sp11-dictate://toggle")
        }
        FKey { key: kb.fn ? Qt.Key_Home : Qt.Key_Left; displayText: kb.fn ? "Home" : "←"; repeat: true }
        // Surface-style half-height Up / Down pair
        KeyboardColumn {
            Layout.preferredWidth: 160
            Layout.fillWidth: true
            Layout.fillHeight: true
            FKey { key: kb.fn ? Qt.Key_PageUp : Qt.Key_Up; displayText: kb.fn ? "PgUp" : "↑"; repeat: true }
            FKey { key: kb.fn ? Qt.Key_PageDown : Qt.Key_Down; displayText: kb.fn ? "PgDn" : "↓"; repeat: true }
        }
        FKey { key: kb.fn ? Qt.Key_End : Qt.Key_Right; displayText: kb.fn ? "End" : "→"; repeat: true }
    }
}
