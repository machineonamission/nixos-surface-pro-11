// Copyright (C) 2021 The Qt Company Ltd.
// SPDX-License-Identifier: LicenseRef-Qt-Commercial OR GPL-3.0-only

import QtQuick
import QtQuick.Layouts
import QtQuick.VirtualKeyboard
import QtQuick.VirtualKeyboard.Components
import "EmojiData.js" as Emoji

KeyboardLayoutLoader {
    property bool secondPage
    property int emojiTab: 0   // 0 = classic symbols, 1 = recents, 2.. = emoji categories
    property int emojiPage: 0
    onVisibleChanged: {
        if (visible) { emojiTab = Emoji.startTab; emojiPage = 0 }
        else { secondPage = false; emojiTab = 0; emojiPage = 0; Emoji.startTab = 0 }
    }
    sourceComponent: emojiTab > 0 ? emojiPageC : (secondPage ? page2 : page1)

    // ---- SP11 additions: emoji tabs ----
    // Inline components cannot see file ids; they find the loader via the parent chain.
    component TabKey: Key {
        property int tabIndex
        property bool mode: ld ? ld.emojiTab === tabIndex : false
        readonly property var ld: { var p = parent; while (p && p.emojiTab === undefined) p = p.parent; return p }
        functionKey: true
        noKeyEvent: true
        keyPanelDelegate: keyboard.style ? keyboard.style.modeKeyPanel : undefined
        onClicked: if (ld) { ld.emojiPage = 0; ld.emojiTab = tabIndex }
    }
    component TabRow: KeyboardRow {
        TabKey { tabIndex: 0; displayText: "123"; weight: 240 }
        TabKey { tabIndex: 1; displayText: "\u{1F552}" }
        TabKey { tabIndex: 2; displayText: "\u{1F600}" }
        TabKey { tabIndex: 3; displayText: "\u{1F44B}" }
        TabKey { tabIndex: 4; displayText: "\u{1F435}" }
        TabKey { tabIndex: 5; displayText: "\u{1F347}" }
        TabKey { tabIndex: 6; displayText: "\u{1F30D}" }
        TabKey { tabIndex: 7; displayText: "\u{1F383}" }
        TabKey { tabIndex: 8; displayText: "\u{1F453}" }
        TabKey { tabIndex: 9; displayText: "\u{1F3E7}" }
        TabKey { tabIndex: 10; displayText: "\u{1F3C1}" }
    }
    component EmojiKey: Key {
        property int cell
        readonly property var ld: { var p = parent; while (p && p.emojiTab === undefined) p = p.parent; return p }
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
        readonly property var ld: { var p = parent; while (p && p.emojiTab === undefined) p = p.parent; return p }
        functionKey: true
        highlighted: true
        noKeyEvent: true
        keyPanelDelegate: keyboard.style ? keyboard.style.symbolKeyPanel : undefined
        onClicked: if (ld) {
            var n = Emoji.pages(ld.emojiTab)
            ld.emojiPage = (ld.emojiPage + delta + n) % n
        }
    }
    Component {
        id: page1
        KeyboardLayout {
            keyWeight: 160
            readonly property real normalKeyWidth: normalKey.width
            readonly property real functionKeyWidth: mapFromItem(normalKey, normalKey.width / 2, 0).x
            TabRow { }
            KeyboardRow {
                Key {
                    key: Qt.Key_1
                    text: "1"
                }
                Key {
                    id: normalKey
                    key: Qt.Key_2
                    text: "2"
                }
                Key {
                    key: Qt.Key_3
                    text: "3"
                }
                Key {
                    key: Qt.Key_4
                    text: "4"
                }
                Key {
                    key: Qt.Key_5
                    text: "5"
                }
                Key {
                    key: Qt.Key_6
                    text: "6"
                }
                Key {
                    key: Qt.Key_7
                    text: "7"
                }
                Key {
                    key: Qt.Key_8
                    text: "8"
                }
                Key {
                    key: Qt.Key_9
                    text: "9"
                }
                Key {
                    key: Qt.Key_0
                    text: "0"
                }
            }
            KeyboardRow {
                Key {
                    key: Qt.Key_At
                    text: "@"
                }
                Key {
                    key: Qt.Key_NumberSign
                    text: "#"
                }
                Key {
                    key:  Qt.Key_Percent
                    text: "%"
                }
                Key {
                    key: Qt.Key_Ampersand
                    text: "&"
                }
                Key {
                    key: Qt.Key_Asterisk
                    text: "*"
                }
                Key {
                    key: Qt.Key_Underscore
                    text: "_"
                }
                Key {
                    key: Qt.Key_Minus
                    text: "-"
                }
                Key {
                    key: Qt.Key_Plus
                    text: "+"
                }
                Key {
                    key: Qt.Key_ParenLeft
                    text: "("
                }
                Key {
                    key: Qt.Key_ParenRight
                    text: ")"
                }
            }
            KeyboardRow {
                Key {
                    displayText: "1/2"
                    functionKey: true
                    onClicked: secondPage = !secondPage
                    highlighted: true
                }
                Key {
                    key:  Qt.Key_QuoteDbl
                    text: '"'
                }
                Key {
                    key: Qt.Key_Less
                    text: "<"
                }
                Key {
                    key: Qt.Key_Greater
                    text: ">"
                }
                Key {
                    key: Qt.Key_Apostrophe
                    text: "'"
                }
                Key {
                    key: Qt.Key_Colon
                    text: ":"
                }
                Key {
                    key: Qt.Key_Slash
                    text: "/"
                }
                Key {
                    key: Qt.Key_Exclam
                    text: "!"
                }
                Key {
                    key: Qt.Key_Question
                    text: "?"
                }
                BackspaceKey {
                }
            }
            KeyboardRow {
                SymbolModeKey {
                    weight: functionKeyWidth
                    Layout.fillWidth: false
                    displayText: InputContext.inputEngine.inputMode === InputEngine.InputMode.Cyrillic ? "АБВ" : "ABC"
                }
                ChangeLanguageKey {
                    weight: normalKeyWidth
                    Layout.fillWidth: false
                }
                Key {
                    key: Qt.Key_Comma
                    weight: normalKeyWidth
                    Layout.fillWidth: false
                    text: ","
                    smallText: "\u2699"
                    smallTextVisible: keyboard.isFunctionPopupListAvailable()
                    highlighted: true
                }
                SpaceKey {
                }
                Key {
                    key: Qt.Key_Period
                    weight: normalKeyWidth
                    Layout.fillWidth: false
                    text: "."
                    highlighted: true
                }
                HideKeyboardKey {
                    weight: normalKeyWidth
                    Layout.fillWidth: false
                }
                EnterKey {
                    weight: functionKeyWidth
                    Layout.fillWidth: false
                }
            }
        }
    }
    Component {
        id: page2
        KeyboardLayout {
            keyWeight: 160
            readonly property real normalKeyWidth: normalKey.width
            readonly property real functionKeyWidth: mapFromItem(normalKey, normalKey.width / 2, 0).x
            TabRow { }
            KeyboardRow {
                Key {
                    key: Qt.Key_AsciiTilde
                    text: "~"
                }
                Key {
                    id: normalKey
                    key: Qt.Key_Agrave
                    text: "`"
                }
                Key {
                    key: Qt.Key_Bar
                    text: "|"
                }
                Key {
                    key: 0x7B
                    text: "·"
                }
                Key {
                    key: 0x221A
                    text: "√"
                }
                Key {
                    key: Qt.Key_division
                    text: "÷"
                }
                Key {
                    key: Qt.Key_multiply
                    text: "×"
                }
                Key {
                    key: Qt.Key_onehalf
                    text: "½"
                    alternativeKeys: "¼⅓½¾⅞"
                }
                Key {
                    key: Qt.Key_BraceLeft
                    text: "{"
                }
                Key {
                    key: Qt.Key_BraceRight
                    text: "}"
                }
            }
            KeyboardRow {
                Key {
                    key: Qt.Key_Dollar
                    text: "$"
                }
                Key {
                    key: 0x20AC
                    text: "€"
                }
                Key {
                    key: 0xC2
                    text: "£"
                }
                Key {
                    key: 0xA2
                    text: "¢"
                }
                Key {
                    key: 0xA5
                    text: "¥"
                }
                Key {
                    key: Qt.Key_AsciiCircum
                    text: "^"
                }
                Key {
                    key: Qt.Key_Equal
                    text: "="
                }
                Key {
                    key: Qt.Key_section
                    text: "§"
                }
                Key {
                    key: Qt.Key_BracketLeft
                    text: "["
                }
                Key {
                    key: Qt.Key_BracketRight
                    text: "]"
                }
            }
            KeyboardRow {
                Key {
                    displayText: "2/2"
                    functionKey: true
                    onClicked: secondPage = !secondPage
                    highlighted: true
                }
                Key {
                    key: 0x2122
                    text: '™'
                }
                Key {
                    key: 0x00AE
                    text: '®'
                }
                Key {
                    key: Qt.Key_guillemotleft
                    text: '«'
                }
                Key {
                    key: Qt.Key_guillemotright
                    text: '»'
                }
                Key {
                    key: Qt.Key_Semicolon
                    text: ";"
                }
                Key {
                    key: 0x201C
                    text: '“'
                }
                Key {
                    key: 0x201D
                    text: '”'
                }
                Key {
                    key: Qt.Key_Backslash
                    text: "\\"
                }
                BackspaceKey {
                }
            }
            KeyboardRow {
                SymbolModeKey {
                    weight: functionKeyWidth
                    Layout.fillWidth: false
                    displayText: InputContext.inputEngine.inputMode === InputEngine.InputMode.Cyrillic ? "АБВ" : "ABC"
                }
                ChangeLanguageKey {
                    weight: normalKeyWidth
                    Layout.fillWidth: false
                }
                Key {
                    key: Qt.Key_Comma
                    weight: normalKeyWidth
                    Layout.fillWidth: false
                    text: ","
                    smallText: "\u2699"
                    smallTextVisible: keyboard.isFunctionPopupListAvailable()
                    highlighted: true
                }
                SpaceKey {
                }
                Key {
                    key: 0x2026
                    weight: normalKeyWidth
                    Layout.fillWidth: false
                    text: "\u2026"
                    highlighted: true
                }
                HideKeyboardKey {
                    weight: normalKeyWidth
                    Layout.fillWidth: false
                }
                EnterKey {
                    weight: functionKeyWidth
                    Layout.fillWidth: false
                }
            }
        }
    }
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
                PageKey { delta: -1; displayText: "\u25C0"; weight: 200 }
                Key {
                    readonly property var ld: { var p = parent; while (p && p.emojiTab === undefined) p = p.parent; return p }
                    displayText: ld ? (ld.emojiPage + 1) + "/" + Emoji.pages(ld.emojiTab) : ""
                    functionKey: true
                    noKeyEvent: true
                    keyPanelDelegate: keyboard.style ? keyboard.style.symbolKeyPanel : undefined
                    weight: 200
                }
                PageKey { delta: 1; displayText: "\u25B6"; weight: 200 }
                SpaceKey { weight: 840 }
                BackspaceKey { weight: 280 }
                EnterKey { weight: 440 }
            }
        }
    }
}
