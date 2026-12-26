import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Wayland
import "../components"
import "../theme"

// Tsugumori Workspace Overview HUD (Alt+Space).
// Live ScreencopyView previews, search, drag-and-drop window moves, middle-click close,
// and Special Workspaces dock in Tsugumori's crimson/black SID0NIA cockpit aesthetic.
Item {
    id: root

    readonly property int lw: 1320
    readonly property int lh: 740
    property real screenW: 1920
    property real screenH: 1080
    property string screenName: ""

    property bool panelOpen: false
    property bool wipeHideRunning: false

    readonly property var normalDesks: ["1", "2", "3", "4", "5", "6", "7", "8", "9", "10"]
    readonly property var specialDesks: [
        { ws: "special:communication", key: "D", label: "COMM",    sub: "Discord / ZapZap" },
        { ws: "special:spotify",       key: "M", label: "SPOTIFY", sub: "Music" },
        { ws: "special:magic",         key: "S", label: "SCRATCH", sub: "Scratchpad" }
    ]

    // Tsugumori Palette
    readonly property color paper:     Qt.rgba(10/255, 10/255, 10/255, 0.91)
    readonly property color ink:       "#cc1515"
    readonly property color accent:    "#9e1010"
    readonly property color inkStrong: "#e8e8e8"
    readonly property color inkSoft:   "#909090"
    readonly property color lineSoft:  Qt.rgba(204/255, 21/255, 21/255, 0.18)
    readonly property color lineVsoft: Qt.rgba(204/255, 21/255, 21/255, 0.08)

    implicitWidth:  screenW
    implicitHeight: screenH

    FontLoader {
        id: regularFont
        source: Qt.resolvedUrl("../assets/fonts/ibm-plex-mono/IBMPlexMono-Regular.ttf")
    }
    FontLoader {
        id: mediumFont
        source: Qt.resolvedUrl("../assets/fonts/ibm-plex-mono/IBMPlexMono-Medium.ttf")
    }
    readonly property string uiFont: regularFont.status === FontLoader.Ready ? regularFont.name : Theme.mono
    readonly property string uiBoldFont: mediumFont.status === FontLoader.Ready ? mediumFont.name : uiFont

    property int tab: 0 // 0 = DESKS 1-10, 1 = SPECIALS
    property int selIdx: 0
    property string queryText: ""
    readonly property string query: queryText.trim().toLowerCase()

    property var clients: []
    property var monitorsById: ({})
    property var monitorsByName: ({})
    property string currentWs: "1"
    property string activeSpecial: ""
    property var movedOverrides: ({})
    property string clientsSig: ""
    property var pendingAction: null

    // Drag & drop state
    property bool dragging: false
    property var dragWin: null
    property var frozenClients: null
    property real dragX: 0
    property real dragY: 0
    property string dropTargetWs: ""
    property string dropTargetLabel: ""

    readonly property var activeMonitor: {
        return monitorsByName[root.screenName] || monitorsByName["eDP-1"]
            || { x: 0, y: 0, width: 1920, height: 1080, resL: 0, resT: 38, resR: 0, resB: 0 }
    }
    readonly property var allClients: frozenClients || clients
    readonly property int totalWindows: allClients.length
    readonly property int occupiedDesks: {
        var seen = {}
        for (var i = 0; i < allClients.length; i++) {
            var ws = effectiveWs(allClients[i])
            if (normalDesks.indexOf(ws) >= 0) seen[ws] = true
        }
        return Object.keys(seen).length
    }
    readonly property var matchingWindows: {
        if (!query) return []
        var out = []
        for (var i = 0; i < allClients.length; i++) {
            if (matchesQuery(allClients[i])) out.push(allClients[i])
        }
        return out
    }

    function normAddr(addr) {
        return String(addr || "").toLowerCase().replace(/^0x/, "")
    }

    function effectiveWs(w) {
        if (!w) return ""
        var ov = movedOverrides[w.address]
        return ov !== undefined ? ov : String(w.workspace || "")
    }

    function windowsOn(ws) {
        var out = []
        for (var i = 0; i < allClients.length; i++) {
            if (effectiveWs(allClients[i]) === ws) out.push(allClients[i])
        }
        return out
    }

    function appName(w) {
        if (!w) return ""
        var cls = String(w.cls || "")
        var low = cls.toLowerCase()
        var entry = DesktopEntries.heuristicLookup(cls) || DesktopEntries.heuristicLookup(low)
        if (entry && entry.name) return entry.name
        if (cls) {
            var shortCls = cls.indexOf(".") >= 0 ? cls.split(".").pop() : cls
            return shortCls.charAt(0).toUpperCase() + shortCls.slice(1)
        }
        return String(w.title || "Window")
    }

    function iconFor(cls) {
        var raw = String(cls || "")
        var low = raw.toLowerCase()
        var entry = DesktopEntries.heuristicLookup(raw) || DesktopEntries.heuristicLookup(low)
        if (entry && entry.icon) return Quickshell.iconPath(entry.icon, "application-x-executable")
        return Quickshell.iconPath(low || "application-x-executable", "application-x-executable")
    }

    function matchesQuery(w) {
        if (!query) return true
        var hay = (appName(w) + " " + String(w.cls || "") + " " + String(w.title || "") + " " + effectiveWs(w)).toLowerCase()
        return hay.indexOf(query) >= 0
    }

    function toplevelFor(addr) {
        if (!root.panelOpen) return null
        var target = normAddr(addr)
        if (!target || !Hyprland.toplevels) return null
        var vals = Hyprland.toplevels.values || []
        for (var i = 0; i < vals.length; i++) {
            var tl = vals[i]
            if (tl && normAddr(tl.address) === target) return tl.wayland
        }
        return null
    }

    function deskSummary(ws) {
        var list = windowsOn(ws)
        if (!list.length) return "EMPTY"
        var names = []
        for (var i = 0; i < list.length; i++) {
            var n = appName(list[i])
            if (names.indexOf(n) < 0) names.push(n)
        }
        return names.slice(0, 2).join(" · ") + (names.length > 2 ? " +" + (names.length - 2) : "")
    }

    function luaWs(ws) {
        return /^\d+$/.test(ws) ? ws : ("\"" + String(ws).replace(/"/g, "") + "\"")
    }

    function closeAndRun(fn) {
        root.pendingAction = fn
        closePanel()
        dispatchTimer.restart()
    }

    function jumpToWs(ws) {
        if (!ws) return
        closeAndRun(function() {
            if (ws.indexOf("special:") === 0) {
                Hyprland.dispatch("hl.dsp.workspace.toggle_special(\"" + ws.slice(8) + "\")")
            } else {
                Hyprland.dispatch("hl.dsp.focus({ workspace = " + luaWs(ws) + " })")
            }
        })
    }

    function jumpToWindow(w) {
        if (!w || !w.address) return
        var ws = effectiveWs(w)
        var hex = "0x" + normAddr(w.address)
        var wasSpecial = root.activeSpecial
        closeAndRun(function() {
            if (ws.indexOf("special:") === 0) {
                if (wasSpecial === ws) {
                    Hyprland.dispatch("hl.dsp.focus({ window = \"address:" + hex + "\" })")
                } else {
                    Hyprland.dispatch("hl.dsp.workspace.toggle_special(\"" + ws.slice(8) + "\")")
                }
            } else {
                Hyprland.dispatch("hl.dsp.focus({ window = \"address:" + hex + "\" })")
            }
        })
    }

    function moveWindowTo(w, targetWs) {
        if (!w || !w.address || !targetWs) return
        if (effectiveWs(w) === targetWs) return
        var next = Object.assign({}, movedOverrides)
        next[w.address] = targetWs
        movedOverrides = next
        var hex = "0x" + normAddr(w.address)
        Hyprland.dispatch("hl.dsp.window.move({ workspace = " + luaWs(targetWs) + ", window = \"address:" + hex + "\", follow = false })")
        refreshTimer.restart()
    }

    function closeWindow(w) {
        if (!w || !w.address) return
        var hex = "0x" + normAddr(w.address)
        Hyprland.dispatch("hl.dsp.window.close({ window = \"address:" + hex + "\" })")
        refreshTimer.restart()
    }

    function stepCursor(dx, dy) {
        if (tab === 0) {
            var col = ((selIdx % 5) + dx + 5) % 5
            var row = (Math.floor(selIdx / 5) + dy + 2) % 2
            selIdx = row * 5 + col
        } else {
            var cnt = specialDesks.length
            selIdx = (selIdx + dx + dy * cnt + cnt * 3) % cnt
        }
    }

    function hitTestDrop(sx, sy) {
        var i, item, pt
        if (tab === 0) {
            for (i = 0; i < normalCells.count; i++) {
                item = normalCells.itemAt(i)
                if (!item) continue
                pt = panelBody.mapToItem(item, sx, sy)
                if (pt.x >= 0 && pt.x <= item.width && pt.y >= 0 && pt.y <= item.height) {
                    var ws = normalDesks[i]
                    return { ws: ws, label: "WS " + ws.padStart(2, "0") }
                }
            }
            for (i = 0; i < dockCells.count; i++) {
                item = dockCells.itemAt(i)
                if (!item) continue
                pt = panelBody.mapToItem(item, sx, sy)
                if (pt.x >= 0 && pt.x <= item.width && pt.y >= 0 && pt.y <= item.height) {
                    var sp = specialDesks[i]
                    return { ws: sp.ws, label: sp.key + " · " + sp.label }
                }
            }
        } else {
            for (i = 0; i < specialCells.count; i++) {
                item = specialCells.itemAt(i)
                if (!item) continue
                pt = panelBody.mapToItem(item, sx, sy)
                if (pt.x >= 0 && pt.x <= item.width && pt.y >= 0 && pt.y <= item.height) {
                    var sp2 = specialDesks[i]
                    return { ws: sp2.ws, label: sp2.key + " · " + sp2.label }
                }
            }
            for (i = 0; i < normalDockCells.count; i++) {
                item = normalDockCells.itemAt(i)
                if (!item) continue
                pt = panelBody.mapToItem(item, sx, sy)
                if (pt.x >= 0 && pt.x <= item.width && pt.y >= 0 && pt.y <= item.height) {
                    var ws2 = normalDesks[i]
                    return { ws: ws2, label: "WS " + ws2.padStart(2, "0") }
                }
            }
        }
        return { ws: "", label: "" }
    }

    function refresh() {
        if (!monProc.running) monProc.running = true
        if (!clientProc.running) clientProc.running = true
    }

    onTabChanged: {
        if (tab === 0) {
            var idx = normalDesks.indexOf(currentWs)
            selIdx = idx >= 0 ? idx : 0
        } else {
            selIdx = 0
            for (var i = 0; i < specialDesks.length; i++) {
                if (specialDesks[i].ws === activeSpecial) { selIdx = i; break }
            }
        }
    }

    Timer {
        id: dispatchTimer
        interval: 40
        repeat: false
        onTriggered: {
            var act = root.pendingAction
            root.pendingAction = null
            if (act) act()
        }
    }

    Timer {
        id: refreshTimer
        interval: 70
        repeat: false
        onTriggered: if (root.panelOpen) root.refresh()
    }

    Timer {
        id: focusTimer
        interval: 50
        repeat: true
        running: false
        property int attempts: 0
        onTriggered: {
            searchInput.forceActiveFocus()
            attempts++
            if (attempts >= 8) { running = false; attempts = 0 }
        }
    }

    Connections {
        target: Hyprland
        function onRawEvent(e) {
            if (!root.panelOpen) return
            var n = e.name
            if (n === "openwindow" || n === "closewindow" || n === "movewindow" || n === "movewindowv2"
                || n === "workspace" || n === "workspacev2" || n === "activespecial" || n === "activewindow"
                || n === "windowtitle" || n === "changefloatingmode" || n === "fullscreen") {
                refreshTimer.restart()
            }
        }
    }

    Process {
        id: monProc
        command: ["hyprctl", "monitors", "-j"]
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    var arr = JSON.parse(text || "[]")
                    var byId = {}, byName = {}, focusedMon = null
                    for (var i = 0; i < arr.length; i++) {
                        var m = arr[i]
                        var res = Array.isArray(m.reserved) ? m.reserved : [0, 0, 0, 0]
                        var info = {
                            id: m.id,
                            name: m.name,
                            x: m.x || 0,
                            y: m.y || 0,
                            width: Math.max(320, (m.width || 1920) / (m.scale || 1)),
                            height: Math.max(200, (m.height || 1080) / (m.scale || 1)),
                            resL: res[0] || 0, resT: res[1] || 0, resR: res[2] || 0, resB: res[3] || 0,
                            activeWs: String((m.activeWorkspace && m.activeWorkspace.name) ? m.activeWorkspace.name : "1"),
                            specialWs: String((m.specialWorkspace && m.specialWorkspace.name) ? m.specialWorkspace.name : "")
                        }
                        byId[m.id] = info
                        byName[m.name] = info
                        if (m.focused) focusedMon = info
                    }
                    root.monitorsById = byId
                    root.monitorsByName = byName
                    var pick = focusedMon || byName[root.screenName] || byName["eDP-1"]
                    if (pick) {
                        root.currentWs = pick.activeWs
                        root.activeSpecial = pick.specialWs
                        if (root.tab === 0 && !root.dragging) {
                            var idx = root.normalDesks.indexOf(pick.activeWs)
                            if (idx >= 0) root.selIdx = idx
                        }
                    }
                } catch (e) {}
            }
        }
    }

    Process {
        id: clientProc
        command: ["hyprctl", "clients", "-j"]
        stdout: StdioCollector {
            onStreamFinished: {
                if (!root.panelOpen) return
                try {
                    var arr = JSON.parse(text || "[]")
                    var out = []
                    for (var i = 0; i < arr.length; i++) {
                        var c = arr[i]
                        if (!c || !c.mapped) continue
                        var wsName = String((c.workspace && c.workspace.name) ? c.workspace.name : "")
                        if (!wsName || wsName === "99") continue
                        var clsStr = String(c["class"] || c.initialClass || "")
                        out.push({
                            address: String(c.address || ""),
                            cls: clsStr,
                            icon: root.iconFor(clsStr),
                            title: String(c.title || c.initialTitle || ""),
                            workspace: wsName,
                            monitor: (c.monitor !== undefined) ? c.monitor : 0,
                            x: c.at ? c.at[0] : 0,
                            y: c.at ? c.at[1] : 0,
                            width: c.size ? c.size[0] : 640,
                            height: c.size ? c.size[1] : 400,
                            floating: !!c.floating,
                            pinned: !!c.pinned,
                            focusHistoryID: (c.focusHistoryID !== undefined) ? c.focusHistoryID : 999
                        })
                    }
                    out.sort(function(a, b) { return b.focusHistoryID - a.focusHistoryID })
                    var sig = JSON.stringify(out)
                    if (sig !== root.clientsSig) {
                        root.clientsSig = sig
                        root.clients = out
                    }
                    if (!root.dragging) root.movedOverrides = ({})
                } catch (e) {}
            }
        }
    }

    // ── Backdrop overlay ──
    Rectangle {
        anchors.fill: parent
        color: root.panelOpen ? Qt.rgba(10/255, 10/255, 10/255, 0.78) : "transparent"
        Behavior on color { ColorAnimation { duration: 220 } }
        MouseArea {
            anchors.fill: parent
            enabled: root.panelOpen
            onClicked: root.closePanel()
        }
    }

    // ── Panel host (clip + wipe) ──
    Item {
        id: panelHost
        property real closeOffset: 0
        x: (root.screenW - root.lw) / 2
        y: (root.screenH - root.lh) / 2
        width:  root.lw
        height: root.lh
        clip:   true
        visible: root.panelOpen || wipeReveal.running || wipeHide.running

        Rectangle {
            anchors.fill: parent
            transform: Translate { x: panelHost.closeOffset }
            color: root.paper
            border.color: root.ink
            border.width: 1

            // Fine technical grid
            Repeater {
                model: Math.floor(root.lw / 20) + 1
                Rectangle { x: index * 20; y: 0; width: 1; height: root.lh; color: root.lineVsoft }
            }
            Repeater {
                model: Math.floor(root.lh / 20) + 1
                Rectangle { x: 0; y: index * 20; width: root.lw; height: 1; color: root.lineVsoft }
            }

            // Scanline
            Rectangle {
                id: scanLine
                x: 0; width: root.lw; height: 2; z: 20; opacity: 0
                gradient: Gradient {
                    orientation: Gradient.Horizontal
                    GradientStop { position: 0.0; color: "transparent" }
                    GradientStop { position: 0.5; color: root.accent }
                    GradientStop { position: 1.0; color: "transparent" }
                }
                NumberAnimation on y {
                    id: scanAnim; from: 0; to: root.lh; duration: 680; running: false
                    easing.type: Easing.Linear
                    onStarted:  scanLine.opacity = 1
                    onFinished: scanLine.opacity = 0
                }
            }

            // ── HEADER ──
            Item {
                id: header
                width: parent.width
                height: 52

                Row {
                    anchors { left: parent.left; leftMargin: 24; verticalCenter: parent.verticalCenter }
                    spacing: 14

                    Item {
                        width: titleLabel.implicitWidth + 24
                        height: 28
                        Text {
                            id: titleLabel
                            anchors.centerIn: parent
                            text: "OVERVIEW"
                            font.family: Theme.mono; font.pixelSize: 12; font.letterSpacing: 3; font.weight: Font.Medium
                            color: root.inkStrong
                        }
                        Rectangle { x: 0; y: 0; width: 7; height: 1; color: root.ink }
                        Rectangle { x: 0; y: 0; width: 1; height: 7; color: root.ink }
                        Rectangle { x: parent.width - 7; y: parent.height - 1; width: 7; height: 1; color: root.ink }
                        Rectangle { x: parent.width - 1; y: parent.height - 7; width: 1; height: 7; color: root.ink }
                    }
                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: "//"
                        font.family: Theme.mono; font.pixelSize: 11; color: root.ink
                    }
                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: "ワークスペース"
                        font.family: Theme.mono; font.pixelSize: 11; font.letterSpacing: 2; color: "#aaa5a0"
                    }
                }

                Row {
                    anchors { right: parent.right; rightMargin: 24; verticalCenter: parent.verticalCenter }
                    spacing: 16

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: String(root.totalWindows).padStart(2, "0") + " WINDOWS · " + String(root.occupiedDesks).padStart(2, "0") + " DESKS"
                        font.family: Theme.mono; font.pixelSize: 10; font.letterSpacing: 1.5; color: "#b0aba6"
                    }
                    Rectangle {
                        anchors.verticalCenter: parent.verticalCenter
                        width: 1; height: 14; color: Qt.alpha(root.ink, 0.4)
                    }

                    // Mode toggle (DESKS / SPECIALS)
                    Row {
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 6
                        Repeater {
                            model: ["DESKS", "SPECIALS"]
                            delegate: Rectangle {
                                width: 84; height: 24
                                readonly property bool active: root.tab === index
                                color: active ? root.ink : (tMa.containsMouse ? Qt.rgba(232/255, 232/255, 232/255, 0.06) : "transparent")
                                border.width: 1; border.color: active ? root.ink : root.lineSoft
                                Text {
                                    anchors.centerIn: parent; text: modelData
                                    font.family: Theme.mono; font.pixelSize: 10; font.letterSpacing: 1.5
                                    color: parent.active ? "#0a0a0a" : (tMa.containsMouse ? root.inkStrong : root.inkSoft)
                                }
                                MouseArea {
                                    id: tMa; anchors.fill: parent; hoverEnabled: true
                                    onClicked: { root.tab = index; searchInput.forceActiveFocus() }
                                }
                            }
                        }
                    }
                }
                Rectangle { anchors.bottom: parent.bottom; width: parent.width; height: 1; color: root.lineSoft }
            }

            // ── SEARCH BAR ──
            Item {
                id: searchBar
                anchors.top: header.bottom
                width: parent.width
                height: 46

                Rectangle {
                    anchors { fill: parent; leftMargin: 20; rightMargin: 20; topMargin: 7; bottomMargin: 7 }
                    color: "transparent"
                    border.width: 1
                    border.color: Qt.alpha(root.ink, 0.42)
                    Rectangle {
                        anchors { left: parent.left; top: parent.top; bottom: parent.bottom }
                        width: 3; color: root.ink
                    }
                }

                Row {
                    anchors { left: parent.left; right: parent.right; verticalCenter: parent.verticalCenter; leftMargin: 32; rightMargin: 32 }
                    spacing: 10
                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: "▸"
                        font.family: root.uiFont; font.pixelSize: 13; color: root.ink
                    }
                    FocusScope {
                        width: parent.width - 180; height: 30
                        anchors.verticalCenter: parent.verticalCenter
                        focus: root.panelOpen

                        TextInput {
                            id: searchInput
                            anchors.fill: parent
                            verticalAlignment: TextInput.AlignVCenter
                            font.family: root.uiFont; font.pixelSize: 14
                            color: root.inkStrong
                            cursorVisible: activeFocus
                            focus: true
                            selectByMouse: true
                            text: root.queryText

                            onTextEdited: root.queryText = text

                            Keys.onEscapePressed: {
                                if (text !== "") { text = ""; root.queryText = "" }
                                else root.closePanel()
                            }
                            Keys.onLeftPressed:  function(ev) { if (text === "") { root.stepCursor(-1, 0); ev.accepted = true } }
                            Keys.onRightPressed: function(ev) { if (text === "") { root.stepCursor(1, 0);  ev.accepted = true } }
                            Keys.onUpPressed:    function(ev) { if (text === "") { root.stepCursor(0, -1); ev.accepted = true } }
                            Keys.onDownPressed:  function(ev) { if (text === "") { root.stepCursor(0, 1);  ev.accepted = true } }
                            Keys.onTabPressed:   function(ev) { root.tab = (root.tab + 1) % 2; ev.accepted = true }
                            Keys.onReturnPressed: {
                                if (root.query !== "" && root.matchingWindows.length > 0) {
                                    root.jumpToWindow(root.matchingWindows[0])
                                } else if (root.tab === 0) {
                                    root.jumpToWs(root.normalDesks[root.selIdx])
                                } else {
                                    root.jumpToWs(root.specialDesks[root.selIdx].ws)
                                }
                            }
                            Keys.onPressed: function(ev) {
                                if (text !== "") return
                                if (ev.key >= Qt.Key_1 && ev.key <= Qt.Key_9 && ev.modifiers === Qt.NoModifier) {
                                    root.jumpToWs(String(ev.key - Qt.Key_0))
                                    ev.accepted = true
                                } else if (ev.key === Qt.Key_0 && ev.modifiers === Qt.NoModifier) {
                                    root.jumpToWs("10")
                                    ev.accepted = true
                                }
                            }

                            Text {
                                visible: parent.text === ""
                                anchors.verticalCenter: parent.verticalCenter
                                text: "Search windows or press 1–0 to jump..."
                                font: searchInput.font
                                color: "#88827d"
                            }
                        }
                    }

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: root.dragging && root.dropTargetLabel
                              ? ("DROP → " + root.dropTargetLabel)
                              : ("♦ WS " + root.currentWs.padStart(2, "0"))
                        font.family: Theme.mono; font.pixelSize: 10; font.letterSpacing: 1.5
                        color: root.ink
                    }
                }
                Rectangle { anchors.bottom: parent.bottom; width: parent.width; height: 1; color: root.lineSoft }
            }

            // ── MAIN WORKSPACE STAGE ──
            Item {
                id: panelBody
                anchors { top: searchBar.bottom; bottom: footer.top; left: parent.left; right: parent.right }

                // Quick matching-windows strip when searching
                Rectangle {
                    id: matchStrip
                    visible: root.query !== ""
                    anchors { top: parent.top; left: parent.left; right: parent.right; margins: 14 }
                    height: visible ? 38 : 0
                    color: Qt.rgba(16/255, 16/255, 16/255, 0.92)
                    border.width: 1; border.color: root.ink

                    Row {
                        anchors { fill: parent; leftMargin: 12; rightMargin: 12 }
                        spacing: 10
                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: root.matchingWindows.length + " MATCH"
                            font.family: Theme.mono; font.pixelSize: 9; font.letterSpacing: 1.5; color: root.ink
                        }
                        Repeater {
                            model: root.matchingWindows.slice(0, 5)
                            delegate: Rectangle {
                                anchors.verticalCenter: parent.verticalCenter
                                width: Math.min(220, mTxt.implicitWidth + 18)
                                height: 24
                                color: index === 0 ? root.ink : (mMa.containsMouse ? Qt.rgba(204/255, 21/255, 21/255, 0.25) : "transparent")
                                border.width: 1; border.color: root.lineSoft
                                Text {
                                    id: mTxt
                                    anchors { fill: parent; leftMargin: 8; rightMargin: 8 }
                                    verticalAlignment: Text.AlignVCenter
                                    elide: Text.ElideRight
                                    text: root.appName(modelData) + " · " + root.effectiveWs(modelData).replace("special:", "")
                                    font.family: root.uiFont; font.pixelSize: 11
                                    color: index === 0 ? "#0a0a0a" : root.inkStrong
                                }
                                MouseArea {
                                    id: mMa; anchors.fill: parent; hoverEnabled: true
                                    onClicked: root.jumpToWindow(modelData)
                                }
                            }
                        }
                    }
                }

                // ── TAB 0: 5x2 NORMAL WORKSPACES + SPECIAL DOCK ──
                Item {
                    visible: root.tab === 0
                    anchors {
                        top: matchStrip.visible ? matchStrip.bottom : parent.top
                        bottom: parent.bottom
                        left: parent.left
                        right: parent.right
                        margins: 18
                    }

                    Grid {
                        id: deskGrid
                        width: parent.width
                        height: parent.height - 92
                        columns: 5
                        rows: 2
                        columnSpacing: 12
                        rowSpacing: 12
                        readonly property real cellW: (width - columnSpacing * 4) / 5
                        readonly property real cellH: (height - rowSpacing) / 2

                        Repeater {
                            id: normalCells
                            model: root.normalDesks
                            delegate: Item {
                                id: wsCell
                                width: deskGrid.cellW
                                height: deskGrid.cellH
                                readonly property string wsId: modelData
                                readonly property var wsWins: root.windowsOn(wsId)
                                readonly property bool isCurrent: root.currentWs === wsId
                                readonly property bool isSel: root.selIdx === index
                                readonly property bool isDrop: root.dragging && root.dropTargetWs === wsId

                                Rectangle {
                                    anchors.fill: parent
                                    color: wsCell.isDrop
                                           ? Qt.rgba(204/255, 21/255, 21/255, 0.22)
                                           : (wsCell.isCurrent ? Qt.rgba(24/255, 14/255, 14/255, 0.90) : Qt.rgba(14/255, 14/255, 14/255, 0.84))
                                    border.width: (wsCell.isDrop || wsCell.isSel || wsCell.isCurrent) ? 2 : 1
                                    border.color: (wsCell.isDrop || wsCell.isSel || wsCell.isCurrent) ? root.ink : root.lineSoft
                                }

                                // Corner brackets on active workspace
                                Rectangle { visible: wsCell.isCurrent; x: 0; y: 0; width: 10; height: 2; color: root.inkStrong }
                                Rectangle { visible: wsCell.isCurrent; x: 0; y: 0; width: 2; height: 10; color: root.inkStrong }
                                Rectangle { visible: wsCell.isCurrent; x: parent.width - 10; y: parent.height - 2; width: 10; height: 2; color: root.inkStrong }
                                Rectangle { visible: wsCell.isCurrent; x: parent.width - 2; y: parent.height - 10; width: 2; height: 10; color: root.inkStrong }

                                MouseArea {
                                    anchors.fill: parent
                                    onClicked: root.jumpToWs(wsCell.wsId)
                                }

                                // Cell header
                                Item {
                                    id: cellHdr
                                    width: parent.width
                                    height: 26
                                    Row {
                                        anchors { left: parent.left; leftMargin: 8; verticalCenter: parent.verticalCenter }
                                        spacing: 6
                                        Text {
                                            text: wsCell.wsId.padStart(2, "0")
                                            font.family: root.uiBoldFont; font.pixelSize: 12
                                            color: wsCell.isCurrent ? root.ink : root.inkStrong
                                        }
                                        Text {
                                            anchors.verticalCenter: parent.verticalCenter
                                            width: wsCell.width - 85
                                            elide: Text.ElideRight
                                            text: root.deskSummary(wsCell.wsId)
                                            font.family: Theme.mono; font.pixelSize: 9; font.letterSpacing: 0.5
                                            color: root.inkSoft
                                        }
                                    }
                                    Rectangle {
                                        visible: wsCell.isCurrent
                                        anchors { right: parent.right; rightMargin: 6; verticalCenter: parent.verticalCenter }
                                        width: 40; height: 15; color: root.ink
                                        Text {
                                            anchors.centerIn: parent; text: "♦ NOW"
                                            font.family: Theme.mono; font.pixelSize: 8; font.letterSpacing: 0.8; color: "#0a0a0a"
                                        }
                                    }
                                    Rectangle { anchors.bottom: parent.bottom; width: parent.width; height: 1; color: root.lineVsoft }
                                }

                                // Scaled live preview canvas
                                Item {
                                    id: previewArea
                                    anchors { top: cellHdr.bottom; bottom: parent.bottom; left: parent.left; right: parent.right; margins: 6 }
                                    clip: true

                                    // Empty watermark
                                    Text {
                                        visible: wsCell.wsWins.length === 0
                                        anchors.centerIn: parent
                                        text: wsCell.wsId.padStart(2, "0")
                                        font.family: Theme.mono; font.pixelSize: 28; font.letterSpacing: 3
                                        color: Qt.rgba(204/255, 21/255, 21/255, 0.14)
                                    }

                                    Repeater {
                                        model: wsCell.wsWins
                                        delegate: Item {
                                            id: winTile
                                            readonly property var w: modelData
                                            readonly property var mon: root.monitorsById[w.monitor] || root.activeMonitor
                                            readonly property real sx: previewArea.width / Math.max(1, mon.width)
                                            readonly property real sy: previewArea.height / Math.max(1, mon.height)
                                            readonly property bool isMatch: root.query !== "" && root.matchesQuery(w)
                                            readonly property bool dimmed: root.query !== "" && !isMatch
                                            readonly property bool isDragged: root.dragging && root.dragWin && root.dragWin.address === w.address

                                            x: Math.max(0, Math.min(previewArea.width - 24, (w.x - mon.x) * sx))
                                            y: Math.max(0, Math.min(previewArea.height - 18, (w.y - mon.y) * sy))
                                            width:  Math.max(28, Math.min(previewArea.width - x, w.width * sx))
                                            height: Math.max(20, Math.min(previewArea.height - y, w.height * sy))
                                            opacity: isDragged ? 0.25 : (dimmed ? 0.22 : 1.0)

                                            Rectangle {
                                                anchors.fill: parent
                                                color: "#0e0e0e"
                                                border.width: (tileMa.containsMouse || winTile.isMatch) ? 2 : 1
                                                border.color: (tileMa.containsMouse || winTile.isMatch) ? root.ink : Qt.rgba(232/255, 232/255, 232/255, 0.24)
                                            }

                                            ScreencopyView {
                                                anchors { fill: parent; margins: 1 }
                                                captureSource: root.toplevelFor(winTile.w.address)
                                                live: root.panelOpen
                                                visible: captureSource !== null
                                            }

                                            // App title badge overlay
                                            Rectangle {
                                                anchors { left: parent.left; right: parent.right; bottom: parent.bottom; margins: 1 }
                                                height: Math.min(18, parent.height - 2)
                                                color: tileMa.containsMouse ? root.ink : Qt.rgba(10/255, 10/255, 10/255, 0.84)
                                                Text {
                                                    anchors { fill: parent; leftMargin: 4; rightMargin: 4 }
                                                    verticalAlignment: Text.AlignVCenter
                                                    elide: Text.ElideRight
                                                    text: root.appName(winTile.w)
                                                    font.family: root.uiFont; font.pixelSize: 9
                                                    color: tileMa.containsMouse ? "#0a0a0a" : root.inkStrong
                                                }
                                            }

                                            MouseArea {
                                                id: tileMa
                                                anchors.fill: parent
                                                hoverEnabled: true
                                                acceptedButtons: Qt.LeftButton | Qt.MiddleButton
                                                property real pressX: 0
                                                property real pressY: 0
                                                property bool moved: false

                                                onPressed: function(mouse) {
                                                    if (mouse.button === Qt.MiddleButton) {
                                                        root.closeWindow(winTile.w)
                                                        return
                                                    }
                                                    pressX = mouse.x
                                                    pressY = mouse.y
                                                    moved = false
                                                }
                                                onPositionChanged: function(mouse) {
                                                    if (!(mouse.buttons & Qt.LeftButton)) return
                                                    if (!moved && (Math.abs(mouse.x - pressX) > 6 || Math.abs(mouse.y - pressY) > 6)) {
                                                        moved = true
                                                        root.dragging = true
                                                        root.dragWin = winTile.w
                                                        root.frozenClients = root.clients.slice()
                                                    }
                                                    if (moved) {
                                                        var pt = winTile.mapToItem(panelBody, mouse.x, mouse.y)
                                                        root.dragX = pt.x
                                                        root.dragY = pt.y
                                                        var hit = root.hitTestDrop(pt.x, pt.y)
                                                        root.dropTargetWs = hit.ws
                                                        root.dropTargetLabel = hit.label
                                                    }
                                                }
                                                onReleased: function(mouse) {
                                                    if (mouse.button !== Qt.LeftButton) return
                                                    if (moved) {
                                                        var tgt = root.dropTargetWs
                                                        var dw = root.dragWin
                                                        root.dragging = false
                                                        root.dragWin = null
                                                        root.frozenClients = null
                                                        root.dropTargetWs = ""
                                                        root.dropTargetLabel = ""
                                                        if (tgt && dw) root.moveWindowTo(dw, tgt)
                                                    } else {
                                                        root.jumpToWindow(winTile.w)
                                                    }
                                                    moved = false
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }

                    // Special Workspaces Dock
                    Item {
                        anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
                        height: 76

                        Text {
                            id: spLabel
                            text: "SPECIAL WORKSPACES  //  CLICK TO TOGGLE OR DROP WINDOWS"
                            font.family: Theme.mono; font.pixelSize: 9; font.letterSpacing: 1.5; color: root.inkSoft
                        }

                        Row {
                            id: dockRow
                            anchors { top: spLabel.bottom; topMargin: 8; left: parent.left; right: parent.right; bottom: parent.bottom }
                            spacing: 12
                            readonly property real cardW: (width - spacing * (root.specialDesks.length - 1)) / root.specialDesks.length

                            Repeater {
                                id: dockCells
                                model: root.specialDesks
                                delegate: Rectangle {
                                    id: dockCard
                                    width: dockRow.cardW
                                    height: dockRow.height
                                    readonly property bool active: root.activeSpecial === modelData.ws
                                    readonly property bool isDrop: root.dragging && root.dropTargetWs === modelData.ws
                                    readonly property int winCount: root.windowsOn(modelData.ws).length
                                    color: isDrop
                                           ? Qt.rgba(204/255, 21/255, 21/255, 0.25)
                                           : (active ? Qt.rgba(204/255, 21/255, 21/255, 0.16) : Qt.rgba(14/255, 14/255, 14/255, 0.85))
                                    border.width: (isDrop || active || dMa.containsMouse) ? 2 : 1
                                    border.color: (isDrop || active || dMa.containsMouse) ? root.ink : root.lineSoft

                                    Row {
                                        anchors { fill: parent; leftMargin: 14; rightMargin: 14 }
                                        spacing: 12
                                        Rectangle {
                                            anchors.verticalCenter: parent.verticalCenter
                                            width: 28; height: 28
                                            color: dockCard.active ? root.ink : "transparent"
                                            border.width: 1; border.color: root.ink
                                            Text {
                                                anchors.centerIn: parent; text: modelData.key
                                                font.family: Theme.mono; font.pixelSize: 12; font.weight: Font.Medium
                                                color: dockCard.active ? "#0a0a0a" : root.ink
                                            }
                                        }
                                        Column {
                                            anchors.verticalCenter: parent.verticalCenter
                                            spacing: 2
                                            Text {
                                                text: modelData.label + (dockCard.winCount > 0 ? (" [" + dockCard.winCount + "]") : "")
                                                font.family: root.uiBoldFont; font.pixelSize: 11; font.letterSpacing: 1.5
                                                color: root.inkStrong
                                            }
                                            Text {
                                                text: root.deskSummary(modelData.ws)
                                                font.family: root.uiFont; font.pixelSize: 10; color: root.inkSoft
                                            }
                                        }
                                    }

                                    MouseArea {
                                        id: dMa; anchors.fill: parent; hoverEnabled: true
                                        onClicked: root.jumpToWs(modelData.ws)
                                    }
                                }
                            }
                        }
                    }
                }

                // ── TAB 1: FULL SPECIAL WORKSPACES VIEW + 1..10 DOCK ──
                Item {
                    visible: root.tab === 1
                    anchors {
                        top: matchStrip.visible ? matchStrip.bottom : parent.top
                        bottom: parent.bottom
                        left: parent.left
                        right: parent.right
                        margins: 18
                    }

                    Row {
                        id: specialGrid
                        width: parent.width
                        height: parent.height - 64
                        spacing: 14
                        readonly property real cardW: (width - spacing * (root.specialDesks.length - 1)) / root.specialDesks.length

                        Repeater {
                            id: specialCells
                            model: root.specialDesks
                            delegate: Item {
                                id: spCell
                                width: specialGrid.cardW
                                height: specialGrid.height
                                readonly property string wsId: modelData.ws
                                readonly property var wsWins: root.windowsOn(wsId)
                                readonly property bool isSel: root.selIdx === index
                                readonly property bool isDrop: root.dragging && root.dropTargetWs === wsId

                                Rectangle {
                                    anchors.fill: parent
                                    color: spCell.isDrop ? Qt.rgba(204/255, 21/255, 21/255, 0.22) : Qt.rgba(14/255, 14/255, 14/255, 0.86)
                                    border.width: (spCell.isDrop || spCell.isSel || root.activeSpecial === spCell.wsId) ? 2 : 1
                                    border.color: (spCell.isDrop || spCell.isSel || root.activeSpecial === spCell.wsId) ? root.ink : root.lineSoft
                                }

                                MouseArea { anchors.fill: parent; onClicked: root.jumpToWs(spCell.wsId) }

                                Item {
                                    id: spHdr
                                    width: parent.width; height: 36
                                    Row {
                                        anchors { left: parent.left; leftMargin: 12; verticalCenter: parent.verticalCenter }
                                        spacing: 10
                                        Text { text: "SUPER+" + modelData.key; font.family: Theme.mono; font.pixelSize: 10; color: root.ink }
                                        Text { text: modelData.label; font.family: root.uiBoldFont; font.pixelSize: 13; font.letterSpacing: 1.5; color: root.inkStrong }
                                    }
                                    Text {
                                        anchors { right: parent.right; rightMargin: 12; verticalCenter: parent.verticalCenter }
                                        text: spCell.wsWins.length + " WIN"
                                        font.family: Theme.mono; font.pixelSize: 10; color: root.inkSoft
                                    }
                                    Rectangle { anchors.bottom: parent.bottom; width: parent.width; height: 1; color: root.lineSoft }
                                }

                                Column {
                                    anchors { top: spHdr.bottom; bottom: parent.bottom; left: parent.left; right: parent.right; margins: 10 }
                                    spacing: 8
                                    Text {
                                        visible: spCell.wsWins.length === 0
                                        text: "▸ EMPTY · " + modelData.sub
                                        font.family: Theme.mono; font.pixelSize: 10; color: root.inkSoft
                                    }
                                    Repeater {
                                        model: spCell.wsWins
                                        delegate: Rectangle {
                                            width: parent.width; height: 42
                                            color: spWinMa.containsMouse ? root.ink : Qt.rgba(22/255, 22/255, 22/255, 0.9)
                                            border.width: 1; border.color: root.lineSoft
                                            Row {
                                                anchors { fill: parent; leftMargin: 10; rightMargin: 10 }
                                                spacing: 8
                                                Text {
                                                    anchors.verticalCenter: parent.verticalCenter
                                                    text: root.appName(modelData)
                                                    font.family: root.uiBoldFont; font.pixelSize: 12
                                                    color: spWinMa.containsMouse ? "#0a0a0a" : root.inkStrong
                                                }
                                                Text {
                                                    anchors.verticalCenter: parent.verticalCenter
                                                    width: parent.width - 110
                                                    elide: Text.ElideRight
                                                    text: modelData.title
                                                    font.family: root.uiFont; font.pixelSize: 10
                                                    color: spWinMa.containsMouse ? "#0a0a0a" : root.inkSoft
                                                }
                                            }
                                            MouseArea {
                                                id: spWinMa; anchors.fill: parent; hoverEnabled: true
                                                acceptedButtons: Qt.LeftButton | Qt.MiddleButton
                                                onClicked: function(m) {
                                                    if (m.button === Qt.MiddleButton) root.closeWindow(modelData)
                                                    else root.jumpToWindow(modelData)
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }

                    // Bottom 1..10 quick jump / drop bar
                    Row {
                        id: normalDockRow
                        anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
                        height: 44
                        spacing: 8
                        readonly property real pillW: (width - spacing * 9) / 10

                        Repeater {
                            id: normalDockCells
                            model: root.normalDesks
                            delegate: Rectangle {
                                width: normalDockRow.pillW; height: 44
                                readonly property bool isDrop: root.dragging && root.dropTargetWs === modelData
                                color: isDrop ? Qt.rgba(204/255, 21/255, 21/255, 0.28)
                                              : (root.currentWs === modelData ? root.ink : Qt.rgba(14/255, 14/255, 14/255, 0.85))
                                border.width: 1; border.color: (isDrop || nMa.containsMouse) ? root.ink : root.lineSoft
                                Text {
                                    anchors.centerIn: parent
                                    text: modelData.padStart(2, "0")
                                    font.family: Theme.mono; font.pixelSize: 12
                                    color: root.currentWs === modelData ? "#0a0a0a" : root.inkStrong
                                }
                                MouseArea {
                                    id: nMa; anchors.fill: parent; hoverEnabled: true
                                    onClicked: root.jumpToWs(modelData)
                                }
                            }
                        }
                    }
                }

                // Floating Drag Ghost Pill
                Rectangle {
                    visible: root.dragging && root.dragWin !== null
                    x: root.dragX - width / 2
                    y: root.dragY - height / 2
                    z: 40
                    width: ghostTxt.implicitWidth + 24
                    height: 30
                    color: root.ink
                    border.width: 1; border.color: root.inkStrong
                    Text {
                        id: ghostTxt
                        anchors.centerIn: parent
                        text: root.dragWin ? (root.appName(root.dragWin) + (root.dropTargetLabel ? (" → " + root.dropTargetLabel) : "")) : ""
                        font.family: root.uiBoldFont; font.pixelSize: 11; color: "#0a0a0a"
                    }
                }
            }

            // ── FOOTER ──
            Item {
                id: footer
                anchors.bottom: parent.bottom
                width: parent.width
                height: 44
                readonly property bool reducedMotion: Quickshell.env("TSUGUMORI_REDUCED_MOTION") === "1"
                Rectangle { anchors.top: parent.top; width: parent.width; height: 1; color: root.lineSoft }

                Text {
                    anchors { left: parent.left; leftMargin: 24; verticalCenter: parent.verticalCenter }
                    text: "←↑↓→ SELECT  ·  ↵ JUMP  ·  1-0 DESK  ·  TAB SPECIALS  ·  DRAG MOVE  ·  MMB CLOSE  ·  ESC CLOSE"
                    font.family: Theme.mono; font.pixelSize: 9; font.letterSpacing: 1.3; color: root.inkSoft
                }

                Row {
                    anchors { right: parent.right; rightMargin: 24; verticalCenter: parent.verticalCenter }
                    spacing: 8
                    MenuFooterButton {
                        text: "CLOSE"
                        reducedMotion: footer.reducedMotion
                        onClicked: root.closePanel()
                    }
                }
            }
        }

        // Wipe curtain matching Menu.qml
        CurtainSurface {
            id: wipeCurtain
            anchors { top: parent.top; bottom: parent.bottom }
            transform: Translate { x: panelHost.closeOffset }
            z: 50; width: 2; x: root.lw - 2
        }
    }

    // ── WIPE ANIMATIONS ──
    SequentialAnimation {
        id: wipeReveal
        onStarted: {
            panelHost.visible = true
            panelHost.closeOffset = 0
            panelHost.x = (root.screenW - root.lw) / 2 + root.lw + 2
            wipeCurtain.x = 0
            wipeCurtain.width = root.lw
        }
        NumberAnimation {
            target: panelHost; property: "x"
            from: (root.screenW - root.lw) / 2 + root.lw + 2; to: (root.screenW - root.lw) / 2
            duration: 340; easing.type: Easing.OutExpo
        }
        ParallelAnimation {
            NumberAnimation { target: wipeCurtain; property: "x";     from: 0;       to: root.lw - 2; duration: 240; easing.type: Easing.OutExpo }
            NumberAnimation { target: wipeCurtain; property: "width"; from: root.lw; to: 2;           duration: 240; easing.type: Easing.OutExpo }
        }
        onFinished: {
            wipeCurtain.width = 0
            scanAnim.start()
            focusTimer.attempts = 0
            focusTimer.restart()
        }
    }

    ParallelAnimation {
        id: wipeHide
        onStarted: wipeCurtain.x = root.lw - wipeCurtain.width
        ParallelAnimation {
            NumberAnimation {
                target: wipeCurtain; property: "x"; to: 0; duration: 260
                easing.type: Easing.BezierSpline
                easing.bezierCurve: [0.76, 0, 0.24, 1, 1, 1]
            }
            NumberAnimation {
                target: wipeCurtain; property: "width"; to: root.lw; duration: 260
                easing.type: Easing.BezierSpline
                easing.bezierCurve: [0.76, 0, 0.24, 1, 1, 1]
            }
        }
        SequentialAnimation {
            PauseAnimation { duration: 150 }
            NumberAnimation {
                target: panelHost; property: "closeOffset"; to: root.lw * 1.02; duration: 300
                easing.type: Easing.BezierSpline
                easing.bezierCurve: [0.76, 0, 0.24, 1, 1, 1]
            }
        }
        onFinished: {
            panelHost.visible = false
            root.wipeHideRunning = false
            if (!root.panelOpen) root.movedOverrides = ({})
        }
    }

    // ── PUBLIC API ──
    function openPanel() {
        if (panelOpen) return
        panelOpen = true
        pendingAction = null
        dragging = false
        dragWin = null
        frozenClients = null
        dropTargetWs = ""
        dropTargetLabel = ""
        queryText = ""
        searchInput.text = ""
        tab = 0
        wipeHide.stop()
        wipeReveal.start()
        refresh()
    }

    function closePanel() {
        if (!panelOpen) return
        panelOpen = false
        wipeHideRunning = true
        dragging = false
        dragWin = null
        frozenClients = null
        dropTargetWs = ""
        dropTargetLabel = ""
        wipeReveal.stop()
        wipeHide.start()
    }
}
