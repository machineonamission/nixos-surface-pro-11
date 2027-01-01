#!/usr/bin/env python3 -I
"""Patch Plasma Keyboard's stock fallback/symbols.qml into the SP11 version:
adds a tab row (123 | recents | emoji categories) to every page plus a paged emoji grid.
Usage: make-symbols.py STOCK_symbols.qml OUTPUT.qml"""
import re, sys

src = open(sys.argv[1]).read()

FINDER = "{ var p = parent; while (p && p.emojiTab === undefined) p = p.parent; return p }"

header = '''import "EmojiData.js" as Emoji
'''

components = '''
    // ---- SP11 additions: emoji tabs ----
    // Inline components cannot see file ids; they find the loader via the parent chain.
    component TabKey: Key {
        property int tabIndex
        property bool mode: ld ? ld.emojiTab === tabIndex : false
        readonly property var ld: %(f)s
        functionKey: true
        noKeyEvent: true
        keyPanelDelegate: keyboard.style ? keyboard.style.modeKeyPanel : undefined
        onClicked: if (ld) { ld.emojiPage = 0; ld.emojiTab = tabIndex }
    }
    component TabRow: KeyboardRow {
        TabKey { tabIndex: 0; displayText: "123"; weight: 240 }
        TabKey { tabIndex: 1; displayText: "\\u{1F552}" }
        TabKey { tabIndex: 2; displayText: "\\u{1F600}" }
        TabKey { tabIndex: 3; displayText: "\\u{1F44B}" }
        TabKey { tabIndex: 4; displayText: "\\u{1F435}" }
        TabKey { tabIndex: 5; displayText: "\\u{1F347}" }
        TabKey { tabIndex: 6; displayText: "\\u{1F30D}" }
        TabKey { tabIndex: 7; displayText: "\\u{1F383}" }
        TabKey { tabIndex: 8; displayText: "\\u{1F453}" }
        TabKey { tabIndex: 9; displayText: "\\u{1F3E7}" }
        TabKey { tabIndex: 10; displayText: "\\u{1F3C1}" }
    }
    component EmojiKey: Key {
        property int cell
        readonly property var ld: %(f)s
        readonly property string e: ld ? Emoji.at(ld.emojiTab, ld.emojiPage, cell) : ""
        text: e
        key: Qt.Key_unknown
        noKeyEvent: true
        enabled: e !== ""
        onClicked: if (e !== "") {
            if (InputContext.commit) InputContext.commit(e); else InputContext.sendKeyClick(0, e)
            Emoji.push(e)
        }
    }
    component PageKey: Key {
        property int delta
        readonly property var ld: %(f)s
        functionKey: true
        highlighted: true
        noKeyEvent: true
        keyPanelDelegate: keyboard.style ? keyboard.style.symbolKeyPanel : undefined
        onClicked: if (ld) {
            var n = Emoji.pages(ld.emojiTab)
            ld.emojiPage = (ld.emojiPage + delta + n) %% n
        }
    }
''' % {"f": FINDER}

emoji_page = '''
    Component {
        id: emojiPageC
        KeyboardLayout {
            keyWeight: 160
            TabRow { }
            Repeater {
                model: 4
                KeyboardRow {
                    readonly property int r: index
                    Repeater {
                        model: 12
                        EmojiKey { cell: parent.r * 12 + index }
                    }
                }
            }
            KeyboardRow {
                SymbolModeKey { displayText: "ABC"; weight: 240 }
                PageKey { delta: -1; displayText: "\\u25C0"; weight: 200 }
                Key {
                    readonly property var ld: %(f)s
                    displayText: ld ? (ld.emojiPage + 1) + "/" + Emoji.pages(ld.emojiTab) : ""
                    functionKey: true
                    noKeyEvent: true
                    keyPanelDelegate: keyboard.style ? keyboard.style.symbolKeyPanel : undefined
                    weight: 200
                }
                PageKey { delta: 1; displayText: "\\u25B6"; weight: 200 }
                SpaceKey { weight: 840 }
                BackspaceKey { weight: 280 }
                EnterKey { weight: 440 }
            }
        }
    }
''' % {"f": FINDER}

def sub1(pattern, repl, text, flags=0):
    new, n = re.subn(pattern, repl, text, count=1, flags=flags)
    assert n == 1, "pattern not found: " + pattern
    return new

out = src
out = sub1(r"(import QtQuick\.VirtualKeyboard\.Components\n)", r"\1" + header.replace("\\", "\\\\"), out)
out = sub1(r"KeyboardLayoutLoader \{\n    property bool secondPage\n    onVisibleChanged: if \(!visible\) secondPage = false\n    sourceComponent: secondPage \? page2 : page1\n",
           "KeyboardLayoutLoader {\n    property bool secondPage\n    property int emojiTab: 0   // 0 = classic symbols, 1 = recents, 2.. = emoji categories\n    property int emojiPage: 0\n"
           "    onVisibleChanged: {\n        if (visible) { emojiTab = Emoji.startTab; emojiPage = 0 }\n        else { secondPage = false; emojiTab = 0; emojiPage = 0; Emoji.startTab = 0 }\n    }\n"
           "    sourceComponent: emojiTab > 0 ? emojiPageC : (secondPage ? page2 : page1)\n" + components.replace("\\", "\\\\"), out)
# tab row at the top of both classic pages
out, n = re.subn(r"(readonly property real functionKeyWidth: mapFromItem\(normalKey, normalKey\.width / 2, 0\)\.x\n)(\s+)(KeyboardRow \{)",
                 lambda m: m.group(1) + m.group(2) + "TabRow { }\n" + m.group(2) + m.group(3), out)
assert n == 2, n
# append the emoji page before the final closing brace
idx = out.rstrip().rfind("}")
out = out[:idx] + emoji_page.lstrip("\n") + "}\n"
open(sys.argv[2], "w").write(out)
