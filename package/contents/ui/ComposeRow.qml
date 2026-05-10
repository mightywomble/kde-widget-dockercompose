import QtQuick
import QtQuick.Layouts
import QtQuick.Controls as QQC2

import org.kde.kirigami as Kirigami

RowLayout {
  id: root

  property string entryId: ""
  property string label: ""
  property string composeFile: ""
  // running | stopped | unknown | error
  property string status: "unknown"
  property string statusText: ""
  property string containersText: ""
  property bool busy: false

  // Callbacks provided by parent
  property var onStart
  property var onStop
  property var onDown
  property var onLogs
  property var onRemove

  // Emitted when action buttons are hovered; parent can render help text inline.
  signal helpText(string text)

  spacing: Kirigami.Units.smallSpacing


  ColumnLayout {
    Layout.fillWidth: true
    spacing: 0

    QQC2.Label {
      Layout.fillWidth: true
      text: label && label.length ? label : composeFile
      elide: Text.ElideRight
      opacity: (status === "stopped") ? 0.7 : 1.0
    }

    QQC2.Label {
      Layout.fillWidth: true
      text: statusText && statusText.length ? statusText : status
      opacity: 0.6
      font.pointSize: Kirigami.Theme.smallFont.pointSize
      elide: Text.ElideRight
    }

  ColumnLayout {
    Layout.fillWidth: true
    visible: containersText && containersText.length > 0
    spacing: 2
    Layout.topMargin: 2

    Repeater {
      model: (containersText && containersText.length) ? containersText.split(/\s*·\s*/) : []

      delegate: RowLayout {
        Layout.fillWidth: true
        spacing: Kirigami.Units.smallSpacing

        readonly property string raw: String(modelData || "")
        readonly property int sep: raw.indexOf(":")
        readonly property string cName: (sep >= 0) ? raw.slice(0, sep) : raw
        readonly property string cState: (sep >= 0) ? raw.slice(sep + 1) : ""

        Rectangle {
          width: Kirigami.Units.smallSpacing
          height: Kirigami.Units.smallSpacing
          radius: width
          color: {
            var s = cState.toLowerCase()
            if (s === "running") return "#2ecc71"
            if (s === "exited" || s === "dead" || s === "stopped") return "#00bcd4"
            if (s === "restarting") return "#f39c12"
            if (s === "paused") return "#9b59b6"
            return Kirigami.Theme.disabledTextColor
          }
          opacity: 0.95
        }

        QQC2.Label {
          Layout.fillWidth: true
          text: cName
          font.pointSize: Kirigami.Theme.defaultFont.pointSize
          font.weight: Font.DemiBold
          elide: Text.ElideRight
          opacity: 0.92
        }

        QQC2.Label {
          text: cState
          font.pointSize: Kirigami.Theme.defaultFont.pointSize
          opacity: 0.70
        }
      }
    }
  }
  }

  QQC2.ToolButton {
    text: i18n("Start")
    enabled: !busy && (status === "stopped" || status === "unknown" || status === "error")
    icon.name: "media-playback-start"
    display: QQC2.AbstractButton.IconOnly
    hoverEnabled: true
    onHoveredChanged: root.helpText(hovered ? i18n("Start (docker compose up -d)") : "")
    onClicked: if (onStart) onStart(entryId)
  }

  QQC2.ToolButton {
    text: i18n("Stop")
    enabled: !busy && (status === "running")
    icon.name: "media-playback-stop"
    display: QQC2.AbstractButton.IconOnly
    hoverEnabled: true
    onHoveredChanged: root.helpText(hovered ? i18n("Stop containers (docker compose stop)") : "")
    onClicked: if (onStop) onStop(entryId)
  }

  QQC2.ToolButton {
    text: i18n("Down")
    enabled: !busy && (status === "running" || status === "stopped" || status === "unknown")
    // "down" is destructive vs "stop"; use a distinct icon
    icon.name: "system-shutdown"
    display: QQC2.AbstractButton.IconOnly
    hoverEnabled: true
    onHoveredChanged: root.helpText(hovered ? i18n("Stop & remove containers (docker compose down)") : "")
    onClicked: if (onDown) onDown(entryId)
  }

  QQC2.ToolButton {
    text: i18n("Logs")
    enabled: !busy
    icon.name: "view-list-text"
    display: QQC2.AbstractButton.IconOnly
    hoverEnabled: true
    onHoveredChanged: root.helpText(hovered ? i18n("View logs (docker compose logs)") : "")
    onClicked: if (onLogs) onLogs(entryId)
  }

  QQC2.ToolButton {
    text: i18n("Remove")
    enabled: !busy
    icon.name: "edit-delete"
    display: QQC2.AbstractButton.IconOnly
    hoverEnabled: true
    onHoveredChanged: root.helpText(hovered ? i18n("Remove from widget list (does not run docker)") : "")
    onClicked: if (onRemove) onRemove(entryId)
  }
}
