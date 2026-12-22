import QtQuick
import qs.Commons
import qs.Commons as Commons

// Rounded horizontal progress meter matching Omarchy's native panel bars.
// Supports either a single fraction (0..1) with semantic thresholds or
// stacked segments (e.g. Memory: App + Wired + Cache).
Item {
  id: root

  property real value: 0        // 0..100
  property real warnAt: 80
  property real urgentAt: 92
  property real barHeight: Style.space(6)
  property color foreground: Commons.Color.foreground
  property color accentColor: Commons.Color.accent
  property bool useSemanticColor: true
  // Optional stacked segments: [{ pct: 0..100, opacity: 0.9, color?: color }]
  property var segments: []

  readonly property real clamped: Math.max(0, Math.min(100, isFinite(value) ? value : 0))
  readonly property color fillColor: {
    if (!useSemanticColor) return accentColor
    if (clamped >= urgentAt) return Commons.Color.urgent
    if (clamped >= warnAt) return Commons.Color.warning
    return accentColor
  }

  implicitHeight: barHeight
  height: barHeight

  Rectangle {
    id: track
    anchors.fill: parent
    radius: height / 2
    color: Qt.rgba(root.foreground.r, root.foreground.g, root.foreground.b, 0.12)
    clip: true

    Rectangle {
      visible: root.segments.length === 0 && root.clamped > 0
      anchors.left: parent.left
      anchors.top: parent.top
      anchors.bottom: parent.bottom
      radius: parent.radius
      width: Math.max(parent.height, parent.width * (root.clamped / 100))
      color: root.fillColor

      Behavior on width {
        NumberAnimation {
          duration: Style.duration(220)
          easing.type: Easing.OutCubic
        }
      }
      Behavior on color {
        ColorAnimation { duration: Style.duration(180) }
      }
    }

    Row {
      visible: root.segments.length > 0
      anchors.left: parent.left
      anchors.top: parent.top
      anchors.bottom: parent.bottom
      width: parent.width
      spacing: 0

      Repeater {
        model: root.segments

        Rectangle {
          required property var modelData
          readonly property real segPct: Math.max(0, Math.min(100, Number(modelData.pct) || 0))
          width: track.width * (segPct / 100)
          height: track.height
          color: modelData.color !== undefined ? modelData.color : root.fillColor
          opacity: modelData.opacity !== undefined ? Number(modelData.opacity) : 0.9

          Behavior on width {
            NumberAnimation {
              duration: Style.duration(220)
              easing.type: Easing.OutCubic
            }
          }
        }
      }
    }
  }
}
