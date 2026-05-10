import QtQuick
import QtQuick.Layouts
import QtQuick.Controls as QQC2

import org.kde.kirigami as Kirigami

ColumnLayout {
  id: root
  spacing: Kirigami.Units.smallSpacing

  // kcfg aliases (cfg_ prefix required)
  property alias cfg_dockerBinary: dockerBinaryField.text
  property alias cfg_refreshIntervalMs: refreshIntervalSpin.value
  property alias cfg_logsTailLines: logsTailSpin.value

  // Stored list of compose files (we don't expose this directly in the UI, but the config system expects it)
  property alias cfg_composeEntriesJson: composeEntriesJsonField.text

  // Plasma may try to set "*_Default" properties on the config page root; define them so this doesn't error.
  property string cfg_dockerBinaryDefault
  property int cfg_refreshIntervalMsDefault
  property int cfg_logsTailLinesDefault
  property string cfg_composeEntriesJsonDefault

  // Some hosts also try to set a generic title property.
  property string title

  // Hidden field backing cfg_composeEntriesJson
  QQC2.TextArea {
    id: composeEntriesJsonField
    visible: false
    text: "[]"
  }

  Kirigami.FormLayout {
    Layout.fillWidth: true

    QQC2.TextField {
      id: dockerBinaryField
      Kirigami.FormData.label: i18n("Docker binary")
      placeholderText: "docker"
    }

    QQC2.SpinBox {
      id: refreshIntervalSpin
      Kirigami.FormData.label: i18n("Refresh interval (ms)")
      from: 500
      to: 60000
      stepSize: 500
    }

    QQC2.SpinBox {
      id: logsTailSpin
      Kirigami.FormData.label: i18n("Logs tail lines")
      from: 10
      to: 10000
      stepSize: 10
    }
  }

  Kirigami.InlineMessage {
    Layout.fillWidth: true
    type: Kirigami.MessageType.Information
    text: i18n("This widget runs docker compose commands via the Plasma executable data engine. Ensure your user can run docker without prompts.")
  }
}
