import QtQuick
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// Smooth single- or dual-series area + line sparkline with hover inspection.
Item {
  id: root

  property var points: []             // [{ t: unixSeconds, v: number }]
  property var secondaryPoints: []    // optional second series (e.g. Write / Upload)
  property real minVal: 0
  property real maxVal: 100
  property bool autoScale: false
  property string unit: "%"           // "%", "W", "kibps", etc.
  property int decimals: 0
  property string primaryPrefix: ""   // e.g. "R " or "▼ "
  property string secondaryPrefix: "" // e.g. "W " or "▲ "
  property color foreground: Commons.Color.foreground
  property color lineColor: Commons.Color.accent
  property color secondaryColor: Commons.Color.warning
  property string fontFamily: Style.font.family

  implicitHeight: Style.space(40)
  height: implicitHeight

  readonly property int count: Array.isArray(points) ? points.length : 0
  readonly property int secondaryCount: Array.isArray(secondaryPoints) ? secondaryPoints.length : 0
  readonly property bool hasSecondary: secondaryCount >= 2

  readonly property int hoveredIndex: {
    if (!mouse.containsMouse || count <= 0 || width <= 0) return -1
    var ratio = Math.max(0, Math.min(1, mouse.mouseX / width))
    return Math.min(count - 1, Math.max(0, Math.round(ratio * (count - 1))))
  }
  readonly property var hoveredPoint: hoveredIndex >= 0 && hoveredIndex < count ? points[hoveredIndex] : null
  readonly property var hoveredSecondary: (hasSecondary && hoveredIndex >= 0 && hoveredIndex < secondaryCount) ? secondaryPoints[hoveredIndex] : null

  readonly property real effectiveMax: {
    if (!autoScale) return maxVal
    var peak = 1
    for (var i = 0; i < count; i++) {
      var v = Number(points[i].v)
      if (isFinite(v) && v > peak) peak = v
    }
    for (var j = 0; j < secondaryCount; j++) {
      var sv = Number(secondaryPoints[j].v)
      if (isFinite(sv) && sv > peak) peak = sv
    }
    return peak * 1.15
  }

  onPointsChanged: canvas.requestPaint()
  onSecondaryPointsChanged: canvas.requestPaint()
  onLineColorChanged: canvas.requestPaint()
  onSecondaryColorChanged: canvas.requestPaint()
  onForegroundChanged: canvas.requestPaint()
  onHoveredIndexChanged: canvas.requestPaint()
  onWidthChanged: canvas.requestPaint()
  onHeightChanged: canvas.requestPaint()

  function formatHoverTime(unixSec) {
    if (!unixSec || unixSec <= 0) return ""
    return Qt.locale(Commons.I18n.formatLocale).toString(new Date(unixSec * 1000), "HH:mm:ss")
  }

  function formatHoverValue(v) {
    if (v === null || v === undefined || !isFinite(Number(v))) return "—"
    var n = Number(v)
    if (root.unit === "kibps") {
      if (n >= 1048576) return Commons.I18n.formatNumber(n / 1048576, 1) + " GB/s"
      if (n >= 1024) return Commons.I18n.formatNumber(n / 1024, 1) + " MB/s"
      if (n >= 10) return Commons.I18n.formatNumber(Math.round(n), 0) + " KB/s"
      if (n > 0) return Commons.I18n.formatNumber(n, 1) + " KB/s"
      return "0 KB/s"
    }
    var dec = root.decimals
    if (dec === 0 && n > 0 && n < 10 && root.unit !== "%") dec = 1
    return Commons.I18n.formatNumber(n, dec) + root.unit
  }

  Rectangle {
    anchors.fill: parent
    radius: Style.cornerRadius
    color: Qt.rgba(root.foreground.r, root.foreground.g, root.foreground.b, 0.05)
    border.width: 1
    border.color: Qt.rgba(root.foreground.r, root.foreground.g, root.foreground.b, 0.08)
  }

  Canvas {
    id: canvas
    anchors.fill: parent
    anchors.margins: Style.space(2)
    antialiasing: true

    onPaint: {
      var ctx = getContext("2d")
      var w = width
      var h = height
      ctx.clearRect(0, 0, w, h)
      if (w <= 2 || h <= 2) return

      // Subtle 50% reference line
      ctx.save()
      ctx.strokeStyle = Qt.rgba(root.foreground.r, root.foreground.g, root.foreground.b, 0.09)
      ctx.lineWidth = 1
      ctx.beginPath()
      var midY = Math.round(h / 2) + 0.5
      ctx.moveTo(0, midY)
      ctx.lineTo(w, midY)
      ctx.stroke()
      ctx.restore()

      var pts = root.points
      if (!Array.isArray(pts) || pts.length < 2) return

      var lo = root.minVal
      var hi = Math.max(lo + 0.001, root.effectiveMax)
      var span = hi - lo
      var padY = 2
      var drawH = Math.max(2, h - padY * 2)

      function yFor(val) {
        var norm = Math.max(0, Math.min(1, (val - lo) / span))
        return padY + drawH * (1 - norm)
      }

      function drawSeries(arr, color, fillAlpha) {
        if (!Array.isArray(arr) || arr.length < 2) return
        var stepX = w / (arr.length - 1)
        var grad = ctx.createLinearGradient(0, 0, 0, h)
        grad.addColorStop(0, Qt.rgba(color.r, color.g, color.b, fillAlpha))
        grad.addColorStop(1, Qt.rgba(color.r, color.g, color.b, 0.02))

        ctx.beginPath()
        ctx.moveTo(0, h)
        for (var i = 0; i < arr.length; i++) {
          ctx.lineTo(i * stepX, yFor(Number(arr[i].v) || 0))
        }
        ctx.lineTo(w, h)
        ctx.closePath()
        ctx.fillStyle = grad
        ctx.fill()

        ctx.beginPath()
        for (var j = 0; j < arr.length; j++) {
          var px = j * stepX
          var py = yFor(Number(arr[j].v) || 0)
          if (j === 0) ctx.moveTo(px, py)
          else ctx.lineTo(px, py)
        }
        ctx.strokeStyle = Qt.rgba(color.r, color.g, color.b, 0.92)
        ctx.lineWidth = 1.5
        ctx.lineJoin = "round"
        ctx.stroke()
      }

      // Draw secondary first so primary stays crisp on top
      if (root.hasSecondary) {
        drawSeries(root.secondaryPoints, root.secondaryColor, 0.20)
      }
      drawSeries(pts, root.lineColor, root.hasSecondary ? 0.22 : 0.28)

      // Hover crosshair & dots
      if (root.hoveredIndex >= 0 && root.hoveredIndex < pts.length) {
        var stepX = w / (pts.length - 1)
        var hx = root.hoveredIndex * stepX
        var hy = yFor(Number(pts[root.hoveredIndex].v) || 0)

        ctx.beginPath()
        ctx.moveTo(hx, 0)
        ctx.lineTo(hx, h)
        ctx.strokeStyle = Qt.rgba(root.foreground.r, root.foreground.g, root.foreground.b, 0.32)
        ctx.lineWidth = 1
        ctx.stroke()

        if (root.hasSecondary && root.hoveredIndex < root.secondaryPoints.length) {
          var sy = yFor(Number(root.secondaryPoints[root.hoveredIndex].v) || 0)
          ctx.beginPath()
          ctx.arc(hx, sy, 2.8, 0, Math.PI * 2)
          ctx.fillStyle = root.secondaryColor
          ctx.fill()
        }

        ctx.beginPath()
        ctx.arc(hx, hy, 3, 0, Math.PI * 2)
        ctx.fillStyle = root.lineColor
        ctx.fill()
      }
    }
  }

  MouseArea {
    id: mouse
    anchors.fill: parent
    hoverEnabled: true
  }

  PanelToolTip {
    visible: root.hoveredPoint !== null
    delay: 0
    fontFamily: root.fontFamily
    text: {
      if (!root.hoveredPoint) return ""
      var s = root.primaryPrefix + root.formatHoverValue(root.hoveredPoint.v)
      if (root.hoveredSecondary) {
        s += " · " + root.secondaryPrefix + root.formatHoverValue(root.hoveredSecondary.v)
      }
      if (root.hoveredPoint.t) s += " · " + root.formatHoverTime(root.hoveredPoint.t)
      return s
    }
  }
}
