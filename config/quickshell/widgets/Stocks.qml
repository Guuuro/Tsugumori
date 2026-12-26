import QtQuick
import Quickshell
import Quickshell.Io
import "../components"
import "../theme"

// Tsugumori Markets & Watchlist HUD (Super+G).
// Styled in Knights of Sidonia / NieR crimson-black cockpit aesthetic matching Menu.qml.
Item {
    id: root

    readonly property int lw: 1120
    readonly property int lh: 680
    property real screenW: 1920
    property real screenH: 1080

    property bool panelOpen: false
    property bool wipeHideRunning: false

    readonly property string scriptPath: String(Qt.resolvedUrl("../scripts/stocks.py")).replace(/^file:\/\//, "")
    readonly property var filterLabels: ["ALL", "▲ UP", "▼ DOWN"]
    readonly property var ranges: [
        { id: "1d",  label: "1D" },
        { id: "5d",  label: "5D" },
        { id: "1mo", label: "1M" },
        { id: "6mo", label: "6M" },
        { id: "1y",  label: "1Y" }
    ]

    // Palette matching Menu.qml + tactical phosphor green for gains
    readonly property color paper:     Qt.rgba(10/255, 10/255, 10/255, 0.91)
    readonly property color panelBg:   Qt.rgba(16/255, 15/255, 14/255, 0.92)
    readonly property color ink:       "#cc1515"
    readonly property color accent:    "#9e1010"
    readonly property color inkStrong: "#e8e8e8"
    readonly property color inkSoft:   "#909090"
    readonly property color lineSoft:  Qt.rgba(204/255, 21/255, 21/255, 0.18)
    readonly property color lineVsoft: Qt.rgba(204/255, 21/255, 21/255, 0.08)
    readonly property color gainCol:   "#6dbf82"
    readonly property color lossCol:   "#cc1515"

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

    property var items: []
    property var fearGreed: null
    property var fx: null
    property string updatedAt: ""
    property bool syncing: false
    property bool adding: false
    property string statusMsg: ""

    property int filterIdx: 0
    property int sel: 0
    property int rangeIdx: 2 // default 1M
    property var chartCache: ({})
    property bool chartLoading: false
    property int hoverIdx: -1
    property string queryText: ""

    readonly property bool isAddMode: queryText.trim().indexOf("+") === 0
    readonly property string query: isAddMode ? "" : queryText.trim().toLowerCase()

    readonly property var view: items.filter(function(it) {
        if (filterIdx === 1 && !(Number(it.percent || 0) >= 0)) return false
        if (filterIdx === 2 && !(Number(it.percent || 0) < 0)) return false
        if (!query) return true
        var hay = (String(it.cleanSymbol || "") + " " + String(it.symbol || "") + " " + String(it.name || "") + " " + String(it.exchange || "")).toLowerCase()
        return hay.indexOf(query) >= 0
    })

    readonly property var cur: (sel >= 0 && sel < view.length) ? view[sel] : null
    readonly property string curRangeId: (rangeIdx >= 0 && rangeIdx < ranges.length) ? ranges[rangeIdx].id : "1mo"

    readonly property var activeChart: {
        if (!cur) return { prices: [], labels: [], refPrice: 0, percent: 0, isPositive: true }
        var key = cur.symbol + "|" + curRangeId
        if (chartCache[key] && chartCache[key].prices && chartCache[key].prices.length > 1) {
            return chartCache[key]
        }
        if (curRangeId === "1mo" && cur.spark && cur.spark.length > 1) {
            var mp = (cur.monthPercent !== undefined && cur.monthPercent !== null) ? cur.monthPercent : (cur.percent || 0)
            return {
                symbol: cur.symbol,
                range: "1mo",
                refPrice: cur.spark[0],
                prices: cur.spark,
                labels: cur.dates || [],
                percent: mp,
                isPositive: Number(mp) >= 0
            }
        }
        return {
            symbol: cur.symbol,
            range: curRangeId,
            refPrice: cur.previousClose || cur.price || 0,
            prices: cur.spark || [],
            labels: cur.dates || [],
            percent: cur.percent || 0,
            isPositive: Number(cur.percent || 0) >= 0
        }
    }

    function fmtNum(v, currency, refMag) {
        if (v === null || v === undefined || isNaN(v)) return "—"
        var n = Number(v)
        var mag = Math.abs(refMag !== undefined ? Number(refMag) : n)
        var curCode = String(currency || "").toUpperCase()
        var dec = 2
        if (curCode === "IDR" || mag >= 10000) dec = 0
        else if (mag >= 1) dec = 2
        else if (mag > 0) dec = 4
        var fixed = n.toFixed(dec)
        var parts = fixed.split(".")
        parts[0] = parts[0].replace(/\B(?=(\d{3})+(?!\d))/g, ",")
        return parts.length > 1 ? parts[0] + "." + parts[1] : parts[0]
    }

    function fmtVol(v) {
        var n = Number(v || 0)
        if (!n) return "—"
        if (n >= 1e9) return (n / 1e9).toFixed(2) + "B"
        if (n >= 1e6) return (n / 1e6).toFixed(1) + "M"
        if (n >= 1e3) return (n / 1e3).toFixed(1) + "K"
        return String(Math.round(n))
    }

    function fmtPct(p) {
        if (p === null || p === undefined || isNaN(p)) return "0.00%"
        var n = Number(p)
        return (n >= 0 ? "+" : "") + n.toFixed(2) + "%"
    }

    function applyPayload(data) {
        if (!data || typeof data !== "object") return
        if (Array.isArray(data.items)) root.items = data.items
        if (data.fearGreed) root.fearGreed = data.fearGreed
        if (data.fx) root.fx = data.fx
        if (data.updatedAt) root.updatedAt = String(data.updatedAt)
        root.sel = Math.max(0, Math.min(root.sel, Math.max(0, root.view.length - 1)))
        chartCanvas.requestPaint()
    }

    function triggerSync() {
        if (syncProc.running) return
        root.syncing = true
        root.statusMsg = "SYNCING FEED..."
        syncProc.running = true
    }

    function addTicker(raw) {
        var clean = String(raw || "").replace(/^\+/, "").trim()
        if (!clean || addProc.running) return
        root.adding = true
        root.statusMsg = "ADDING " + clean.toUpperCase() + "..."
        addProc.command = ["python3", root.scriptPath, "add", clean]
        addProc.running = true
    }

    function removeCurrent() {
        if (!cur || remProc.running) return
        var sym = cur.symbol
        root.statusMsg = "REMOVED " + (cur.cleanSymbol || sym)
        remProc.command = ["python3", root.scriptPath, "remove", sym]
        remProc.running = true
    }

    function requestChart() {
        if (!cur) return
        var key = cur.symbol + "|" + curRangeId
        if (chartCache[key] && chartCache[key].prices && chartCache[key].prices.length > 1) {
            chartCanvas.requestPaint()
            return
        }
        if (curRangeId === "1mo" && cur.spark && cur.spark.length > 1) {
            chartCanvas.requestPaint()
            return
        }
        root.chartLoading = true
        chartProc.targetKey = key
        chartProc.command = ["python3", root.scriptPath, "chart", cur.symbol, curRangeId]
        chartProc.running = true
    }

    function stepSel(delta) {
        if (!view.length) return
        sel = Math.max(0, Math.min(sel + delta, view.length - 1))
    }

    onQueryChanged: sel = 0
    onFilterIdxChanged: sel = 0
    onViewChanged: sel = Math.max(0, Math.min(sel, Math.max(0, view.length - 1)))
    onSelChanged: {
        tickerList.positionViewAtIndex(sel, ListView.Contain)
        hoverIdx = -1
        loadChartTimer.restart()
    }
    onRangeIdxChanged: {
        hoverIdx = -1
        loadChartTimer.restart()
    }
    onActiveChartChanged: if (root.panelOpen) chartCanvas.requestPaint()
    onHoverIdxChanged: if (root.panelOpen) chartCanvas.requestPaint()

    Timer {
        id: loadChartTimer
        interval: 60
        repeat: false
        onTriggered: if (root.panelOpen) root.requestChart()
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

    // ── Backend processes ──
    Process {
        id: cachedProc
        command: ["python3", root.scriptPath, "cached"]
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    var data = JSON.parse(text || "{}")
                    root.applyPayload(data)
                    var age = Number(data.ageSeconds !== undefined ? data.ageSeconds : 9999)
                    if (!data.items || data.items.length === 0 || age > 90) {
                        root.triggerSync()
                    }
                } catch (e) {
                    root.triggerSync()
                }
            }
        }
    }

    Process {
        id: syncProc
        command: ["python3", root.scriptPath, "sync"]
        stdout: StdioCollector {
            onStreamFinished: {
                root.syncing = false
                try {
                    var data = JSON.parse(text || "{}")
                    root.chartCache = ({})
                    root.applyPayload(data)
                    root.statusMsg = ""
                    if (root.cur && root.curRangeId !== "1mo") loadChartTimer.restart()
                } catch (e) {
                    root.statusMsg = "SYNC FAILED"
                }
            }
        }
    }

    Process {
        id: addProc
        stdout: StdioCollector {
            onStreamFinished: {
                root.adding = false
                try {
                    var data = JSON.parse(text || "{}")
                    if (data.error) {
                        root.statusMsg = String(data.error).toUpperCase()
                        return
                    }
                    root.applyPayload(data)
                    root.queryText = ""
                    searchInput.text = ""
                    if (data.added && data.added.symbol) {
                        root.statusMsg = "ADDED " + (data.added.cleanSymbol || data.added.symbol)
                        for (var i = 0; i < root.view.length; i++) {
                            if (root.view[i].symbol === data.added.symbol) {
                                root.sel = i
                                break
                            }
                        }
                    } else {
                        root.statusMsg = ""
                    }
                } catch (e) {
                    root.statusMsg = "ADD FAILED"
                }
            }
        }
    }

    Process {
        id: remProc
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    var data = JSON.parse(text || "{}")
                    root.applyPayload(data)
                } catch (e) {}
            }
        }
    }

    Process {
        id: chartProc
        property string targetKey: ""
        stdout: StdioCollector {
            onStreamFinished: {
                root.chartLoading = false
                try {
                    var data = JSON.parse(text || "{}")
                    if (data && Array.isArray(data.prices) && data.prices.length > 1) {
                        var next = Object.assign({}, root.chartCache)
                        next[chartProc.targetKey] = data
                        root.chartCache = next
                    }
                } catch (e) {}
                chartCanvas.requestPaint()
            }
        }
    }

    // ── Backdrop overlay ──
    Rectangle {
        anchors.fill: parent
        color: root.panelOpen ? Qt.rgba(10/255, 10/255, 10/255, 0.76) : "transparent"
        Behavior on color { ColorAnimation { duration: 240 } }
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
                    id: scanAnim; from: 0; to: root.lh; duration: 700; running: false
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
                            text: "MARKETS"
                            font.family: Theme.mono
                            font.pixelSize: 12
                            font.letterSpacing: 3
                            font.weight: Font.Medium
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
                        text: "マーケット"
                        font.family: Theme.mono; font.pixelSize: 11; font.letterSpacing: 2; color: "#aaa5a0"
                    }
                    Text {
                        visible: root.statusMsg !== ""
                        anchors.verticalCenter: parent.verticalCenter
                        text: "[ " + root.statusMsg + " ]"
                        font.family: Theme.mono; font.pixelSize: 10; font.letterSpacing: 1.5; color: root.ink
                    }
                }

                Row {
                    anchors { right: parent.right; rightMargin: 24; verticalCenter: parent.verticalCenter }
                    spacing: 16

                    Text {
                        visible: !!(root.fx && root.fx.USD_IDR)
                        anchors.verticalCenter: parent.verticalCenter
                        text: "USD/IDR " + root.fmtNum(root.fx ? root.fx.USD_IDR : 0, "IDR")
                        font.family: Theme.mono; font.pixelSize: 10; font.letterSpacing: 1
                        color: root.inkStrong
                    }
                    Rectangle {
                        visible: !!(root.fx && root.fx.USD_IDR)
                        anchors.verticalCenter: parent.verticalCenter
                        width: 1; height: 14; color: Qt.alpha(root.ink, 0.4)
                    }
                    Text {
                        visible: !!(root.fearGreed && root.fearGreed.score !== undefined)
                        anchors.verticalCenter: parent.verticalCenter
                        readonly property real fgScore: root.fearGreed ? Number(root.fearGreed.score || 0) : 50
                        text: "F&G " + Math.round(fgScore) + " " + String(root.fearGreed ? (root.fearGreed.rating || "") : "").toUpperCase()
                        font.family: Theme.mono; font.pixelSize: 10; font.letterSpacing: 1
                        color: fgScore >= 55 ? root.gainCol : (fgScore <= 40 ? root.ink : "#d4b26f")
                    }
                    Rectangle {
                        visible: !!(root.fearGreed && root.fearGreed.score !== undefined)
                        anchors.verticalCenter: parent.verticalCenter
                        width: 1; height: 14; color: Qt.alpha(root.ink, 0.4)
                    }
                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: root.syncing ? "SYNCING..." : ("SID0NIA · " + (root.updatedAt || "--:--"))
                        font.family: Theme.mono; font.pixelSize: 10; font.letterSpacing: 1.5
                        color: root.syncing ? root.ink : "#b0aba6"
                    }
                }
                Rectangle { anchors.bottom: parent.bottom; width: parent.width; height: 1; color: root.lineSoft }
            }

            // ── BODY ──
            Item {
                id: body
                anchors { top: header.bottom; bottom: footer.top }
                width: parent.width

                // ── LEFT WATCHLIST COLUMN ──
                Item {
                    id: leftCol
                    width: 370
                    height: parent.height
                    Rectangle { anchors.right: parent.right; width: 1; height: parent.height; color: root.lineSoft }

                    // Search / +TICKER input
                    Item {
                        id: searchBox
                        width: parent.width
                        height: 46

                        Rectangle {
                            anchors { fill: parent; leftMargin: 12; rightMargin: 12; topMargin: 7; bottomMargin: 7 }
                            color: "transparent"
                            border.width: 1
                            border.color: root.isAddMode ? root.ink : Qt.alpha(root.ink, 0.42)
                            Rectangle {
                                anchors { left: parent.left; top: parent.top; bottom: parent.bottom }
                                width: 3
                                color: root.ink
                            }
                        }

                        Row {
                            anchors { left: parent.left; right: parent.right; verticalCenter: parent.verticalCenter; leftMargin: 22; rightMargin: 20 }
                            spacing: 8
                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: root.isAddMode ? "+" : "▸"
                                font.family: root.uiFont; font.pixelSize: 13; color: root.ink
                            }
                            FocusScope {
                                width: parent.width - 28; height: 30
                                anchors.verticalCenter: parent.verticalCenter
                                focus: root.panelOpen

                                TextInput {
                                    id: searchInput
                                    anchors.fill: parent
                                    verticalAlignment: TextInput.AlignVCenter
                                    font.family: root.uiFont; font.pixelSize: 13
                                    color: root.inkStrong
                                    cursorVisible: activeFocus
                                    focus: true
                                    selectByMouse: true
                                    text: root.queryText

                                    onTextEdited: root.queryText = text

                                    Keys.onEscapePressed: {
                                        if (text !== "") {
                                            text = ""
                                            root.queryText = ""
                                        } else {
                                            root.closePanel()
                                        }
                                    }
                                    Keys.onUpPressed: root.stepSel(-1)
                                    Keys.onDownPressed: root.stepSel(1)
                                    Keys.onLeftPressed: function(ev) {
                                        if (text === "") {
                                            root.rangeIdx = Math.max(0, root.rangeIdx - 1)
                                            ev.accepted = true
                                        }
                                    }
                                    Keys.onRightPressed: function(ev) {
                                        if (text === "") {
                                            root.rangeIdx = Math.min(root.ranges.length - 1, root.rangeIdx + 1)
                                            ev.accepted = true
                                        }
                                    }
                                    Keys.onTabPressed: function(ev) {
                                        root.filterIdx = (root.filterIdx + 1) % root.filterLabels.length
                                        ev.accepted = true
                                    }
                                    Keys.onReturnPressed: {
                                        if (root.isAddMode) root.addTicker(root.queryText)
                                    }
                                    Keys.onDeletePressed: function(ev) {
                                        if (text === "") {
                                            root.removeCurrent()
                                            ev.accepted = true
                                        }
                                    }
                                    Keys.onPressed: function(ev) {
                                        if (text === "" && (ev.key === Qt.Key_R) && (ev.modifiers === Qt.NoModifier || (ev.modifiers & Qt.ControlModifier))) {
                                            root.triggerSync()
                                            ev.accepted = true
                                        }
                                    }

                                    Text {
                                        visible: parent.text === ""
                                        anchors.verticalCenter: parent.verticalCenter
                                        text: "Filter or +TICKER (e.g. +NVDA)..."
                                        font: searchInput.font
                                        color: "#88827d"
                                    }
                                }
                            }
                        }
                        Rectangle { anchors.bottom: parent.bottom; width: parent.width; height: 1; color: root.lineSoft }
                    }

                    // Filter tabs (ALL / UP / DOWN)
                    Item {
                        id: filterRow
                        anchors.top: searchBox.bottom
                        width: parent.width
                        height: 34
                        Row {
                            anchors.fill: parent
                            Repeater {
                                model: root.filterLabels
                                delegate: Item {
                                    width: filterRow.width / 3
                                    height: filterRow.height
                                    readonly property bool active: root.filterIdx === index
                                    Rectangle {
                                        anchors.fill: parent
                                        color: parent.active ? root.ink : (fMa.containsMouse ? Qt.rgba(232/255, 232/255, 232/255, 0.05) : "transparent")
                                        Behavior on color { ColorAnimation { duration: 120 } }
                                    }
                                    Text {
                                        anchors.centerIn: parent
                                        text: modelData
                                        font.family: Theme.mono; font.pixelSize: 10; font.letterSpacing: 1.8
                                        color: parent.active ? "#0a0a0a" : (fMa.containsMouse ? root.inkStrong : root.inkSoft)
                                    }
                                    MouseArea {
                                        id: fMa; anchors.fill: parent; hoverEnabled: true
                                        onClicked: { root.filterIdx = index; searchInput.forceActiveFocus() }
                                    }
                                }
                            }
                        }
                        Rectangle { anchors.bottom: parent.bottom; width: parent.width; height: 1; color: root.lineSoft }
                    }

                    // Watchlist rows
                    ListView {
                        id: tickerList
                        anchors { top: filterRow.bottom; bottom: parent.bottom; left: parent.left; right: parent.right }
                        clip: true
                        model: root.view
                        keyNavigationEnabled: false

                        delegate: Item {
                            id: rowItem
                            width: tickerList.width
                            height: 54
                            readonly property bool isSel: index === root.sel
                            readonly property bool isUp: Number(modelData.percent || 0) >= 0

                            Rectangle {
                                anchors.fill: parent
                                color: rowItem.isSel ? root.ink : (rowMa.containsMouse ? Qt.rgba(232/255, 232/255, 232/255, 0.04) : "transparent")
                                Behavior on color { ColorAnimation { duration: 120 } }
                            }
                            Rectangle {
                                anchors { fill: parent; leftMargin: 5; rightMargin: 5; topMargin: 4; bottomMargin: 4 }
                                color: "transparent"
                                border.width: 1
                                border.color: Qt.rgba(10/255, 10/255, 10/255, 0.35)
                                opacity: rowItem.isSel ? 1 : 0
                            }
                            Rectangle {
                                anchors.bottom: parent.bottom; width: parent.width; height: 1
                                color: root.lineVsoft
                            }

                            Item {
                                anchors {
                                    fill: parent
                                    leftMargin: rowItem.isSel ? 18 : 14
                                    rightMargin: 14
                                }
                                Behavior on anchors.leftMargin { NumberAnimation { duration: 150; easing.type: Easing.OutQuart } }

                                Text {
                                    id: idxTxt
                                    anchors { left: parent.left; verticalCenter: parent.verticalCenter }
                                    width: 22
                                    text: String(index + 1).padStart(2, "0")
                                    font.family: root.uiFont; font.pixelSize: 10
                                    color: rowItem.isSel ? "#0a0a0a" : "#78726d"
                                }

                                Column {
                                    anchors { left: idxTxt.right; leftMargin: 8; right: rightVals.left; rightMargin: 8; verticalCenter: parent.verticalCenter }
                                    spacing: 2
                                    Text {
                                        width: parent.width
                                        elide: Text.ElideRight
                                        text: modelData.cleanSymbol || modelData.symbol
                                        font.family: root.uiBoldFont; font.pixelSize: 13; font.weight: Font.Medium
                                        color: rowItem.isSel ? "#0a0a0a" : root.inkStrong
                                    }
                                    Text {
                                        width: parent.width
                                        elide: Text.ElideRight
                                        text: modelData.name || modelData.exchange || ""
                                        font.family: root.uiFont; font.pixelSize: 10
                                        color: rowItem.isSel ? Qt.rgba(10/255, 10/255, 10/255, 0.72) : root.inkSoft
                                    }
                                }

                                Column {
                                    id: rightVals
                                    anchors { right: parent.right; verticalCenter: parent.verticalCenter }
                                    spacing: 2
                                    Text {
                                        anchors.right: parent.right
                                        text: root.fmtNum(modelData.price, modelData.currency)
                                        font.family: root.uiBoldFont; font.pixelSize: 12; font.weight: Font.Medium
                                        color: rowItem.isSel ? "#0a0a0a" : root.inkStrong
                                    }
                                    Text {
                                        anchors.right: parent.right
                                        text: root.fmtPct(modelData.percent)
                                        font.family: Theme.mono; font.pixelSize: 10; font.letterSpacing: 0.5
                                        color: rowItem.isSel ? "#0a0a0a" : (rowItem.isUp ? root.gainCol : root.lossCol)
                                    }
                                }
                            }

                            MouseArea {
                                id: rowMa
                                anchors.fill: parent
                                hoverEnabled: true
                                onClicked: {
                                    root.sel = index
                                    searchInput.forceActiveFocus()
                                }
                            }
                        }

                        Item {
                            visible: root.view.length === 0
                            width: tickerList.width; height: 80
                            Text {
                                anchors.centerIn: parent
                                text: root.syncing ? "▸ LOADING MARKET DATA..." : "▸ NO MATCHING TICKERS"
                                font.family: Theme.mono; font.pixelSize: 10; font.letterSpacing: 2; color: root.inkSoft
                            }
                        }
                    }
                }

                // ── RIGHT DETAIL & CHART COLUMN ──
                Item {
                    id: rightCol
                    anchors { left: leftCol.right; right: parent.right; top: parent.top; bottom: parent.bottom }

                    Column {
                        anchors { fill: parent; margins: 22 }
                        spacing: 14

                        // Ticker Hero Row
                        Item {
                            width: parent.width
                            height: 76

                            Column {
                                anchors { left: parent.left; verticalCenter: parent.verticalCenter }
                                spacing: 4
                                Row {
                                    spacing: 10
                                    Text {
                                        text: root.cur ? (root.cur.cleanSymbol || root.cur.symbol) : "—"
                                        font.family: root.uiBoldFont; font.pixelSize: 22; font.letterSpacing: 1
                                        color: root.inkStrong
                                    }
                                    Rectangle {
                                        visible: !!(root.cur && root.cur.exchange)
                                        anchors.verticalCenter: parent.verticalCenter
                                        width: exchTxt.implicitWidth + 12; height: 20
                                        color: "transparent"; border.width: 1; border.color: Qt.alpha(root.ink, 0.6)
                                        Text {
                                            id: exchTxt; anchors.centerIn: parent
                                            text: root.cur ? String(root.cur.exchange || "") : ""
                                            font.family: Theme.mono; font.pixelSize: 9; font.letterSpacing: 1.5; color: root.ink
                                        }
                                    }
                                    Rectangle {
                                        visible: !!root.cur
                                        anchors.verticalCenter: parent.verticalCenter
                                        width: delTxt.implicitWidth + 14; height: 20
                                        color: delMa.containsMouse ? root.ink : "transparent"
                                        border.width: 1; border.color: Qt.alpha(root.ink, 0.45)
                                        Text {
                                            id: delTxt; anchors.centerIn: parent; text: "× DEL"
                                            font.family: Theme.mono; font.pixelSize: 9; font.letterSpacing: 1
                                            color: delMa.containsMouse ? "#0a0a0a" : root.inkSoft
                                        }
                                        MouseArea {
                                            id: delMa; anchors.fill: parent; hoverEnabled: true
                                            onClicked: root.removeCurrent()
                                        }
                                    }
                                }
                                Text {
                                    text: root.cur ? (String(root.cur.name || "") + "  ·  " + String(root.cur.symbol || "")) : "Select a ticker"
                                    font.family: root.uiFont; font.pixelSize: 11; color: root.inkSoft
                                }
                            }

                            Column {
                                anchors { right: parent.right; verticalCenter: parent.verticalCenter }
                                spacing: 3
                                readonly property bool isUp: root.cur ? Number(root.cur.percent || 0) >= 0 : true
                                Text {
                                    anchors.right: parent.right
                                    text: root.cur ? ((root.cur.currency && root.cur.currency !== "PTS" ? root.cur.currency + " " : "") + root.fmtNum(root.cur.price, root.cur.currency)) : "—"
                                    font.family: root.uiBoldFont; font.pixelSize: 28; font.letterSpacing: -0.5
                                    color: root.inkStrong
                                }
                                Text {
                                    anchors.right: parent.right
                                    text: root.cur ? ((Number(root.cur.change || 0) >= 0 ? "+" : "") + root.fmtNum(root.cur.change, root.cur.currency, root.cur.price) + "  (" + root.fmtPct(root.cur.percent) + ")") : ""
                                    font.family: Theme.mono; font.pixelSize: 12; font.letterSpacing: 0.8
                                    color: parent.isUp ? root.gainCol : root.lossCol
                                }
                            }
                        }

                        // Range selector + Hover readout
                        Item {
                            width: parent.width
                            height: 28

                            Row {
                                anchors { left: parent.left; verticalCenter: parent.verticalCenter }
                                spacing: 6
                                Repeater {
                                    model: root.ranges
                                    delegate: Item {
                                        width: 44; height: 24
                                        readonly property bool active: root.rangeIdx === index
                                        Rectangle {
                                            anchors.fill: parent
                                            color: parent.active ? root.ink : (rMa.containsMouse ? Qt.rgba(232/255, 232/255, 232/255, 0.06) : "transparent")
                                            border.width: 1
                                            border.color: parent.active ? root.ink : root.lineSoft
                                        }
                                        Text {
                                            anchors.centerIn: parent
                                            text: modelData.label
                                            font.family: Theme.mono; font.pixelSize: 10; font.letterSpacing: 1.5
                                            color: parent.active ? "#0a0a0a" : (rMa.containsMouse ? root.inkStrong : root.inkSoft)
                                        }
                                        MouseArea {
                                            id: rMa; anchors.fill: parent; hoverEnabled: true
                                            onClicked: { root.rangeIdx = index; searchInput.forceActiveFocus() }
                                        }
                                    }
                                }
                            }

                            Text {
                                anchors { right: parent.right; verticalCenter: parent.verticalCenter }
                                readonly property var ch: root.activeChart
                                readonly property bool hovering: root.hoverIdx >= 0 && ch.prices && root.hoverIdx < ch.prices.length
                                text: {
                                    if (root.chartLoading) return "LOADING CHART..."
                                    if (hovering) {
                                        var lbl = (ch.labels && ch.labels[root.hoverIdx]) ? String(ch.labels[root.hoverIdx]) + "  ·  " : ""
                                        return lbl + root.fmtNum(ch.prices[root.hoverIdx], root.cur ? root.cur.currency : "")
                                    }
                                    return root.ranges[root.rangeIdx].label + " CHANGE  " + root.fmtPct(ch.percent)
                                }
                                font.family: Theme.mono; font.pixelSize: 11; font.letterSpacing: 1
                                color: hovering ? root.inkStrong : (ch.isPositive ? root.gainCol : root.lossCol)
                            }
                        }

                        // Interactive Tactical Chart Container
                        Rectangle {
                            id: chartBox
                            width: parent.width
                            height: 270
                            color: Qt.rgba(6/255, 6/255, 6/255, 0.85)
                            border.width: 1
                            border.color: Qt.alpha(root.ink, 0.45)

                            // Corner L-brackets
                            Rectangle { x: 0; y: 0; width: 10; height: 2; color: root.ink }
                            Rectangle { x: 0; y: 0; width: 2; height: 10; color: root.ink }
                            Rectangle { x: parent.width - 10; y: parent.height - 2; width: 10; height: 2; color: root.ink }
                            Rectangle { x: parent.width - 2; y: parent.height - 10; width: 2; height: 10; color: root.ink }

                            Canvas {
                                id: chartCanvas
                                anchors { fill: parent; margins: 12 }
                                onPaint: {
                                    var ctx = getContext("2d")
                                    ctx.clearRect(0, 0, width, height)
                                    var ch = root.activeChart
                                    var pts = (ch && ch.prices) ? ch.prices : []
                                    if (pts.length < 2) return

                                    var minV = pts[0], maxV = pts[0]
                                    for (var i = 1; i < pts.length; i++) {
                                        if (pts[i] < minV) minV = pts[i]
                                        if (pts[i] > maxV) maxV = pts[i]
                                    }
                                    var span = maxV - minV
                                    if (span <= 0) span = Math.max(1, Math.abs(maxV) * 0.01)
                                    var padTop = 14, padBot = 14
                                    var drawH = Math.max(10, height - padTop - padBot)
                                    var drawW = Math.max(10, width - 64)

                                    function xAt(idx) { return (idx / (pts.length - 1)) * drawW }
                                    function yAt(val) { return padTop + drawH * (1 - (val - minV) / span) }

                                    // Horizontal grid + right-edge price ticks
                                    ctx.strokeStyle = "rgba(204, 21, 21, 0.14)"
                                    ctx.lineWidth = 1
                                    ctx.fillStyle = "#8a8580"
                                    ctx.font = "10px monospace"
                                    for (var g = 0; g <= 3; g++) {
                                        var gy = padTop + (drawH / 3) * g
                                        var gv = maxV - (span / 3) * g
                                        ctx.beginPath()
                                        ctx.moveTo(0, gy)
                                        ctx.lineTo(drawW, gy)
                                        ctx.stroke()
                                        ctx.fillText(root.fmtNum(gv, root.cur ? root.cur.currency : "", maxV), drawW + 6, gy + 3)
                                    }

                                    // Reference dashed line
                                    if (ch.refPrice && ch.refPrice >= minV && ch.refPrice <= maxV) {
                                        var ry = yAt(ch.refPrice)
                                        ctx.save()
                                        ctx.strokeStyle = "rgba(232, 232, 232, 0.25)"
                                        ctx.setLineDash([4, 4])
                                        ctx.beginPath()
                                        ctx.moveTo(0, ry)
                                        ctx.lineTo(drawW, ry)
                                        ctx.stroke()
                                        ctx.restore()
                                    }

                                    var lineCol = ch.isPositive ? "#6dbf82" : "#cc1515"
                                    var fillTop = ch.isPositive ? "rgba(109, 191, 130, 0.22)" : "rgba(204, 21, 21, 0.24)"

                                    // Gradient area fill
                                    var grad = ctx.createLinearGradient(0, padTop, 0, padTop + drawH)
                                    grad.addColorStop(0, fillTop)
                                    grad.addColorStop(1, "rgba(10, 10, 10, 0.0)")
                                    ctx.beginPath()
                                    ctx.moveTo(xAt(0), padTop + drawH)
                                    for (var j = 0; j < pts.length; j++) ctx.lineTo(xAt(j), yAt(pts[j]))
                                    ctx.lineTo(xAt(pts.length - 1), padTop + drawH)
                                    ctx.closePath()
                                    ctx.fillStyle = grad
                                    ctx.fill()

                                    // Main crisp polyline
                                    ctx.beginPath()
                                    for (var k = 0; k < pts.length; k++) {
                                        if (k === 0) ctx.moveTo(xAt(k), yAt(pts[k]))
                                        else ctx.lineTo(xAt(k), yAt(pts[k]))
                                    }
                                    ctx.strokeStyle = lineCol
                                    ctx.lineWidth = 2
                                    ctx.stroke()

                                    // Hover crosshair
                                    if (root.hoverIdx >= 0 && root.hoverIdx < pts.length) {
                                        var hx = xAt(root.hoverIdx)
                                        var hy = yAt(pts[root.hoverIdx])
                                        ctx.save()
                                        ctx.strokeStyle = "rgba(204, 21, 21, 0.65)"
                                        ctx.setLineDash([3, 3])
                                        ctx.beginPath()
                                        ctx.moveTo(hx, padTop)
                                        ctx.lineTo(hx, padTop + drawH)
                                        ctx.moveTo(0, hy)
                                        ctx.lineTo(drawW, hy)
                                        ctx.stroke()
                                        ctx.restore()

                                        ctx.fillStyle = lineCol
                                        ctx.fillRect(hx - 4, hy - 4, 8, 8)
                                        ctx.strokeStyle = "#0a0a0a"
                                        ctx.lineWidth = 1.5
                                        ctx.strokeRect(hx - 4, hy - 4, 8, 8)
                                    }
                                }
                            }

                            MouseArea {
                                anchors { fill: parent; margins: 12 }
                                hoverEnabled: true
                                onPositionChanged: function(mouse) {
                                    var pts = (root.activeChart && root.activeChart.prices) ? root.activeChart.prices : []
                                    if (pts.length < 2) return
                                    var drawW = Math.max(10, width - 64)
                                    var ratio = Math.max(0, Math.min(1, mouse.x / drawW))
                                    root.hoverIdx = Math.round(ratio * (pts.length - 1))
                                }
                                onExited: root.hoverIdx = -1
                            }
                        }

                        // Stats Grid (4 boxes)
                        Row {
                            id: statsRow
                            width: parent.width
                            spacing: 10
                            readonly property real boxW: (width - 30) / 4

                            Repeater {
                                model: [
                                    { label: "DAY HIGH",   val: root.cur ? root.fmtNum(root.cur.dayHigh, root.cur.currency, root.cur.price) : "—" },
                                    { label: "DAY LOW",    val: root.cur ? root.fmtNum(root.cur.dayLow, root.cur.currency, root.cur.price) : "—" },
                                    { label: "PREV CLOSE", val: root.cur ? root.fmtNum(root.cur.previousClose, root.cur.currency, root.cur.price) : "—" },
                                    { label: "VOLUME",     val: root.cur ? root.fmtVol(root.cur.volume) : "—" }
                                ]
                                delegate: Rectangle {
                                    width: statsRow.boxW
                                    height: 56
                                    color: Qt.rgba(14/255, 14/255, 14/255, 0.85)
                                    border.width: 1
                                    border.color: root.lineSoft
                                    Column {
                                        anchors { left: parent.left; leftMargin: 12; verticalCenter: parent.verticalCenter }
                                        spacing: 4
                                        Text {
                                            text: modelData.label
                                            font.family: Theme.mono; font.pixelSize: 9; font.letterSpacing: 1.5; color: root.inkSoft
                                        }
                                        Text {
                                            text: modelData.val
                                            font.family: root.uiBoldFont; font.pixelSize: 13; color: root.inkStrong
                                        }
                                    }
                                }
                            }
                        }

                        // FX Telemetry Strip
                        Rectangle {
                            width: parent.width
                            height: 36
                            color: Qt.rgba(14/255, 14/255, 14/255, 0.72)
                            border.width: 1
                            border.color: root.lineSoft

                            Row {
                                anchors { left: parent.left; leftMargin: 14; verticalCenter: parent.verticalCenter }
                                spacing: 22
                                Text {
                                    text: "FX //"
                                    font.family: Theme.mono; font.pixelSize: 10; font.letterSpacing: 1.5; color: root.ink
                                }
                                Text {
                                    text: "IDR " + (root.fx && root.fx.USD_IDR ? root.fmtNum(root.fx.USD_IDR, "IDR") : "—")
                                    font.family: Theme.mono; font.pixelSize: 10; color: root.inkStrong
                                }
                                Text {
                                    text: "JPY " + (root.fx && root.fx.USD_JPY ? root.fmtNum(root.fx.USD_JPY, "JPY") : "—")
                                    font.family: Theme.mono; font.pixelSize: 10; color: root.inkStrong
                                }
                                Text {
                                    text: "SGD " + (root.fx && root.fx.USD_SGD ? root.fmtNum(root.fx.USD_SGD, "SGD") : "—")
                                    font.family: Theme.mono; font.pixelSize: 10; color: root.inkStrong
                                }
                                Text {
                                    text: "EUR " + (root.fx && root.fx.USD_EUR ? root.fmtNum(root.fx.USD_EUR, "EUR") : "—")
                                    font.family: Theme.mono; font.pixelSize: 10; color: root.inkStrong
                                }
                            }
                        }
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
                    text: "↑↓ SELECT  ·  ←→ RANGE  ·  TAB FILTER  ·  +SYM ADD  ·  DEL REMOVE  ·  R SYNC  ·  ESC CLOSE"
                    font.family: Theme.mono; font.pixelSize: 9; font.letterSpacing: 1.3; color: root.inkSoft
                }

                Row {
                    anchors { right: parent.right; rightMargin: 24; verticalCenter: parent.verticalCenter }
                    spacing: 8
                    MenuFooterButton {
                        text: root.syncing ? "SYNCING" : "SYNC"
                        reducedMotion: footer.reducedMotion
                        onClicked: root.triggerSync()
                    }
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
            duration: 380; easing.type: Easing.OutExpo
        }
        ParallelAnimation {
            NumberAnimation { target: wipeCurtain; property: "x";     from: 0;       to: root.lw - 2; duration: 280; easing.type: Easing.OutExpo }
            NumberAnimation { target: wipeCurtain; property: "width"; from: root.lw; to: 2;           duration: 280; easing.type: Easing.OutExpo }
        }
        onFinished: {
            wipeCurtain.width = 0
            scanAnim.start()
            focusTimer.attempts = 0
            focusTimer.restart()
            chartCanvas.requestPaint()
        }
    }

    ParallelAnimation {
        id: wipeHide
        onStarted: wipeCurtain.x = root.lw - wipeCurtain.width
        ParallelAnimation {
            NumberAnimation {
                target: wipeCurtain; property: "x"; to: 0; duration: 300
                easing.type: Easing.BezierSpline
                easing.bezierCurve: [0.76, 0, 0.24, 1, 1, 1]
            }
            NumberAnimation {
                target: wipeCurtain; property: "width"; to: root.lw; duration: 300
                easing.type: Easing.BezierSpline
                easing.bezierCurve: [0.76, 0, 0.24, 1, 1, 1]
            }
        }
        SequentialAnimation {
            PauseAnimation { duration: 180 }
            NumberAnimation {
                target: panelHost; property: "closeOffset"; to: root.lw * 1.02; duration: 360
                easing.type: Easing.BezierSpline
                easing.bezierCurve: [0.76, 0, 0.24, 1, 1, 1]
            }
        }
        onFinished: { panelHost.visible = false; root.wipeHideRunning = false }
    }

    // ── PUBLIC API ──
    function openPanel() {
        if (panelOpen) return
        panelOpen = true
        queryText = ""
        searchInput.text = ""
        filterIdx = 0
        hoverIdx = -1
        statusMsg = ""
        wipeHide.stop()
        wipeReveal.start()
        if (!cachedProc.running) cachedProc.running = true
        if (cur && curRangeId !== "1mo") loadChartTimer.restart()
    }

    function closePanel() {
        if (!panelOpen) return
        panelOpen = false
        wipeHideRunning = true
        hoverIdx = -1
        wipeReveal.stop()
        wipeHide.start()
    }
}
