import QtQuick
import QtQuick.Layouts
import QtQuick.Controls as QQC2
import Qt.labs.platform as Platform

import org.kde.kirigami as Kirigami
import org.kde.plasma.plasmoid
import org.kde.plasma.core as PlasmaCore
import org.kde.plasma.plasma5support as Plasma5Support

PlasmoidItem {
  id: root

  Plasmoid.title: i18n("Docker Compose")
  Plasmoid.icon: "docker"

  // Plasma 6: toggle popup on activation (panel click / keyboard activation)
  function debugBump(eventName) {
    debugClickCount += 1
    debugLastEvent = eventName
    debugFlash = 1
    debugFlashAnim.restart()
  }

  function togglePopup() {
    popupDialog.visible = !popupDialog.visible
    if (popupDialog.visible) {
      refreshAll()
    }
  }

  Plasmoid.onActivated: {
    console.log("dockercompose: Plasmoid activated; toggling popupSheet")
    debugBump("activated")
    togglePopup()
  }

  property string lastError: ""
  property bool refreshing: false

  // Debug: visual click/activation overlay in compact representation
  property int debugClickCount: 0
  property string debugLastEvent: "(none)"
  property real debugFlash: 0
  property int debugPsResponses: 0

  // Inline hover help (used instead of ToolTip popups, which may appear off-screen)
  property string hoverHelpText: ""

  // Temporary store for async ps_running / ps_any responses
  property var _psRunning: ({})

  readonly property string dockerBinary: (plasmoid.configuration.dockerBinary && plasmoid.configuration.dockerBinary.length > 0)
    ? plasmoid.configuration.dockerBinary
    : "docker"
  readonly property int refreshIntervalMs: Math.max(500, plasmoid.configuration.refreshIntervalMs || 3000)
  readonly property int logsTailLines: Math.max(10, plasmoid.configuration.logsTailLines || 200)

  // In-memory model
  // Fields:
  //  id, label, composeFile, workdir, status, statusText, containersText, busy
  ListModel { id: entriesModel }

  function quoteForShArg(s) {
    return "'" + String(s).replace(/'/g, "'\\''") + "'"
  }

  function quoteForShDouble(s) {
    return '"' + String(s)
      .replace(/\\/g, "\\\\")
      .replace(/\$/g, "\\$")
      .replace(/`/g, "\\`")
      .replace(/\"/g, "\\\"")
      + '"'
  }

  function dirname(path) {
    if (!path) return ""
    var p = String(path)
    // Normalize trailing slashes
    while (p.length > 1 && p.endsWith("/")) p = p.slice(0, -1)
    var idx = p.lastIndexOf("/")
    if (idx <= 0) return idx === 0 ? "/" : ""
    return p.slice(0, idx)
  }

  function newId() {
    // Good enough unique id for config entries
    return "dc-" + Date.now() + "-" + Math.floor(Math.random() * 1000000)
  }

  function findIndexById(entryId) {
    for (var i = 0; i < entriesModel.count; i++) {
      if (entriesModel.get(i).id === entryId) return i
    }
    return -1
  }

  function setEntryProps(entryId, props) {
    var i = findIndexById(entryId)
    if (i === -1) {
      console.log("setEntryProps: entry not found", entryId)
      return
    }
    if (!props) return
    console.log("setEntryProps: updating entry", entryId, "index", i, "props", JSON.stringify(props))
    for (var key in props) {
      if (props.hasOwnProperty(key)) {
        var oldVal = entriesModel.get(i)[key]
        entriesModel.setProperty(i, key, props[key])
        console.log("  property", key, ":", oldVal, "→", props[key])
      }
    }
    // Verify the update took
    var after = entriesModel.get(i)
    console.log("After update, entry", entryId, "status is", after.status)
  }

  function setBusy(entryId, busy) {
    var i = findIndexById(entryId)
    if (i !== -1) entriesModel.setProperty(i, "busy", !!busy)
  }

  function serializeEntriesToConfig() {
    var arr = []
    for (var i = 0; i < entriesModel.count; i++) {
      var e = entriesModel.get(i)
      arr.push({
        id: e.id,
        label: e.label,
        composeFile: e.composeFile,
        workdir: e.workdir
      })
    }
    plasmoid.configuration.composeEntriesJson = JSON.stringify(arr)
  }

  function loadEntriesFromConfig() {
    entriesModel.clear()
    lastError = ""

    var raw = plasmoid.configuration.composeEntriesJson
    if (!raw || raw.length === 0) raw = "[]"

    var arr = []
    try {
      arr = JSON.parse(raw)
      if (!Array.isArray(arr)) arr = []
    } catch (e) {
      lastError = i18n("Invalid stored JSON in config; resetting list.")
      arr = []
    }

    for (var i = 0; i < arr.length; i++) {
      var it = arr[i] || {}
      if (!it.composeFile) continue
      var wid = it.workdir && String(it.workdir).length ? String(it.workdir) : dirname(String(it.composeFile))
      entriesModel.append({
        id: it.id && String(it.id).length ? String(it.id) : newId(),
        label: it.label ? String(it.label) : "",
        composeFile: String(it.composeFile),
        workdir: wid,
        status: "unknown",
        statusText: "",
        containersText: "",
        busy: false
      })
    }

    // If we had to auto-assign ids, persist
    serializeEntriesToConfig()
  }

  function addEntry(label, composeFile) {
    if (!composeFile || String(composeFile).trim().length === 0) return

    var file = String(composeFile).trim()
    var id = newId()
    entriesModel.append({
      id: id,
      label: (label || "").trim(),
      composeFile: file,
      workdir: dirname(file),
      status: "unknown",
      statusText: "",
      containersText: "",
      busy: false
    })
    serializeEntriesToConfig()
    // Immediately refresh just this entry so existing running projects show as running right away.
    Qt.callLater(refreshEntry, id)
  }

  function removeEntry(entryId) {
    var i = findIndexById(entryId)
    if (i === -1) return
    entriesModel.remove(i)
    serializeEntriesToConfig()
  }

  function dockerComposeCmdFor(entry) {
    // Use -f and -p inferred by compose; ensure we run in the compose dir for relative includes.
    // Note: We intentionally don't add --project-directory; some setups rely on CWD.
    var cmd = dockerBinary + " compose -f " + quoteForShArg(entry.composeFile)
    return cmd
  }

  function runSh(cmd, tag) {
    // Executes through sh -lc "..." for consistent quoting.
    exec.exec("sh -lc " + quoteForShDouble(cmd), tag || "")
  }

  function popupSizeHint(popup) {
    // Try hard to find a non-zero size for centering.
    var w = popup.width || 0
    var h = popup.height || 0
    if (w > 0 && h > 0) return { w: w, h: h }

    // Kirigami dialogs often rely on implicit sizing.
    w = popup.implicitWidth || 0
    h = popup.implicitHeight || 0
    if (w > 0 && h > 0) return { w: w, h: h }

    if (popup.contentItem) {
      w = popup.contentItem.width || popup.contentItem.implicitWidth || 0
      h = popup.contentItem.height || popup.contentItem.implicitHeight || 0
      if (w > 0 && h > 0) return { w: w, h: h }
    }

    return { w: 0, h: 0 }
  }

  function centerPopupOnScreen(popup) {
    if (!popup) return
    // Prefer the popupDialog screen (where the panel/tray is), fallback to first screen.
    var scr = popupDialog && popupDialog.screen ? popupDialog.screen : (Qt.application.screens && Qt.application.screens.length ? Qt.application.screens[0] : null)
    if (!scr || !scr.availableGeometry) return

    var g = scr.availableGeometry
    var sz = popupSizeHint(popup)
    var w = sz.w
    var h = sz.h

    // If we still don't know size yet, do nothing; caller may retry.
    if (w <= 0 || h <= 0) return

    var nx = g.x + Math.floor((g.width - w) / 2)
    var ny = g.y + Math.floor((g.height - h) / 2)

    if (nx < g.x) nx = g.x
    if (ny < g.y) ny = g.y
    if (nx + w > g.x + g.width) nx = g.x + g.width - w
    if (ny + h > g.y + g.height) ny = g.y + g.height - h

    popup.x = nx
    popup.y = ny
  }

  function centerPopupOnScreenEventually(popup) {
    // Some QML popups only get width/height after being shown.
    var tries = 0
    function attempt() {
      tries += 1
      centerPopupOnScreen(popup)
      if (tries >= 6) return
      var sz = popupSizeHint(popup)
      if (sz.w > 0 && sz.h > 0) return
      Qt.callLater(attempt)
    }
    Qt.callLater(attempt)
  }

  // Inline add form state (avoids separate dialogs being positioned off-screen)
  property bool adding: false
  property string addLabel: ""
  property string addComposeFile: ""

  // Inline remove confirmation state
  property string removeConfirmEntryId: ""

  function runForEntry(entryId, subcmd, tag) {
    var i = findIndexById(entryId)
    if (i === -1) return
    var e = entriesModel.get(i)

    var base = dockerComposeCmdFor(e)
    var wd = e.workdir && e.workdir.length ? e.workdir : dirname(e.composeFile)

    var full = "cd " + quoteForShArg(wd) + " && " + base + " " + subcmd
    runSh(full, tag)
  }


  function refreshEntry(entryId) {
    // Use docker compose ps to check if containers are running
    console.log("refreshEntry called for", entryId)
    setEntryProps(entryId, { statusText: i18n("Checking…"), busy: true })
    
    var i = findIndexById(entryId)
    if (i === -1) return
    var entry = entriesModel.get(i)
    var wd = entry.workdir && entry.workdir.length ? entry.workdir : dirname(entry.composeFile)
    
    // Check running containers
    var runningCmd = "cd " + quoteForShArg(wd) + " && " + dockerComposeCmdFor(entry) + " ps -q 2>/dev/null | wc -l"
    runSh(runningCmd, "ps_running:" + entryId)
    
    // Check all containers (including stopped)
    var anyCmd = "cd " + quoteForShArg(wd) + " && " + dockerComposeCmdFor(entry) + " ps -aq 2>/dev/null | wc -l"
    runSh(anyCmd, "ps_any:" + entryId)

    // List containers (name + state) for display
    var listCmd = "cd " + quoteForShArg(wd) + " && " + dockerComposeCmdFor(entry) + " ps --format " + quoteForShArg("{{.Name}}:{{.State}}") + " 2>/dev/null"
    runSh(listCmd, "ps_list:" + entryId)
  }

  function refreshAll() {
    if (refreshing) return
    refreshing = true
    lastError = ""

    if (entriesModel.count === 0) {
      refreshing = false
      return
    }

    for (var i = 0; i < entriesModel.count; i++) {
      refreshEntry(entriesModel.get(i).id)
    }

    // We mark refreshing false when all pending ps checks finish; approximate with a short timer.
    // (Executable engine is async per source; we keep UI responsive regardless.)
    refreshDoneTimer.restart()
  }

  function runningCount() {
    var c = 0
    for (var i = 0; i < entriesModel.count; i++) {
      if (entriesModel.get(i).status === "running") c++
    }
    return c
  }

  function startEntry(entryId) {
    setBusy(entryId, true)
    runForEntry(entryId, "up -d", "action_done:" + entryId)
  }

  function stopEntry(entryId) {
    setBusy(entryId, true)
    runForEntry(entryId, "stop", "action_done:" + entryId)
  }

  function downEntry(entryId) {
    setBusy(entryId, true)
    runForEntry(entryId, "down", "action_done:" + entryId)
  }

  // Inline logs viewer state
  property string logsEntryId: ""
  property string logsText: ""
  property bool logsFollow: false

  function showLogs(entryId) {
    logsEntryId = entryId
    logsText = ""
    logsFollow = false
    Qt.callLater(refreshLogs)
  }

  function closeLogs() {
    logsFollow = false
    logsFollowTimer.stop()
    logsEntryId = ""
    logsText = ""
  }

  function refreshLogs() {
    var entryId = logsEntryId
    if (!entryId) return
    var tail = logsTailLines
    runForEntry(entryId, "logs --tail " + tail, "logs:" + entryId)
  }

  function maybeAutoRefreshLogs() {
    if (!logsEntryId) return
    if (!logsFollow) return
    refreshLogs()
  }

  Plasma5Support.DataSource {
    id: exec
    engine: "executable"
    connectedSources: []

    function exec(cmd, tag) {
      if (!cmd) return
      connectSource(tag + "\n" + cmd)
    }

    onNewData: (sourceName, data) => {
      var splitIndex = sourceName.indexOf("\n")
      var tag = splitIndex >= 0 ? sourceName.slice(0, splitIndex) : ""

      var exitCode = data["exit code"]
      var stdout = (data["stdout"] || "")
      var stderr = (data["stderr"] || "")

      disconnectSource(sourceName)

      if (exitCode !== 0) {
        // Keep per-entry error when possible; fall back to global.
        if (tag.startsWith("ps_jsonstatus:")) {
          var entryIdE = tag.slice("ps_jsonstatus:".length)
          setEntryProps(entryIdE, {
            status: "error",
            statusText: (stderr && stderr.trim().length) ? stderr.trim() : i18n("docker compose ps failed"),
            containersText: "",
            busy: false
          })
        } else if (tag.startsWith("logs:")) {
          // logs errors shown in inline viewer
          if (stderr && stderr.trim().length) logsText = stderr.trim()
        } else {
          lastError = (stderr && stderr.trim().length > 0) ? stderr.trim() : ("Command failed (exit " + exitCode + ")")
        }
      }

      if (tag.startsWith("ps_running:")) {
        var entryIdR = tag.slice("ps_running:".length)
        var runningCount = parseInt(stdout.trim()) || 0
        // Store for later processing when we get ps_any response
        if (!root._psRunning) root._psRunning = {}
        root._psRunning[entryIdR] = runningCount
      } else if (tag.startsWith("ps_any:")) {
        var entryIdA = tag.slice("ps_any:".length)
        var totalCount = parseInt(stdout.trim()) || 0
        var running = (root._psRunning && root._psRunning[entryIdA]) ? root._psRunning[entryIdA] : 0

        var status = "unknown"
        var statusText = i18n("No containers")
        if (running > 0) {
          status = "running"
          statusText = i18n("Running (%1)", running)
        } else if (totalCount > 0) {
          status = "stopped"
          statusText = i18n("Stopped (%1)", totalCount)
        }

        setEntryProps(entryIdA, {
          status: status,
          statusText: statusText,
          busy: false
        })
        debugPsResponses += 1
      } else if (tag.startsWith("ps_list:")) {
        var entryIdL = tag.slice("ps_list:".length)
        var lines = stdout.split(/\r?\n/).filter(function(s) { return s && s.trim().length })
        var text = lines.join(" · ")
        setEntryProps(entryIdL, {
          containersText: text
        })
      } else if (tag.startsWith("action_done:")) {
        var entryIdD = tag.slice("action_done:".length)
        setBusy(entryIdD, false)
        Qt.callLater(refreshEntry, entryIdD)
      } else if (tag.startsWith("logs:")) {
        // Populate inline logs viewer
        logsText = stdout
      }
    }
  }

  Timer {
    id: refreshTimer
    interval: refreshIntervalMs
    repeat: true
    running: true
    onTriggered: refreshAll()
  }

  Timer {
    id: refreshDoneTimer
    interval: 500
    repeat: false
    onTriggered: refreshing = false
  }

  Component.onCompleted: {
    loadEntriesFromConfig()
    refreshAll()
  }

  // Compact panel icon
  compactRepresentation: Item {
    id: compact

    implicitWidth: Kirigami.Units.iconSizes.smallMedium + Kirigami.Units.smallSpacing * 2
    implicitHeight: Kirigami.Units.iconSizes.smallMedium + Kirigami.Units.smallSpacing * 2

    // Click/tap handling: different panel/tray hosts forward pointer events differently.
    // TapHandler tends to be more reliable than MouseArea in some Plasma 6 scenarios.
    TapHandler {
      acceptedButtons: Qt.LeftButton
      onTapped: {
        console.log("dockercompose: compact tapped; toggling expanded")
        root.debugBump("tap")
        root.togglePopup()
      }
    }

    MouseArea {
      anchors.fill: parent
      acceptedButtons: Qt.LeftButton
      onClicked: {
        console.log("dockercompose: compact clicked; toggling expanded")
        root.debugBump("click")
        root.togglePopup()
      }
    }

    Layout.minimumWidth: implicitWidth
    Layout.preferredWidth: implicitWidth
    Layout.maximumWidth: implicitWidth
    Layout.minimumHeight: implicitHeight
    Layout.preferredHeight: implicitHeight
    Layout.maximumHeight: implicitHeight

    Kirigami.Icon {
      anchors.centerIn: parent
      width: Kirigami.Units.iconSizes.smallMedium
      height: Kirigami.Units.iconSizes.smallMedium
      source: Qt.resolvedUrl("../icons/" + (root.runningCount() > 0 ? "docker-green.svg" : "docker-cyan.svg"))
    }


  }

  NumberAnimation {
    id: debugFlashAnim
    target: root
    property: "debugFlash"
    from: 1
    to: 0
    duration: 450
  }

  // Some hosts (notably System Tray) do not reliably toggle plasmoid.expanded/fullRepresentation.
  // Use a PlasmaCore.Dialog popup anchored to the applet.
  PlasmaCore.Dialog {
    id: popupDialog
    visible: false
    location: PlasmaCore.Types.Floating
    visualParent: root
    flags: Qt.Popup

    // Keep a sane size for the popup
    mainItem: Item {
      implicitWidth: Kirigami.Units.gridUnit * 26
      implicitHeight: Kirigami.Units.gridUnit * 18

      ColumnLayout {
        anchors.fill: parent
        spacing: Kirigami.Units.smallSpacing

        RowLayout {
          Layout.fillWidth: true

          Kirigami.Heading {
            text: i18n("Docker Compose")
            level: 2
          }

          Item { Layout.fillWidth: true }

          QQC2.ToolButton {
            text: root.adding ? i18n("Cancel") : i18n("Add")
            icon.name: root.adding ? "dialog-cancel" : "list-add"
            onClicked: {
              root.adding = !root.adding
              if (!root.adding) {
                root.addLabel = ""
                root.addComposeFile = ""
              }
            }
          }

          QQC2.ToolButton {
            text: i18n("Refresh")
            icon.name: "view-refresh"
            onClicked: refreshAll()
          }

          QQC2.ToolButton {
            text: i18n("Close")
            icon.name: "dialog-close"
            onClicked: popupDialog.visible = false
          }
        }

        Kirigami.InlineMessage {
          Layout.fillWidth: true
          visible: lastError.length > 0
          type: Kirigami.MessageType.Error
          text: lastError
        }

        Kirigami.InlineMessage {
          id: removeInlineConfirm
          Layout.fillWidth: true
          visible: root.removeConfirmEntryId && root.removeConfirmEntryId.length > 0
          type: Kirigami.MessageType.Warning
          text: i18n("Remove this compose project from the widget list? (No docker commands will be run)")
          actions: [
            Kirigami.Action {
              text: i18n("Remove")
              icon.name: "edit-delete"
              onTriggered: {
                var id = root.removeConfirmEntryId
                root.removeConfirmEntryId = ""
                root.removeEntry(id)
              }
            },
            Kirigami.Action {
              text: i18n("Cancel")
              icon.name: "dialog-cancel"
              onTriggered: root.removeConfirmEntryId = ""
            }
          ]
        }

        // Inline add form
        Kirigami.FormLayout {
          Layout.fillWidth: true
          visible: root.adding

          QQC2.TextField {
            Kirigami.FormData.label: i18n("Label")
            text: root.addLabel
            placeholderText: i18n("Optional")
            onTextChanged: root.addLabel = text
          }

          RowLayout {
            Kirigami.FormData.label: i18n("Compose file")
            Layout.fillWidth: true

            QQC2.TextField {
              id: addComposeFileField
              Layout.fillWidth: true
              text: root.addComposeFile
              placeholderText: "/path/to/docker-compose.yml"
              onTextChanged: root.addComposeFile = text
            }

            QQC2.ToolButton {
              text: i18n("Browse")
              icon.name: "document-open"
              onClicked: fileDialog.open()
            }

            QQC2.ToolButton {
              text: i18n("Save")
              icon.name: "dialog-ok"
              enabled: root.addComposeFile && root.addComposeFile.trim().length > 0
              onClicked: {
                root.addEntry(root.addLabel, root.addComposeFile)
                root.addLabel = ""
                root.addComposeFile = ""
                root.adding = false
              }
            }
          }
        }

        Kirigami.InlineMessage {
          Layout.fillWidth: true
          visible: entriesModel.count === 0 && !root.adding
          type: Kirigami.MessageType.Information
          text: i18n("No compose projects added. Click Add to register a docker-compose.yml file.")
        }

        ListView {
          Layout.fillWidth: true
          Layout.fillHeight: true
          clip: true
          spacing: Kirigami.Units.smallSpacing
          model: entriesModel
          visible: !(root.logsEntryId && root.logsEntryId.length > 0)

          delegate: Item {
            width: ListView.view.width
            height: row.implicitHeight

            ComposeRow {
              id: row
              width: parent.width
              entryId: model.id
              label: model.label
              composeFile: model.composeFile
              status: model.status
              statusText: model.statusText
              containersText: model.containersText
              busy: model.busy

              onStart: (id) => root.startEntry(id)
              onStop: (id) => root.stopEntry(id)
              onDown: (id) => root.downEntry(id)
              onLogs: (id) => root.showLogs(id)
              onRemove: (id) => {
                root.removeConfirmEntryId = id
              }
              onHelpText: (t) => root.hoverHelpText = t
            }
          }
        }

        // Inline logs viewer (replaces popup dialog)
        ColumnLayout {
          Layout.fillWidth: true
          Layout.fillHeight: true
          visible: root.logsEntryId && root.logsEntryId.length > 0
          spacing: Kirigami.Units.smallSpacing

          RowLayout {
            Layout.fillWidth: true

            QQC2.ToolButton {
              text: i18n("Back")
              icon.name: "go-previous"
              onClicked: root.closeLogs()
            }

            QQC2.Label {
              Layout.fillWidth: true
              text: i18n("Logs")
              font.pointSize: Kirigami.Theme.defaultFont.pointSize
              elide: Text.ElideRight
            }

            QQC2.ToolButton {
              text: i18n("Refresh")
              icon.name: "view-refresh"
              onClicked: root.refreshLogs()
            }
          }

          RowLayout {
            Layout.fillWidth: true

            QQC2.CheckBox {
              text: i18n("Follow")
              checked: root.logsFollow
              onToggled: {
                root.logsFollow = checked
                if (checked) root.logsFollowTimer.start()
                else root.logsFollowTimer.stop()
              }
            }

            Item { Layout.fillWidth: true }

            QQC2.Label {
              text: i18n("Tail %1", root.logsTailLines)
              opacity: 0.7
            }
          }

          QQC2.ScrollView {
            Layout.fillWidth: true
            Layout.fillHeight: true

            QQC2.TextArea {
              text: root.logsText
              readOnly: true
              wrapMode: Text.WrapAnywhere
            }
          }
        }

        // Bottom hover help bar (always reserves a bit of space so layout doesn't jump)
        Rectangle {
          Layout.fillWidth: true
          height: 1
          color: Kirigami.Theme.disabledTextColor
          opacity: 0.35
        }

        Item {
          Layout.fillWidth: true
          // Reserve space even when empty to avoid the list moving around.
          Layout.minimumHeight: Kirigami.Units.gridUnit * 1.2

          QQC2.Label {
            anchors.fill: parent
            anchors.margins: Kirigami.Units.smallSpacing
            text: root.hoverHelpText
            visible: true
            opacity: (root.hoverHelpText && root.hoverHelpText.length > 0) ? 0.8 : 0.0
            wrapMode: Text.Wrap
            elide: Text.ElideRight
            maximumLineCount: 2
            font.pointSize: Kirigami.Theme.smallFont.pointSize
          }
        }
      }
    }
  }

  // Keep fullRepresentation minimal for hosts that do support it.
  fullRepresentation: Item { }

  Platform.FileDialog {
    id: fileDialog
    title: i18n("Select compose file")
    // Some backends enforce name filters; keep broad.
    nameFilters: ["Compose files (*.yml *.yaml)", "All files (*)"]
    fileMode: Platform.FileDialog.OpenFile
    onAccepted: {
      // file is a url (file:///...)
      var url = String(fileDialog.file)
      var path = url
      if (url.startsWith("file://")) {
        path = decodeURIComponent(url.replace(/^file:\/\//, ""))
      }
      root.addComposeFile = path
    }
  }


    Timer {
      id: logsFollowTimer
      interval: 2000
      repeat: true
      running: false
      onTriggered: root.maybeAutoRefreshLogs()
    }
}
