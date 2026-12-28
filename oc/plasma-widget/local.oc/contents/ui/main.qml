import QtQuick
import QtQuick.Layouts
import org.kde.kirigami as Kirigami
import org.kde.plasma.components as PlasmaComponents
import org.kde.plasma.core as PlasmaCore
import org.kde.plasma.plasma5support as P5Support
import org.kde.plasma.plasmoid

// oc in the Plasma panel. Everything it shows comes from `oc status --json`, everything it does is an oc command.
PlasmoidItem {
    id: root

    property var st: null
    property bool statusError: false   // the last read failed; the data shown is the last good one
    property string message: ""        // why the last action did not work
    property string pendingAction: ""  // the oc command that is running now
    property int generation: 0         // bumped by every action; a status read started before it is thrown away
    property bool reading: false

    readonly property string model: st && st.model ? String(st.model) : ""
    readonly property bool loaded: model !== ""
    readonly property bool ready: loaded && st.model_state === "ready"
    readonly property var gate: st ? st.gate : null
    readonly property bool servicesUp: !!st && (st.services || !!st.gate)
    readonly property int waiting: gate && gate.waiting ? gate.waiting.length : 0
    readonly property bool busy: !!gate && (gate.in_flight > 0 || waiting > 0)
    readonly property var models: st && st.models ? st.models : []

    readonly property string modelText: !loaded ? i18n("none loaded") : ready ? model
        : i18n("%1 (%2)", model, st.model_state === "starting" ? i18n("loading") : String(st.model_state || ""))

    // The session may have started before ~/.local/bin existed, so it can be missing from Plasma's PATH.
    readonly property string env: "PATH=\"$PATH:$HOME/.local/bin\"; export PATH; "

    function shq(s) { return "'" + String(s).replace(/'/g, "'\\''") + "'" }
    function gb(mib, digits) { return Number(mib / 1024).toLocaleString(Qt.locale(), "f", digits) }

    function refresh() {
        if (reading) return
        reading = true
        statusSource.startGeneration = generation
        statusSource.connectSource(env + "timeout 8 oc status --json")
    }
    // OC_GUI=1: oc asks with a zenity window when something is still using the model.
    function act(args) {
        if (pendingAction) return
        pendingAction = args
        message = ""
        generation++
        actionSource.connectSource(env + "OC_GUI=1 oc " + args + " 2>&1")
        refreshSoon.restart()
    }
    function openTerminal(args) {
        if (openDebounce.running) return
        openDebounce.restart()
        root.expanded = false
        // folder: ~/.config/oc/workdir if it names one, else home
        launchSource.connectSource(env + "d=$(head -n1 ~/.config/oc/workdir 2>/dev/null); [ -d \"$d\" ] || d=$HOME; "
            // its own unit: a child of plasmashell would be closed when Plasma's shell restarts
            + "systemd-run --user --quiet --collect konsole --workdir \"$d\" -e bash -lc " + shq(env + "oc " + args) + " >/dev/null 2>&1")
        refreshSoon.restart()
    }

    P5Support.DataSource {
        id: statusSource
        property int startGeneration: 0
        engine: "executable"
        onNewData: (source, data) => {
            disconnectSource(source)
            root.reading = false
            if (startGeneration !== root.generation) { root.refresh(); return }
            let d = null
            try { d = JSON.parse(data.stdout) } catch (e) { d = null }
            if (d && typeof d === "object") { root.st = d; root.statusError = false }
            else root.statusError = true
        }
    }
    P5Support.DataSource {
        id: actionSource
        engine: "executable"
        onNewData: (source, data) => {
            disconnectSource(source)
            const out = String(data.stdout || "").trim()
            if (data["exit code"] !== 0 && out !== "not done")
                root.message = out ? out.split("\n").pop() : i18n("That did not work; see the log.")
            root.pendingAction = ""
            root.generation++
            root.refresh()
        }
    }
    P5Support.DataSource {
        id: launchSource
        engine: "executable"
        onNewData: (source, data) => disconnectSource(source)
    }

    // Slow for the panel, fast while the popup is open or a model is loading.
    Timer {
        interval: root.expanded || root.pendingAction || (root.loaded && !root.ready) ? 2000 : 10000
        running: true
        repeat: true
        triggeredOnStart: true
        onTriggered: root.refresh()
    }
    Timer { id: refreshSoon; interval: 1500; onTriggered: root.refresh() }
    Timer { id: openDebounce; interval: 2000 }
    onExpandedChanged: function(expanded) { if (expanded) { message = ""; refresh() } }

    toolTipMainText: i18n("Local coding model")
    toolTipSubText: statusError && !st ? i18n("Status could not be read.") : modelText
    Plasmoid.contextualActions: [
        PlasmaCore.Action {
            text: i18n("Open opencode")
            icon.name: "utilities-terminal"
            onTriggered: root.openTerminal("")
        },
        PlasmaCore.Action {
            text: i18n("Unload the model")
            icon.name: "media-eject"
            enabled: root.loaded && !root.pendingAction
            onTriggered: root.act("unload")
        }
    ]

    compactRepresentation: MouseArea {
        id: compact
        readonly property bool vertical: Plasmoid.formFactor === PlasmaCore.Types.Vertical
        Layout.minimumWidth: vertical ? 0 : row.implicitWidth + Kirigami.Units.smallSpacing * 2
        Layout.minimumHeight: vertical ? row.implicitHeight + Kirigami.Units.smallSpacing * 2 : 0
        hoverEnabled: true
        acceptedButtons: Qt.LeftButton | Qt.MiddleButton
        onClicked: mouse => {
            if (mouse.button === Qt.MiddleButton) root.openTerminal("")
            else root.expanded = !root.expanded
        }

        Row {
            id: row
            anchors.centerIn: parent
            spacing: Kirigami.Units.smallSpacing
            opacity: root.loaded ? 1 : 0.6
            OcMark {
                anchors.verticalCenter: parent.verticalCenter
                unit: Math.max(2, Math.round(Kirigami.Units.iconSizes.small / 5))
                color: root.busy ? Kirigami.Theme.highlightColor : Kirigami.Theme.textColor
            }
            PlasmaComponents.Label {
                visible: root.loaded && !compact.vertical
                anchors.verticalCenter: parent.verticalCenter
                textFormat: Text.PlainText
                text: root.ready ? root.model : root.model + "…"
            }
        }
    }

    component InfoRow: RowLayout {
        property string label
        property string value
        Layout.fillWidth: true
        PlasmaComponents.Label { text: parent.label; opacity: 0.7; textFormat: Text.PlainText }
        PlasmaComponents.Label {
            Layout.fillWidth: true
            horizontalAlignment: Text.AlignRight
            elide: Text.ElideLeft
            textFormat: Text.PlainText
            text: parent.value
        }
    }
    component MemoryRow: ColumnLayout {
        property string label
        property real used: 0
        property real total: 0
        Layout.fillWidth: true
        spacing: 0
        InfoRow {
            label: parent.label
            value: parent.total > 0 ? i18n("%1 of %2 GB", root.gb(parent.used, 1), root.gb(parent.total, 0)) : "–"
        }
        PlasmaComponents.ProgressBar {
            Layout.fillWidth: true
            visible: parent.total > 0
            from: 0
            to: Math.max(1, parent.total)
            value: parent.used
        }
    }

    fullRepresentation: Item {
        Layout.minimumWidth: Kirigami.Units.gridUnit * 19
        Layout.preferredWidth: Kirigami.Units.gridUnit * 20
        Layout.minimumHeight: column.implicitHeight + Kirigami.Units.largeSpacing * 2
        Layout.preferredHeight: Layout.minimumHeight
        Layout.maximumHeight: Layout.minimumHeight

        ColumnLayout {
            id: column
            anchors { left: parent.left; right: parent.right; top: parent.top; margins: Kirigami.Units.largeSpacing }
            spacing: Kirigami.Units.smallSpacing

            Kirigami.Heading { level: 3; text: i18n("Local coding model") }
            PlasmaComponents.Label {
                Layout.fillWidth: true
                visible: root.statusError
                wrapMode: Text.Wrap
                opacity: 0.7
                text: root.st ? i18n("Status could not be read; showing the last known state.") : i18n("Status could not be read.")
            }

            InfoRow { label: i18n("Loaded"); value: root.modelText }
            InfoRow {
                label: i18n("Queue")
                value: !root.gate ? (root.st && root.st.gate_service ? i18n("not answering") : i18n("not running"))
                    : root.waiting > 0 ? i18n("working, %1 waiting", root.waiting)
                    : root.busy ? i18n("working") : i18n("idle")
            }
            InfoRow { label: i18n("Open sessions"); value: root.st ? String(root.st.sessions) : "–" }
            MemoryRow {
                label: i18n("VRAM used")
                used: root.st && root.st.vram_used_mib || 0
                total: root.st && root.st.vram_total_mib || 0
            }
            MemoryRow {
                label: i18n("RAM used")
                used: root.st && root.st.ram_total_mib ? root.st.ram_total_mib - root.st.ram_avail_mib : 0
                total: root.st && root.st.ram_total_mib || 0
            }

            Kirigami.Separator { Layout.fillWidth: true; Layout.topMargin: Kirigami.Units.smallSpacing }

            PlasmaComponents.Label { visible: root.models.length > 0; text: i18n("Models"); opacity: 0.7 }
            Repeater {
                model: root.models
                RowLayout {
                    id: modelRow
                    required property string modelData
                    readonly property bool current: modelData === root.model
                    Layout.fillWidth: true
                    PlasmaComponents.Label {
                        Layout.fillWidth: true
                        elide: Text.ElideRight
                        textFormat: Text.PlainText
                        font.bold: modelRow.current
                        text: modelRow.modelData
                    }
                    PlasmaComponents.BusyIndicator {
                        visible: running
                        running: (modelRow.current && !root.ready) || root.pendingAction === "load " + root.shq(modelRow.modelData)
                        Layout.preferredHeight: Kirigami.Units.iconSizes.small
                        Layout.preferredWidth: Kirigami.Units.iconSizes.small
                    }
                    PlasmaComponents.Button {
                        text: modelRow.current ? i18n("Unload") : i18n("Load")
                        icon.name: modelRow.current ? "media-eject" : "media-playback-start"
                        enabled: !root.pendingAction
                        onClicked: root.act(modelRow.current ? "unload" : "load " + root.shq(modelRow.modelData))
                    }
                }
            }
            PlasmaComponents.Label {
                Layout.fillWidth: true
                visible: root.message !== ""
                wrapMode: Text.Wrap
                textFormat: Text.PlainText
                color: Kirigami.Theme.negativeTextColor
                text: root.message
            }

            Flow {
                Layout.fillWidth: true
                Layout.topMargin: Kirigami.Units.smallSpacing
                spacing: Kirigami.Units.smallSpacing
                PlasmaComponents.Button {
                    text: i18n("Open opencode"); icon.name: "utilities-terminal"
                    onClicked: root.openTerminal("")
                }
                PlasmaComponents.Button {
                    text: i18n("Strata monitor"); icon.name: "utilities-system-monitor"
                    onClicked: root.openTerminal("monitor")
                }
                PlasmaComponents.Button {
                    text: i18n("Log"); icon.name: "text-x-log"
                    onClicked: root.openTerminal("log")
                }
                PlasmaComponents.Button {
                    visible: root.servicesUp
                    enabled: !root.pendingAction
                    text: i18n("Stop all"); icon.name: "process-stop"
                    onClicked: root.act("stop")
                }
                PlasmaComponents.Button {
                    visible: !!root.st && !root.servicesUp
                    enabled: !root.pendingAction
                    text: i18n("Start services"); icon.name: "media-playback-start"
                    onClicked: root.act("start")
                }
            }
        }
    }
}
