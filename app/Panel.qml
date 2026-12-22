import QtQuick
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "Model.js" as Model

Panel {
  id: root
  moduleName: "theontho.bedside"
  ipcTarget: "theontho.bedside"
  manageIpc: false

  // ---- Local telemetry (drives bar readout; always fast & local) ----
  property var statusData: null
  property var localSnapshot: null
  property bool bedsideMissing: false
  property bool initialLoaded: false

  // ---- Active panel view state (local OR selected fleet host) ----
  property string selectedHost: ""          // "" = local host; else [hosts] name
  property var remoteSnapshot: null
  property string remoteError: ""
  property var summaryData: null
  property var topData: null
  property var portsData: null
  property var marksData: null
  property var sensorsData: null
  property var fleetRaw: ""
  property var fleetData: null

  property string activeTab: "overview"     // "overview" | "processes" | "sensors" | "silicon" | "fleet" | "system"
  property string timeRange: "1m"           // "1m" | "15m" | "1h" | "24h"
  property string topSort: "cpu"            // "cpu" | "mem" | "disk" | "gpu"
  property string fleetSort: "default"      // "default" | "cpu" | "power" | "temp" | "mem"
  property string sensorGroup: "all"
  property string sensorQuery: ""
  property bool showAllPorts: false
  property bool markComposerOpen: false
  property bool settingsOpen: false
  property string markFeedback: ""
  property string barModeOverride: ""
  property string barStyleOverride: ""

  property bool statusRefreshPending: false
  property bool localExportPending: false
  property bool remoteExportPending: false
  property bool summaryRefreshPending: false
  property bool topRefreshPending: false
  property bool portsRefreshPending: false
  property bool marksRefreshPending: false
  property bool sensorsRefreshPending: false
  property bool fleetRefreshPending: false

  readonly property string bridgeScriptPath: String(Qt.resolvedUrl("../helpers/bedside-bridge.py")).replace(/^file:\/\//, "")

  // ---- Derived properties ----
  readonly property bool isRemote: selectedHost !== ""
  readonly property var snapshot: isRemote ? remoteSnapshot : localSnapshot
  readonly property var activeStatus: isRemote ? null : statusData
  readonly property var barConfig: {
    var cfg = Model.normalizeBarConfig(root.settings)
    if (barModeOverride !== "") {
      cfg = Object.assign({}, cfg, {
        preset: barModeOverride,
        items: Model.presetItems(barModeOverride)
      })
    }
    if (barStyleOverride !== "") {
      cfg = Object.assign({}, cfg, { style: barStyleOverride })
    }
    return cfg
  }
  readonly property bool barIconOnly: Model.barConfigIsIconOnly(barConfig)
  readonly property bool daemonOnline: !!(statusData && statusData.running && statusData.answered)
  readonly property string barSeverity: Model.severityLevel(localSnapshot)
  readonly property string viewSeverity: Model.severityLevel(snapshot)
  readonly property color foreground: bar ? bar.foreground : Commons.Color.foreground
  readonly property color dim: Qt.darker(foreground, 1.45)
  readonly property color subtleBg: Qt.rgba(foreground.r, foreground.g, foreground.b, 0.05)
  readonly property string fontFamily: bar ? bar.fontFamily : Style.font.family
  readonly property bool verticalBar: bar ? (bar.position === "left" || bar.position === "right") : false

  readonly property string localHostName: (statusData && statusData.info && statusData.info.host)
    ? statusData.info.host
    : ((localSnapshot && localSnapshot.host) ? localSnapshot.host : "")

  readonly property var remoteHosts: Model.parseConfigHosts(bedsideConfigFile.text, localHostName)

  readonly property var hostOptions: {
    var opts = [{ value: "", label: localHostName !== "" ? (strings.t("host.local") + " · " + localHostName) : strings.t("host.local") }]
    for (var i = 0; i < remoteHosts.length; i++) {
      opts.push({ value: remoteHosts[i], label: remoteHosts[i] })
    }
    return opts
  }

  readonly property color indicatorColor: {
    if (bedsideMissing || (initialLoaded && !daemonOnline && !localSnapshot)) return Qt.darker(barForeground, 1.7)
    if (barSeverity === "urgent") return Commons.Color.urgent
    if (barSeverity === "warning") return Commons.Color.warning
    return barForeground
  }

  readonly property string barLabel: {
    if (verticalBar) return ""
    if (barIconOnly) return ""
    if (localSnapshot) return Model.formatBarReadout(localSnapshot, barConfig, Commons.I18n.formatNumber)
    if (initialLoaded && !daemonOnline) return "off"
    return ""
  }

  readonly property real openPanelIndicatorWidth: barLabel !== "" && !verticalBar ? button.paintedContentWidth : 0

  Translations {
    id: strings
    directory: Qt.resolvedUrl("i18n")
  }

  WatchedFile {
    id: bedsideConfigFile
    path: Commons.Color.home + "/.config/bedside/config.toml"
  }

  // ---- Actions ----

  function persistSettings(patch) {
    var entry = { id: root.moduleName }
    for (var k in root.settings) {
      if (k !== "id" && k !== "barMode") entry[k] = root.settings[k]
    }
    for (var pk in patch) {
      entry[pk] = patch[pk]
    }
    root.settings = entry
    if (root.bar && root.bar.shell && typeof root.bar.shell.updateEntryInline === "function") {
      root.bar.shell.updateEntryInline(root.moduleName, entry)
    }
  }

  function applyBarPreset(presetId) {
    barModeOverride = ""
    persistSettings({
      barPreset: presetId,
      barItems: Model.presetItems(presetId)
    })
  }

  function setBarItemMode(itemKey, mode) {
    barModeOverride = ""
    var nextItems = Object.assign({}, barConfig.items)
    nextItems[itemKey] = mode
    persistSettings({
      barPreset: "custom",
      barItems: nextItems
    })
  }

  function setBarStyle(styleId) {
    barStyleOverride = ""
    persistSettings({ barStyle: styleId })
  }

  function setMemFormat(fmt) {
    persistSettings({ memFormat: fmt })
  }

  function setPollMs(ms) {
    persistSettings({ pollMs: ms })
  }

  function cycleBarMode() {
    applyBarPreset(Model.nextBarPreset(barConfig.preset))
  }

  function selectHost(hostName) {
    var clean = Model.safeHostName(hostName)
    if (selectedHost === clean) return
    selectedHost = clean
    remoteSnapshot = null
    remoteError = ""
    summaryData = null
    topData = null
    portsData = null
    marksData = null
    showAllPorts = false
    if (clean !== "") markComposerOpen = false
    refreshActiveView()
  }

  function setTimeRange(rangeId) {
    if (timeRange === rangeId) return
    timeRange = rangeId
    refreshExportForActive(false)
  }

  function setTab(tabId) {
    if (activeTab === tabId) return
    activeTab = tabId
    if (root.opened) {
      if (tabId === "processes") refreshTop()
      else if (tabId === "sensors") refreshSensors()
      else if (tabId === "fleet") refreshFleet()
      else if (tabId === "system") {
        refreshPorts()
        refreshMarks()
      }
    }
  }

  function stepTab(delta) {
    var tabs = ["overview", "processes", "sensors", "silicon", "fleet", "system"]
    var idx = tabs.indexOf(activeTab)
    if (idx < 0) idx = 0
    setTab(tabs[(idx + delta + tabs.length) % tabs.length])
  }

  function setTopSort(sortKey) {
    if (topSort === sortKey) return
    topSort = sortKey
    refreshTop()
  }

  function setFleetSort(sortKey) {
    if (fleetSort === sortKey) return
    fleetSort = sortKey
    if (fleetRaw !== "") fleetData = Model.parseFleet(fleetRaw, fleetSort)
  }

  function inspectFleetHost(hostKey) {
    selectHost(hostKey)
    setTab("overview")
  }

  function launchTuiForHost(hostKey) {
    if (!root.bar) return
    root.close()
    var h = Model.safeHostName(hostKey)
    if (h !== "") root.bar.run("omarchy-launch-or-focus-tui --app-id=org.omarchy.bedside-" + h + " bedside --host " + h)
    else root.bar.run("omarchy-launch-or-focus-tui bedside")
  }

  function toggleMarkComposer() {
    if (isRemote) return
    markComposerOpen = !markComposerOpen
    markFeedback = ""
    if (markComposerOpen && panel.loadedContent && panel.loadedContent.markInput) {
      panel.loadedContent.markInput.text = ""
      Qt.callLater(function() {
        if (panel.loadedContent && panel.loadedContent.markInput) panel.loadedContent.markInput.forceActiveFocus()
      })
    }
  }

  function submitMark(rawText) {
    var clean = Model.plainClip(rawText, 180)
    if (clean === "" || markProc.running) return
    markProc.command = ["bedside", "mark", clean]
    markProc.running = true
  }

  function launchTui(fleet) {
    if (!root.bar) return
    root.close()
    if (fleet) {
      root.bar.run("omarchy-launch-or-focus-tui --app-id=org.omarchy.bedside-fleet bedside --fleet")
    } else if (isRemote) {
      var h = Model.safeHostName(selectedHost)
      if (h !== "") root.bar.run("omarchy-launch-or-focus-tui --app-id=org.omarchy.bedside-" + h + " bedside --host " + h)
      else root.bar.run("omarchy-launch-or-focus-tui bedside")
    } else {
      root.bar.run("omarchy-launch-or-focus-tui bedside")
    }
  }

  function startDaemon() {
    if (!root.bar) return
    root.bar.run("bedside service enable")
    daemonRetryTimer.restart()
  }

  function refreshStatus() {
    if (statusProc.running) {
      statusRefreshPending = true
      return
    }
    statusRefreshPending = false
    statusProc.running = true
  }

  function refreshLocalExport(lightweight) {
    if (localExportProc.running) {
      localExportPending = true
      return
    }
    localExportPending = false
    localExportProc.command = ["bedside"].concat(Model.exportArgs(root.timeRange, lightweight === true, ""))
    localExportProc.running = true
  }

  function refreshRemoteExport() {
    if (!isRemote) return
    if (remoteExportProc.running) {
      remoteExportPending = true
      return
    }
    remoteExportPending = false
    remoteExportProc.targetHost = selectedHost
    remoteExportProc.command = ["bedside"].concat(Model.exportArgs(root.timeRange, false, selectedHost))
    remoteExportProc.running = true
  }

  function refreshExportForActive(lightweight) {
    if (isRemote && root.opened) {
      refreshRemoteExport()
    } else {
      refreshLocalExport(lightweight)
    }
  }

  function refreshSummary() {
    if (summaryProc.running) {
      summaryRefreshPending = true
      return
    }
    summaryRefreshPending = false
    summaryProc.targetHost = selectedHost
    summaryProc.command = ["bedside"].concat(Model.summaryArgs(selectedHost))
    summaryProc.running = true
  }

  function refreshTop() {
    if (topProc.running) {
      topRefreshPending = true
      return
    }
    topRefreshPending = false
    topProc.targetHost = selectedHost
    topProc.targetSort = topSort
    topProc.command = ["bedside"].concat(Model.topArgs(topSort, selectedHost))
    topProc.running = true
  }

  function refreshPorts() {
    if (portsProc.running) {
      portsRefreshPending = true
      return
    }
    portsRefreshPending = false
    portsProc.targetHost = selectedHost
    portsProc.command = ["bedside"].concat(Model.portsArgs(selectedHost))
    portsProc.running = true
  }

  function refreshMarks() {
    if (marksProc.running) {
      marksRefreshPending = true
      return
    }
    marksRefreshPending = false
    marksProc.targetHost = selectedHost
    marksProc.command = ["bedside"].concat(Model.marksArgs(selectedHost))
    marksProc.running = true
  }

  function refreshSensors() {
    if (sensorsProc.running) {
      sensorsRefreshPending = true
      return
    }
    sensorsRefreshPending = false
    sensorsProc.command = ["python3", root.bridgeScriptPath, "sensors"]
    sensorsProc.running = true
  }

  function refreshFleet() {
    if (fleetProc.running) {
      fleetRefreshPending = true
      return
    }
    fleetRefreshPending = false
    fleetProc.command = ["python3", root.bridgeScriptPath, "fleet"]
    fleetProc.running = true
  }

  function refreshActiveView() {
    if (!isRemote) refreshStatus()
    refreshExportForActive(!root.opened)
    if (root.opened) {
      refreshSummary()
      if (activeTab === "processes") refreshTop()
      else if (activeTab === "sensors") refreshSensors()
      else if (activeTab === "fleet") refreshFleet()
      else if (activeTab === "system") {
        refreshPorts()
        refreshMarks()
      }
    }
  }

  function refreshAll() {
    refreshStatus()
    refreshLocalExport(!root.opened || isRemote)
    if (isRemote && root.opened) refreshRemoteExport()
    if (root.opened) {
      refreshSummary()
      if (activeTab === "processes") refreshTop()
      else if (activeTab === "sensors") refreshSensors()
      else if (activeTab === "fleet") refreshFleet()
      else if (activeTab === "system") {
        refreshPorts()
        refreshMarks()
      }
    }
  }

  function tempColor(c) {
    if (!Model.isNum(c)) return root.foreground
    if (c >= 90) return Commons.Color.urgent
    if (c >= 78) return Commons.Color.warning
    return root.foreground
  }

  function pctColor(p) {
    if (!Model.isNum(p)) return root.foreground
    if (p >= 92) return Commons.Color.urgent
    if (p >= 80) return Commons.Color.warning
    return root.foreground
  }

  function uptimeText() {
    var boot = activeStatus && activeStatus.info ? activeStatus.info.boot : 0
    var now = snapshot ? snapshot.timestamp : Math.floor(Date.now() / 1000)
    return Model.formatUptime(boot, now, Commons.I18n.formatNumber)
  }

  // ---- Lifecycle ----

  Component.onCompleted: {
    refreshStatus()
    refreshLocalExport(true)
  }

  onOpenedChanged: {
    if (opened) {
      refreshActiveView()
    } else {
      markComposerOpen = false
      settingsOpen = false
    }
  }

  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  ShellIpc {
    target: "theontho.bedside"
    function open(): void { root.open() }
    function close(): void { root.close() }
    function show(): void { root.open() }
    function hide(): void { root.close() }
    function toggle(): void { root.toggle() }
    function refresh(): void { root.refreshAll() }
    function cycleBarMode(): void { root.cycleBarMode() }
    function openTui(): void { root.launchTui(false) }
  }

  // ---- Subprocesses ----

  Process {
    id: statusProc
    command: ["bedside", "status", "--json"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        if (text && text.trim() !== "") {
          root.statusData = Model.parseStatus(text)
          root.bedsideMissing = false
          root.initialLoaded = true
        }
      }
    }
    onExited: function(exitCode) {
      if (exitCode === 127) {
        root.bedsideMissing = true
        root.initialLoaded = true
      } else if (!root.initialLoaded) {
        root.initialLoaded = true
      }
      if (root.statusRefreshPending) Qt.callLater(root.refreshStatus)
    }
  }

  Process {
    id: localExportProc
    command: ["bedside", "export", "--since", "5s", "--metrics", "*", "--json"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        var parsed = Model.parseExport(text, root.statusData)
        if (parsed) {
          root.localSnapshot = parsed
          root.bedsideMissing = false
          root.initialLoaded = true
        }
      }
    }
    onExited: function(exitCode) {
      if (exitCode === 127) {
        root.bedsideMissing = true
        root.initialLoaded = true
      }
      if (root.localExportPending) {
        Qt.callLater(function() { root.refreshLocalExport(!root.opened || root.isRemote) })
      }
    }
  }

  Process {
    id: remoteExportProc
    property string targetHost: ""
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        if (remoteExportProc.targetHost !== root.selectedHost) return
        var parsed = Model.parseExport(text, null)
        if (parsed) {
          root.remoteSnapshot = parsed
          root.remoteError = ""
        }
      }
    }
    onExited: function(exitCode) {
      if (remoteExportProc.targetHost === root.selectedHost && exitCode !== 0 && root.remoteSnapshot === null) {
        root.remoteError = strings.t("status.remoteError")
      }
      if (root.remoteExportPending && root.isRemote && root.opened) {
        Qt.callLater(root.refreshRemoteExport)
      }
    }
  }

  Process {
    id: summaryProc
    property string targetHost: ""
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        if (summaryProc.targetHost !== root.selectedHost) return
        var parsed = Model.parseSummary(text)
        if (parsed) root.summaryData = parsed
      }
    }
    onExited: {
      if (root.summaryRefreshPending && root.opened) Qt.callLater(root.refreshSummary)
    }
  }

  Process {
    id: topProc
    property string targetHost: ""
    property string targetSort: "cpu"
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        if (topProc.targetHost !== root.selectedHost || topProc.targetSort !== root.topSort) return
        var parsed = Model.parseTop(text, topProc.targetSort)
        if (parsed) root.topData = parsed
      }
    }
    onExited: {
      if (root.topRefreshPending && root.opened && root.activeTab === "processes") Qt.callLater(root.refreshTop)
    }
  }

  Process {
    id: portsProc
    property string targetHost: ""
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        if (portsProc.targetHost !== root.selectedHost) return
        var parsed = Model.parsePorts(text)
        if (parsed) root.portsData = parsed
      }
    }
    onExited: {
      if (root.portsRefreshPending && root.opened && root.activeTab === "system") Qt.callLater(root.refreshPorts)
    }
  }

  Process {
    id: marksProc
    property string targetHost: ""
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        if (marksProc.targetHost !== root.selectedHost) return
        var parsed = Model.parseMarks(text)
        if (parsed) root.marksData = parsed
      }
    }
    onExited: {
      if (root.marksRefreshPending && root.opened && root.activeTab === "system") Qt.callLater(root.refreshMarks)
    }
  }

  Process {
    id: markProc
    onExited: function(exitCode) {
      if (exitCode === 0) {
        root.markComposerOpen = false
        root.markFeedback = strings.t("label.markSaved")
        markFeedbackTimer.restart()
        if (root.activeTab === "system") root.refreshMarks()
      }
    }
  }

  Process {
    id: sensorsProc
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        var parsed = Model.parseSensors(text)
        if (parsed) root.sensorsData = parsed
      }
    }
    onExited: {
      if (root.sensorsRefreshPending && root.opened && root.activeTab === "sensors") {
        Qt.callLater(root.refreshSensors)
      }
    }
  }

  Process {
    id: fleetProc
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        if (text && text.trim() !== "") {
          root.fleetRaw = text
          var parsed = Model.parseFleet(text, root.fleetSort)
          if (parsed) root.fleetData = parsed
        }
      }
    }
    onExited: {
      if (root.fleetRefreshPending && root.opened && root.activeTab === "fleet") {
        Qt.callLater(root.refreshFleet)
      }
    }
  }

  // ---- Timers ----

  Timer {
    id: localExportTimer
    interval: (root.opened && !root.isRemote)
      ? (root.timeRange === "1m" ? 1000 : 5000)
      : (root.barIconOnly ? 10000 : root.barConfig.pollMs)
    running: !root.bedsideMissing
    repeat: true
    onTriggered: root.refreshLocalExport(!(root.opened && !root.isRemote))
  }

  Timer {
    id: remoteExportTimer
    interval: root.timeRange === "1m" ? 2000 : 6000
    running: root.opened && root.isRemote && !root.bedsideMissing
    repeat: true
    onTriggered: root.refreshRemoteExport()
  }

  Timer {
    id: statusTimer
    interval: root.daemonOnline ? 60000 : 15000
    running: !root.bedsideMissing
    repeat: true
    onTriggered: root.refreshStatus()
  }

  Timer {
    id: summaryTimer
    interval: 60000
    running: root.opened && !root.bedsideMissing
    repeat: true
    onTriggered: root.refreshSummary()
  }

  Timer {
    id: topTimer
    interval: 5000
    running: root.opened && root.activeTab === "processes" && !root.bedsideMissing
    repeat: true
    onTriggered: root.refreshTop()
  }

  Timer {
    id: sensorsTimer
    interval: 2000
    running: root.opened && root.activeTab === "sensors" && !root.bedsideMissing
    repeat: true
    onTriggered: root.refreshSensors()
  }

  Timer {
    id: fleetTimer
    interval: 5000
    running: root.opened && root.activeTab === "fleet" && !root.bedsideMissing
    repeat: true
    onTriggered: root.refreshFleet()
  }

  Timer {
    id: systemTabTimer
    interval: 15000
    running: root.opened && root.activeTab === "system" && !root.bedsideMissing
    repeat: true
    onTriggered: {
      root.refreshPorts()
      root.refreshMarks()
    }
  }

  Timer {
    id: daemonRetryTimer
    interval: 1500
    repeat: false
    onTriggered: root.refreshAll()
  }

  Timer {
    id: markFeedbackTimer
    interval: 2500
    repeat: false
    onTriggered: root.markFeedback = ""
  }

  // ---- Bar Widget Button ----

  BarIconButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: "󰘚"
    labelText: root.barLabel
    foreground: root.indicatorColor
    tooltipText: Model.buildTooltip(root.localSnapshot, root.statusData, strings.t("tooltip.hint"), Commons.I18n.formatNumber)

    onPressed: function(mouseButton) {
      if (mouseButton === Qt.RightButton) root.cycleBarMode()
      else if (mouseButton === Qt.MiddleButton) root.launchTui(false)
      else root.toggle()
    }
  }

  // ---- Dropdown Panel ----

  KeyboardPanel {
    id: panel
    anchorItem: button
    owner: root
    bar: root.bar
    open: root.opened
    focusTarget: panel.loadedContent
    contentWidth: panel.fittedContentWidth(Style.space(496))
    contentHeight: panel.fittedContentHeight(Math.min(Style.space(700), Math.max(Style.space(230), panel.loadedContentHeight)))

    content: PanelKeyCatcher {
      id: keyCatcher
      property alias markInput: markInput
      anchors.fill: parent
      implicitHeight: headerColumn.implicitHeight + Style.space(10) + Math.min(Style.space(540), bodyColumn.implicitHeight)

      readonly property bool childOwnsKeys: markInput.activeFocus || sensorFilterInput.activeFocus || hostDropdown.popupOpen

      onCloseRequested: {
        if (root.settingsOpen) {
          root.settingsOpen = false
          keyCatcher.forceActiveFocus()
        } else if (root.markComposerOpen) {
          root.markComposerOpen = false
          keyCatcher.forceActiveFocus()
        } else if (sensorFilterInput.activeFocus) {
          root.sensorQuery = ""
          sensorFilterInput.text = ""
          keyCatcher.forceActiveFocus()
        } else if (hostDropdown.popupOpen) {
          hostDropdown.close()
        } else {
          root.close()
        }
      }
      onTabRequested: function(direction) {
        if (!childOwnsKeys && !root.settingsOpen) root.switchPanel(direction)
      }
      onMoveRequested: function(dx, dy) {
        if (!childOwnsKeys && !root.settingsOpen && dx !== 0) root.stepTab(dx > 0 ? 1 : -1)
      }

      Keys.onPressed: function(event) {
        if (childOwnsKeys) return
        if (event.key === Qt.Key_Comma) { root.settingsOpen = !root.settingsOpen; event.accepted = true; return }
        if (root.settingsOpen) return
        if (event.key === Qt.Key_1) { root.setTab("overview"); event.accepted = true }
        else if (event.key === Qt.Key_2) { root.setTab("processes"); event.accepted = true }
        else if (event.key === Qt.Key_3 || event.key === Qt.Key_S) { root.setTab("sensors"); event.accepted = true }
        else if (event.key === Qt.Key_4) { root.setTab("silicon"); event.accepted = true }
        else if (event.key === Qt.Key_5 || event.key === Qt.Key_F) { root.setTab("fleet"); event.accepted = true }
        else if (event.key === Qt.Key_6) { root.setTab("system"); event.accepted = true }
        else if (event.key === Qt.Key_R) { root.refreshAll(); event.accepted = true }
        else if (event.key === Qt.Key_T) { root.launchTui(false); event.accepted = true }
        else if (event.key === Qt.Key_M && !root.isRemote) { root.toggleMarkComposer(); event.accepted = true }
      }

      // ---- Fixed Header (Hero + Fleet Switcher + Mark Composer + Tabs) ----
      Column {
        id: headerColumn
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        spacing: Style.space(8)

        // Hero Row
        Item {
          width: parent.width
          implicitHeight: Math.max(heroIcon.implicitHeight, heroTitles.implicitHeight, heroActions.implicitHeight)

          PlainText {
            id: heroIcon
            text: "󰘚"
            color: root.viewSeverity === "urgent" ? Commons.Color.urgent
              : (root.viewSeverity === "warning" ? Commons.Color.warning : root.foreground)
            font.family: root.fontFamily
            font.pixelSize: Style.font.display
            anchors.left: parent.left
            anchors.verticalCenter: parent.verticalCenter
          }

          Column {
            id: heroTitles
            anchors.left: heroIcon.right
            anchors.leftMargin: Style.heroTitleInset(heroIcon.width)
            anchors.right: heroActions.left
            anchors.rightMargin: Style.space(8)
            anchors.verticalCenter: parent.verticalCenter
            spacing: Style.space(2)

            PlainText {
              width: parent.width
              text: {
                if (root.isRemote) return root.selectedHost
                if (root.activeStatus && root.activeStatus.info && root.activeStatus.info.cpu) return root.activeStatus.info.cpu
                if (root.snapshot && root.snapshot.host) return root.snapshot.host
                return strings.t("title")
              }
              color: root.foreground
              font.family: root.fontFamily
              font.pixelSize: Style.font.title
              font.bold: true
              elide: Text.ElideRight
            }

            PlainText {
              width: parent.width
              text: {
                if (root.markFeedback !== "") return "󰗡 " + root.markFeedback
                var bits = []
                if (root.isRemote) {
                  bits.push(strings.t("host.remote"))
                  if (root.snapshot && root.snapshot.host && root.snapshot.host !== root.selectedHost) {
                    bits.push(root.snapshot.host)
                  }
                  if (root.snapshot && root.snapshot.cpu.coreCount > 0) {
                    bits.push(strings.tn("label.coresCount", root.snapshot.cpu.coreCount, "%1 cores")
                      .arg(Commons.I18n.formatNumber(root.snapshot.cpu.coreCount)))
                  }
                } else if (root.activeStatus && root.activeStatus.info) {
                  if (root.activeStatus.info.host) bits.push(root.activeStatus.info.host)
                  if (root.activeStatus.info.cores > 0) {
                    bits.push(strings.tn("label.coresCount", root.activeStatus.info.cores, "%1 cores")
                      .arg(Commons.I18n.formatNumber(root.activeStatus.info.cores)))
                  }
                  if (root.activeStatus.info.boot > 0) bits.push(strings.t("label.uptime") + " " + root.uptimeText())
                }
                if (bits.length === 0) {
                  return root.bedsideMissing ? strings.t("status.missing")
                    : (root.daemonOnline ? strings.t("title") : strings.t("status.offline"))
                }
                return bits.join(" · ")
              }
              color: root.markFeedback !== "" ? Commons.Color.accent : root.dim
              font.family: root.fontFamily
              font.pixelSize: Style.font.caption
              font.bold: true
              elide: Text.ElideRight
            }
          }

          Row {
            id: heroActions
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            spacing: Style.space(3)

            PanelActionButton {
              visible: !root.isRemote && root.daemonOnline
              iconText: "󰃄"
              outlined: root.markComposerOpen
              tooltipText: strings.t("action.addMark")
              foreground: root.foreground
              fontFamily: root.fontFamily
              onClicked: root.toggleMarkComposer()
            }

            PanelActionButton {
              iconText: "󰆍"
              tooltipText: strings.t("action.openTui")
              foreground: root.foreground
              fontFamily: root.fontFamily
              onClicked: root.launchTui(false)
            }

            PanelActionButton {
              iconText: "󰒋"
              tooltipText: strings.t("action.openFleet")
              foreground: root.foreground
              fontFamily: root.fontFamily
              onClicked: root.launchTui(true)
            }

            PanelActionButton {
              iconText: "󰒓"
              outlined: root.settingsOpen
              tooltipText: strings.t("action.settings")
              foreground: root.foreground
              fontFamily: root.fontFamily
              onClicked: root.settingsOpen = !root.settingsOpen
            }

            PanelActionButton {
              iconText: "󰑐"
              tooltipText: strings.t("action.refresh")
              foreground: root.foreground
              fontFamily: root.fontFamily
              onClicked: root.refreshAll()
            }
          }
        }

        // Inline Quick Mark Composer
        Row {
          visible: root.markComposerOpen
          width: parent.width
          spacing: Style.space(6)

          TextField {
            id: markInput
            width: parent.width - saveMarkBtn.implicitWidth - parent.spacing
            placeholderText: strings.t("label.markPlaceholder")
            foreground: root.foreground
            font.family: root.fontFamily
            font.pixelSize: Style.font.bodySmall
            verticalPadding: Style.space(4)
            onAccepted: root.submitMark(text)
            Keys.onEscapePressed: {
              root.markComposerOpen = false
              keyCatcher.forceActiveFocus()
            }
          }

          Button {
            id: saveMarkBtn
            iconText: "󰐕"
            bordered: true
            foreground: root.foreground
            fontFamily: root.fontFamily
            onClicked: root.submitMark(markInput.text)
          }
        }

        // Fleet Host Switcher + Time Range Row
        Item {
          visible: !root.settingsOpen && (root.hostOptions.length > 1 || root.snapshot !== null)
          width: parent.width
          implicitHeight: Math.max(hostDropdown.visible ? hostDropdown.implicitHeight : 0, rangeRow.implicitHeight)

          Dropdown {
            id: hostDropdown
            visible: root.hostOptions.length > 1
            anchors.left: parent.left
            anchors.verticalCenter: parent.verticalCenter
            width: Style.space(188)
            rowHeight: Style.space(24)
            showLabel: false
            foreground: root.foreground
            fontFamily: root.fontFamily
            options: root.hostOptions
            value: root.selectedHost
            onChanged: function(v) { root.selectHost(v) }
          }

          Row {
            id: rangeRow
            visible: root.snapshot !== null && (root.activeTab === "overview" || root.activeTab === "silicon" || root.activeTab === "system")
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            spacing: Style.space(2)

            Repeater {
              model: ["1m", "15m", "1h", "24h"]

              Button {
                required property string modelData
                text: strings.t("range." + modelData)
                selected: root.timeRange === modelData
                bordered: false
                horizontalPadding: Style.space(6)
                verticalPadding: Style.space(3)
                foreground: root.foreground
                fontFamily: root.fontFamily
                fontSize: Style.font.caption
                onClicked: root.setTimeRange(modelData)
              }
            }
          }
        }

        // 6 Main Tabs
        Row {
          visible: !root.settingsOpen && (root.snapshot !== null || root.isRemote || root.activeTab === "fleet" || root.activeTab === "sensors")
          width: parent.width
          spacing: Style.space(4)

          Repeater {
            model: [
              { value: "overview", label: strings.t("tab.overview") },
              { value: "processes", label: strings.t("tab.processes") },
              { value: "sensors", label: strings.t("tab.sensors") },
              { value: "silicon", label: strings.t("tab.silicon") },
              { value: "fleet", label: strings.t("tab.fleet") },
              { value: "system", label: strings.t("tab.system") }
            ]

            Button {
              required property var modelData
              text: modelData.label
              selected: root.activeTab === modelData.value
              bordered: true
              horizontalPadding: Style.space(8)
              verticalPadding: Style.space(4)
              foreground: root.foreground
              fontFamily: root.fontFamily
              fontSize: Style.font.caption
              onClicked: root.setTab(modelData.value)
            }
          }
        }

        PanelSeparator {
          foreground: root.foreground
        }
      }

      // ---- Scrollable Body ----
      Flickable {
        id: bodyFlick
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: headerColumn.bottom
        anchors.topMargin: Style.space(10)
        anchors.bottom: parent.bottom
        contentWidth: width
        contentHeight: bodyColumn.implicitHeight
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        interactive: contentHeight > height

        WheelScroll {
          flickable: bodyFlick
        }

        Column {
          id: bodyColumn
          width: bodyFlick.width
          spacing: Style.space(12)

          // =================================================================
          // SETTINGS VIEW (Customizable top-bar items, conditions & format)
          // =================================================================
          Column {
            visible: root.settingsOpen
            width: parent.width
            spacing: Style.space(12)

            // Live Bar Preview
            Column {
              width: parent.width
              spacing: Style.space(6)

              Item {
                width: parent.width
                implicitHeight: Math.max(prevHdr.implicitHeight, prevBadge.implicitHeight)

                PanelSectionHeader {
                  id: prevHdr
                  anchors.left: parent.left
                  anchors.verticalCenter: parent.verticalCenter
                  text: strings.t("settings.preview")
                  foreground: root.foreground
                  fontFamily: root.fontFamily
                }

                PlainText {
                  id: prevBadge
                  anchors.right: parent.right
                  anchors.verticalCenter: parent.verticalCenter
                  color: Commons.Color.accent
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.caption
                  font.bold: true
                  text: strings.t("settings.preset." + root.barConfig.preset)
                }
              }

              BorderSurface {
                width: parent.width
                implicitHeight: Style.space(34)
                color: Commons.Color.bar.background
                borderSpec: Border.controlSpec("normal", root.foreground, Commons.Color.accent)
                radius: Style.cornerRadius

                Row {
                  anchors.right: parent.right
                  anchors.rightMargin: Style.space(12)
                  anchors.verticalCenter: parent.verticalCenter
                  spacing: Style.space(8)

                  PlainText {
                    anchors.verticalCenter: parent.verticalCenter
                    text: root.barLabel !== "" ? root.barLabel : strings.t("settings.iconOnlyPreview")
                    color: root.barLabel !== "" ? root.indicatorColor : root.dim
                    font.family: root.fontFamily
                    font.pixelSize: Style.font.bodySmall
                  }

                  PlainText {
                    anchors.verticalCenter: parent.verticalCenter
                    text: "󰘚"
                    color: root.indicatorColor
                    font.family: root.fontFamily
                    font.pixelSize: Style.font.subtitle
                  }
                }
              }
            }

            // Presets
            Column {
              width: parent.width
              spacing: Style.space(6)

              PanelSectionHeader {
                text: strings.t("settings.presets")
                foreground: root.foreground
                fontFamily: root.fontFamily
              }

              Row {
                width: parent.width
                spacing: Style.space(4)

                Repeater {
                  model: ["smart", "compute", "full", "cpu-ram", "icon"]

                  Button {
                    required property string modelData
                    text: strings.t("settings.preset." + modelData)
                    selected: root.barConfig.preset === modelData
                    bordered: true
                    horizontalPadding: Style.space(8)
                    verticalPadding: Style.space(4)
                    foreground: root.foreground
                    fontFamily: root.fontFamily
                    fontSize: Style.font.caption
                    onClicked: root.applyBarPreset(modelData)
                  }
                }
              }
            }

            PanelSeparator { foreground: root.foreground }

            // Per-metric toggles & conditions
            Column {
              width: parent.width
              spacing: Style.space(6)

              PanelSectionHeader {
                text: strings.t("settings.items")
                foreground: root.foreground
                fontFamily: root.fontFamily
              }

              Repeater {
                model: [
                  { key: "cpu", icon: "󰻠" },
                  { key: "mem", icon: "󰍛" },
                  { key: "gpu", icon: "󰢮" },
                  { key: "vram", icon: "󰢮" },
                  { key: "npu", icon: "󰧑" },
                  { key: "temp", icon: "󰔏" },
                  { key: "power", icon: "󱐋" },
                  { key: "disk", icon: "󰋊" },
                  { key: "net", icon: "󰛳" }
                ]

                Item {
                  id: cfgRow
                  required property var modelData
                  width: parent.width
                  implicitHeight: Math.max(cfgLblCol.implicitHeight, cfgModeRow.implicitHeight)

                  readonly property string itemMode: root.barConfig.items[modelData.key] || "off"

                  Column {
                    id: cfgLblCol
                    anchors.left: parent.left
                    anchors.right: cfgModeRow.left
                    anchors.rightMargin: Style.space(8)
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: Style.space(1)

                    PlainText {
                      width: parent.width
                      text: cfgRow.modelData.icon + " " + strings.t("settings.item." + cfgRow.modelData.key)
                      color: cfgRow.itemMode === "off" ? root.dim : root.foreground
                      font.family: root.fontFamily
                      font.pixelSize: Style.font.bodySmall
                      font.bold: cfgRow.itemMode !== "off"
                      elide: Text.ElideRight
                    }

                    PlainText {
                      width: parent.width
                      text: strings.t("settings.item." + cfgRow.modelData.key + ".cond")
                      color: root.dim
                      font.family: root.fontFamily
                      font.pixelSize: Style.font.caption
                      elide: Text.ElideRight
                    }
                  }

                  Row {
                    id: cfgModeRow
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: Style.space(3)

                    Repeater {
                      model: ["off", "active", "always"]

                      Button {
                        required property string modelData
                        text: strings.t("settings.mode." + modelData)
                        selected: cfgRow.itemMode === modelData
                        bordered: true
                        horizontalPadding: Style.space(7)
                        verticalPadding: Style.space(3)
                        foreground: root.foreground
                        fontFamily: root.fontFamily
                        fontSize: Style.font.caption
                        onClicked: root.setBarItemMode(cfgRow.modelData.key, modelData)
                      }
                    }
                  }
                }
              }
            }

            PanelSeparator { foreground: root.foreground }

            // Format & Refresh
            Column {
              width: parent.width
              spacing: Style.space(8)

              PanelSectionHeader {
                text: strings.t("settings.display")
                foreground: root.foreground
                fontFamily: root.fontFamily
              }

              // Label style
              Item {
                width: parent.width
                implicitHeight: Math.max(styleLbl.implicitHeight, styleBtns.implicitHeight)

                PlainText {
                  id: styleLbl
                  anchors.left: parent.left
                  anchors.verticalCenter: parent.verticalCenter
                  text: strings.t("settings.style")
                  color: root.foreground
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.caption
                }

                Row {
                  id: styleBtns
                  anchors.right: parent.right
                  anchors.verticalCenter: parent.verticalCenter
                  spacing: Style.space(4)

                  Repeater {
                    model: ["compact", "tagged", "icons"]

                    Button {
                      required property string modelData
                      text: strings.t("settings.style." + modelData)
                      selected: root.barConfig.style === modelData
                      bordered: true
                      horizontalPadding: Style.space(8)
                      verticalPadding: Style.space(3)
                      foreground: root.foreground
                      fontFamily: root.fontFamily
                      fontSize: Style.font.caption
                      onClicked: root.setBarStyle(modelData)
                    }
                  }
                }
              }

              // Memory unit
              Item {
                width: parent.width
                implicitHeight: Math.max(memFmtLbl.implicitHeight, memFmtBtns.implicitHeight)

                PlainText {
                  id: memFmtLbl
                  anchors.left: parent.left
                  anchors.verticalCenter: parent.verticalCenter
                  text: strings.t("settings.memFormat")
                  color: root.foreground
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.caption
                }

                Row {
                  id: memFmtBtns
                  anchors.right: parent.right
                  anchors.verticalCenter: parent.verticalCenter
                  spacing: Style.space(4)

                  Repeater {
                    model: ["gib", "pct"]

                    Button {
                      required property string modelData
                      text: strings.t("settings.memFormat." + modelData)
                      selected: root.barConfig.memFormat === modelData
                      bordered: true
                      horizontalPadding: Style.space(8)
                      verticalPadding: Style.space(3)
                      foreground: root.foreground
                      fontFamily: root.fontFamily
                      fontSize: Style.font.caption
                      onClicked: root.setMemFormat(modelData)
                    }
                  }
                }
              }

              // Bar refresh interval
              Item {
                width: parent.width
                implicitHeight: Math.max(pollLbl.implicitHeight, pollBtns.implicitHeight)

                PlainText {
                  id: pollLbl
                  anchors.left: parent.left
                  anchors.verticalCenter: parent.verticalCenter
                  text: strings.t("settings.poll")
                  color: root.foreground
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.caption
                }

                Row {
                  id: pollBtns
                  anchors.right: parent.right
                  anchors.verticalCenter: parent.verticalCenter
                  spacing: Style.space(4)

                  Repeater {
                    model: [1000, 3000, 5000]

                    Button {
                      required property int modelData
                      text: strings.t("settings.poll." + String(modelData))
                      selected: root.barConfig.pollMs === modelData
                      bordered: true
                      horizontalPadding: Style.space(8)
                      verticalPadding: Style.space(3)
                      foreground: root.foreground
                      fontFamily: root.fontFamily
                      fontSize: Style.font.caption
                      onClicked: root.setPollMs(modelData)
                    }
                  }
                }
              }
            }

            Item {
              width: parent.width
              implicitHeight: doneBtn.implicitHeight

              Button {
                id: doneBtn
                anchors.right: parent.right
                text: strings.t("settings.done")
                iconText: "󰄬"
                bordered: true
                selected: true
                foreground: root.foreground
                fontFamily: root.fontFamily
                onClicked: root.settingsOpen = false
              }
            }
          }

          // ---- Offline / Remote Error / Loading Card ----
          BorderSurface {
            visible: !root.settingsOpen && root.snapshot === null && root.activeTab !== "fleet" && root.activeTab !== "sensors"
            width: parent.width
            implicitHeight: offlineCol.implicitHeight + Style.space(24)
            color: root.subtleBg
            borderSpec: Border.controlSpec("normal", root.foreground, Commons.Color.accent)
            radius: Style.cornerRadius

            Column {
              id: offlineCol
              anchors.left: parent.left
              anchors.right: parent.right
              anchors.verticalCenter: parent.verticalCenter
              anchors.margins: Style.space(12)
              spacing: Style.space(8)

              PlainText {
                width: parent.width
                text: {
                  if (root.bedsideMissing) return strings.t("status.missing")
                  if (root.isRemote) return root.remoteError !== "" ? (root.remoteError + ": " + root.selectedHost) : strings.t("status.loading")
                  return root.initialLoaded ? strings.t("status.offline") : strings.t("status.loading")
                }
                color: root.foreground
                font.family: root.fontFamily
                font.pixelSize: Style.font.subtitle
                font.bold: true
              }

              PlainText {
                visible: !root.isRemote && root.initialLoaded && !root.bedsideMissing
                width: parent.width
                text: strings.t("status.offlineHint")
                color: root.dim
                font.family: root.fontFamily
                font.pixelSize: Style.font.bodySmall
                wrapMode: Text.WordWrap
              }

              Row {
                visible: root.isRemote && root.remoteError !== ""
                spacing: Style.space(8)

                Button {
                  text: strings.t("action.backToLocal")
                  bordered: true
                  foreground: root.foreground
                  fontFamily: root.fontFamily
                  onClicked: root.selectHost("")
                }

                Button {
                  text: strings.t("action.refresh")
                  iconText: "󰑐"
                  bordered: true
                  foreground: root.foreground
                  fontFamily: root.fontFamily
                  onClicked: root.refreshRemoteExport()
                }
              }

              Row {
                visible: !root.isRemote && root.initialLoaded && !root.bedsideMissing
                spacing: Style.space(8)

                Button {
                  text: strings.t("action.startDaemon")
                  bordered: true
                  foreground: root.foreground
                  fontFamily: root.fontFamily
                  onClicked: root.startDaemon()
                }

                Button {
                  text: strings.t("action.openTui")
                  iconText: "󰆍"
                  bordered: true
                  foreground: root.foreground
                  fontFamily: root.fontFamily
                  onClicked: root.launchTui(false)
                }
              }
            }
          }

          // =================================================================
          // TAB 1: OVERVIEW
          // =================================================================
          Column {
            visible: !root.settingsOpen && root.snapshot !== null && root.activeTab === "overview"
            width: parent.width
            spacing: Style.space(12)

            // ---- 4 KPI Tiles ----
            Row {
              width: parent.width
              spacing: Style.space(6)
              readonly property real tileW: (width - spacing * 3) / 4

              KpiTile {
                width: parent.tileW
                label: strings.t("kpi.cpu")
                value: root.snapshot ? Model.formatPct(root.snapshot.cpu.total, Commons.I18n.formatNumber) : "—"
                sub: root.snapshot && Model.isNum(root.snapshot.cpu.mhz)
                  ? Model.formatFreq(root.snapshot.cpu.mhz, Commons.I18n.formatNumber)
                  : (root.snapshot && Model.isNum(root.snapshot.cpu.load1)
                    ? strings.t("label.load") + " " + Commons.I18n.formatNumber(root.snapshot.cpu.load1, 2) : "")
                valueColor: root.snapshot ? root.pctColor(root.snapshot.cpu.total) : root.foreground
              }

              KpiTile {
                width: parent.tileW
                label: strings.t("kpi.memory")
                value: root.snapshot ? Model.formatPct(root.snapshot.memory.pct, Commons.I18n.formatNumber) : "—"
                sub: root.snapshot && Model.isNum(root.snapshot.memory.used)
                  ? Model.formatMiB(root.snapshot.memory.used, Commons.I18n.formatNumber)
                  : ""
                valueColor: root.snapshot ? root.pctColor(root.snapshot.memory.pct) : root.foreground
              }

              KpiTile {
                width: parent.tileW
                label: strings.t("kpi.temp")
                value: root.snapshot ? Model.formatTemp(root.snapshot.hotTemp, Commons.I18n.formatNumber) : "—"
                sub: root.snapshot && Model.isNum(root.snapshot.cpu.temp)
                  ? "CPU " + Model.formatTemp(root.snapshot.cpu.temp, Commons.I18n.formatNumber)
                  : ""
                valueColor: root.snapshot ? root.tempColor(root.snapshot.hotTemp) : root.foreground
              }

              KpiTile {
                width: parent.tileW
                label: strings.t("kpi.power")
                value: root.snapshot ? Model.formatPowerSigned(root.snapshot.power.watts, root.snapshot.power.charging, Commons.I18n.formatNumber) : "—"
                sub: {
                  if (!root.snapshot) return ""
                  if (Model.isNum(root.snapshot.power.battPct)) {
                    var b = Commons.I18n.formatNumber(Math.round(root.snapshot.power.battPct)) + "%"
                    return root.snapshot.power.charging ? (b + " 󰚥") : (root.snapshot.power.onAc ? (b + " AC") : b)
                  }
                  return root.snapshot.power.source || ""
                }
                valueColor: (root.snapshot && root.snapshot.power.charging) ? Commons.Color.accent : root.foreground
              }
            }

            // ---- Processor ----
            Column {
              width: parent.width
              spacing: Style.space(6)

              Item {
                width: parent.width
                implicitHeight: Math.max(cpuHdr.implicitHeight, cpuMeta.implicitHeight)

                PanelSectionHeader {
                  id: cpuHdr
                  text: strings.t("section.cpu")
                  foreground: root.foreground
                  fontFamily: root.fontFamily
                  anchors.left: parent.left
                  anchors.verticalCenter: parent.verticalCenter
                }

                PlainText {
                  id: cpuMeta
                  anchors.right: parent.right
                  anchors.verticalCenter: parent.verticalCenter
                  color: root.dim
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.caption
                  text: {
                    if (!root.snapshot) return ""
                    var c = root.snapshot.cpu
                    var parts = []
                    if (Model.isNum(c.load1)) {
                      parts.push(strings.t("label.load") + " " + Commons.I18n.formatNumber(c.load1, 2)
                        + " " + Commons.I18n.formatNumber(c.load5 || 0, 2)
                        + " " + Commons.I18n.formatNumber(c.load15 || 0, 2))
                    }
                    if (Model.isNum(c.max)) {
                      parts.push(strings.t("label.peakCore") + " " + Model.formatPct(c.max, Commons.I18n.formatNumber))
                    }
                    return parts.join(" · ")
                  }
                }
              }

              Sparkline {
                width: parent.width
                implicitHeight: Style.space(42)
                points: root.snapshot ? root.snapshot.cpu.history : []
                minVal: 0
                maxVal: 100
                unit: "%"
                foreground: root.foreground
                lineColor: root.snapshot ? root.pctColor(root.snapshot.cpu.total) : Commons.Color.accent
                fontFamily: root.fontFamily
              }

              MetricBar {
                width: parent.width
                value: root.snapshot && Model.isNum(root.snapshot.cpu.total) ? root.snapshot.cpu.total : 0
                foreground: root.foreground
                accentColor: Commons.Color.accent
              }

              Item {
                width: parent.width
                implicitHeight: Math.max(cpuSplitText.implicitHeight, cpuPsiText.implicitHeight)

                PlainText {
                  id: cpuSplitText
                  anchors.left: parent.left
                  color: root.dim
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.caption
                  text: {
                    if (!root.snapshot) return ""
                    var c = root.snapshot.cpu
                    var p = []
                    if (Model.isNum(c.usr)) p.push(strings.t("label.user") + " " + Model.formatPct(c.usr, Commons.I18n.formatNumber))
                    if (Model.isNum(c.sys)) p.push(strings.t("label.sys") + " " + Model.formatPct(c.sys, Commons.I18n.formatNumber))
                    if (Model.isNum(c.iow) && c.iow > 0) p.push(strings.t("label.iowait") + " " + Model.formatPct(c.iow, Commons.I18n.formatNumber))
                    if (Model.isNum(c.nbusy) && c.nbusy > 0) p.push(strings.t("label.busyCores") + ": " + Commons.I18n.formatNumber(c.nbusy))
                    return p.join("  ")
                  }
                }

                PlainText {
                  id: cpuPsiText
                  anchors.right: parent.right
                  color: (root.snapshot && ((root.snapshot.cpu.psiCpu || 0) >= 10 || (root.snapshot.cpu.psiMem || 0) >= 5))
                    ? Commons.Color.warning : root.dim
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.caption
                  text: {
                    if (!root.snapshot) return ""
                    var c = root.snapshot.cpu
                    if (!Model.isNum(c.psiCpu) && !Model.isNum(c.psiMem) && !Model.isNum(c.psiIo)) return ""
                    return strings.t("label.pressure") + " "
                      + Commons.I18n.formatNumber(Math.round(c.psiCpu || 0)) + "/"
                      + Commons.I18n.formatNumber(Math.round(c.psiMem || 0)) + "/"
                      + Commons.I18n.formatNumber(Math.round(c.psiIo || 0)) + "%"
                  }
                }
              }

              // Hybrid E / P / S CPU Tiers
              Row {
                visible: root.snapshot !== null && (
                  Model.isNum(root.snapshot.cpu.tierE)
                  || Model.isNum(root.snapshot.cpu.tierP)
                  || Model.isNum(root.snapshot.cpu.tierS)
                )
                width: parent.width
                spacing: Style.space(8)
                readonly property int tierCount: (root.snapshot && Model.isNum(root.snapshot.cpu.tierE) ? 1 : 0)
                  + (root.snapshot && Model.isNum(root.snapshot.cpu.tierP) ? 1 : 0)
                  + (root.snapshot && Model.isNum(root.snapshot.cpu.tierS) ? 1 : 0)
                readonly property real tierW: tierCount > 0 ? (width - spacing * (tierCount - 1)) / tierCount : width

                TierMiniCard {
                  visible: root.snapshot !== null && Model.isNum(root.snapshot.cpu.tierE)
                  width: parent.tierW
                  label: strings.t("label.tierE")
                  value: root.snapshot && Model.isNum(root.snapshot.cpu.tierE) ? root.snapshot.cpu.tierE : 0
                }

                TierMiniCard {
                  visible: root.snapshot !== null && Model.isNum(root.snapshot.cpu.tierP)
                  width: parent.tierW
                  label: strings.t("label.tierP")
                  value: root.snapshot && Model.isNum(root.snapshot.cpu.tierP) ? root.snapshot.cpu.tierP : 0
                }

                TierMiniCard {
                  visible: root.snapshot !== null && Model.isNum(root.snapshot.cpu.tierS)
                  width: parent.tierW
                  label: strings.t("label.tierS")
                  value: root.snapshot && Model.isNum(root.snapshot.cpu.tierS) ? root.snapshot.cpu.tierS : 0
                }
              }
            }

            PanelSeparator { foreground: root.foreground }

            // ---- Memory + Live Sparkline + Zram ----
            Column {
              width: parent.width
              spacing: Style.space(6)

              Item {
                width: parent.width
                implicitHeight: Math.max(memHdr.implicitHeight, memTotalText.implicitHeight)

                PanelSectionHeader {
                  id: memHdr
                  text: strings.t("section.memory")
                  foreground: root.foreground
                  fontFamily: root.fontFamily
                  anchors.left: parent.left
                  anchors.verticalCenter: parent.verticalCenter
                }

                PlainText {
                  id: memTotalText
                  anchors.right: parent.right
                  anchors.verticalCenter: parent.verticalCenter
                  color: root.foreground
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.caption
                  font.bold: true
                  text: root.snapshot && Model.isNum(root.snapshot.memory.used) && Model.isNum(root.snapshot.memory.total)
                    ? (Model.formatMiB(root.snapshot.memory.used, Commons.I18n.formatNumber)
                      + " / " + Model.formatMiB(root.snapshot.memory.total, Commons.I18n.formatNumber))
                    : "—"
                }
              }

              MetricBar {
                width: parent.width
                barHeight: Style.space(8)
                foreground: root.foreground
                accentColor: Commons.Color.accent
                value: root.snapshot && Model.isNum(root.snapshot.memory.pct) ? root.snapshot.memory.pct : 0
                segments: {
                  if (!root.snapshot || !Model.isNum(root.snapshot.memory.total) || root.snapshot.memory.total <= 0) return []
                  var m = root.snapshot.memory
                  if (!Model.isNum(m.app)) return []
                  var tot = m.total
                  var segs = [
                    { pct: (m.app / tot) * 100, color: Commons.Color.accent, opacity: 0.95 }
                  ]
                  if (Model.isNum(m.wired) && m.wired > 0) {
                    segs.push({ pct: (m.wired / tot) * 100, color: Commons.Color.warning, opacity: 0.85 })
                  }
                  if (Model.isNum(m.cache) && m.cache > 0) {
                    var rem = Math.max(0, 100 - ((m.app + (m.wired || 0)) / tot) * 100)
                    segs.push({ pct: Math.min(rem, (m.cache / tot) * 100), color: root.foreground, opacity: 0.25 })
                  }
                  return segs
                }
              }

              Sparkline {
                visible: root.snapshot !== null && root.snapshot.memory.history.length >= 2
                width: parent.width
                implicitHeight: Style.space(28)
                points: root.snapshot ? root.snapshot.memory.history : []
                minVal: 0
                maxVal: 100
                unit: "%"
                foreground: root.foreground
                lineColor: root.snapshot ? root.pctColor(root.snapshot.memory.pct) : Commons.Color.accent
                fontFamily: root.fontFamily
              }

              Item {
                width: parent.width
                implicitHeight: Math.max(memLegend.implicitHeight, swapText.implicitHeight)

                PlainText {
                  id: memLegend
                  anchors.left: parent.left
                  color: root.dim
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.caption
                  text: {
                    if (!root.snapshot) return ""
                    var m = root.snapshot.memory
                    var parts = []
                    if (Model.isNum(m.app)) parts.push(strings.t("label.app") + " " + Model.formatMiB(m.app, Commons.I18n.formatNumber))
                    if (Model.isNum(m.wired)) parts.push(strings.t("label.wired") + " " + Model.formatMiB(m.wired, Commons.I18n.formatNumber))
                    if (Model.isNum(m.cache)) parts.push(strings.t("label.cache") + " " + Model.formatMiB(m.cache, Commons.I18n.formatNumber))
                    return parts.join(" · ")
                  }
                }

                PlainText {
                  id: swapText
                  anchors.right: parent.right
                  color: root.dim
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.caption
                  text: {
                    if (!root.snapshot) return ""
                    var m = root.snapshot.memory
                    if (Model.isNum(m.zramRatio) && m.zramOrig > 0) {
                      return strings.t("label.zram") + " " + Model.formatMiB(m.zramMem, Commons.I18n.formatNumber)
                        + " (" + Commons.I18n.formatNumber(m.zramRatio, 1) + "×)"
                    }
                    if (Model.isNum(m.swapTotal) && m.swapTotal > 0) {
                      return strings.t("label.swap") + " " + Model.formatMiB(m.swapUsed || 0, Commons.I18n.formatNumber)
                    }
                    if (Model.isNum(m.avail)) {
                      return strings.t("label.avail") + " " + Model.formatMiB(m.avail, Commons.I18n.formatNumber)
                    }
                    return ""
                  }
                }
              }
            }

            // ---- GPU & NPU Strip ----
            PanelSeparator {
              visible: root.snapshot !== null && (root.snapshot.gpus.length > 0 || root.snapshot.npu !== null)
              foreground: root.foreground
            }

            Row {
              visible: root.snapshot !== null && (root.snapshot.gpus.length > 0 || root.snapshot.npu !== null)
              width: parent.width
              spacing: Style.space(8)
              readonly property bool hasGpu: root.snapshot !== null && root.snapshot.gpus.length > 0
              readonly property bool hasNpu: root.snapshot !== null && root.snapshot.npu !== null
              readonly property real cardW: (hasGpu && hasNpu) ? (width - spacing) / 2 : width

              BorderSurface {
                id: gpuOverviewCard
                visible: parent.hasGpu
                width: parent.cardW
                implicitHeight: gpuOverviewCol.implicitHeight + Style.space(16)
                color: root.subtleBg
                borderSpec: Border.controlSpec("normal", root.foreground, Commons.Color.accent)
                radius: Style.cornerRadius

                readonly property var gpu0: (root.snapshot && root.snapshot.gpus.length > 0) ? root.snapshot.gpus[0] : null

                Column {
                  id: gpuOverviewCol
                  anchors.left: parent.left
                  anchors.right: parent.right
                  anchors.verticalCenter: parent.verticalCenter
                  anchors.margins: Style.space(8)
                  spacing: Style.space(5)

                  Item {
                    width: parent.width
                    implicitHeight: gpuNameTxt.implicitHeight

                    PlainText {
                      id: gpuNameTxt
                      anchors.left: parent.left
                      anchors.right: gpuUtilTxt.left
                      anchors.rightMargin: Style.space(6)
                      text: "󰢮 " + (gpuOverviewCard.gpu0 ? gpuOverviewCard.gpu0.name : "GPU")
                      color: root.foreground
                      font.family: root.fontFamily
                      font.pixelSize: Style.font.caption
                      font.bold: true
                      elide: Text.ElideRight
                    }

                    PlainText {
                      id: gpuUtilTxt
                      anchors.right: parent.right
                      text: gpuOverviewCard.gpu0 ? Model.formatPct(gpuOverviewCard.gpu0.usage, Commons.I18n.formatNumber) : "—"
                      color: gpuOverviewCard.gpu0 ? root.pctColor(gpuOverviewCard.gpu0.usage) : root.foreground
                      font.family: root.fontFamily
                      font.pixelSize: Style.font.caption
                      font.bold: true
                    }
                  }

                  MetricBar {
                    width: parent.width
                    barHeight: Style.space(5)
                    value: (gpuOverviewCard.gpu0 && Model.isNum(gpuOverviewCard.gpu0.usage)) ? gpuOverviewCard.gpu0.usage : 0
                    foreground: root.foreground
                    accentColor: Commons.Color.accent
                  }

                  PlainText {
                    width: parent.width
                    color: root.dim
                    font.family: root.fontFamily
                    font.pixelSize: Style.font.caption
                    elide: Text.ElideRight
                    text: {
                      var g = gpuOverviewCard.gpu0
                      if (!g) return ""
                      var bits = []
                      if (Model.isNum(g.temp)) bits.push(Model.formatTemp(g.temp, Commons.I18n.formatNumber))
                      if (Model.isNum(g.memUsed) && Model.isNum(g.memTotal)) {
                        bits.push(Model.formatMiB(g.memUsed, Commons.I18n.formatNumber) + "/" + Model.formatMiB(g.memTotal, Commons.I18n.formatNumber))
                      } else if (Model.isNum(g.clockMhz)) {
                        bits.push(g.clockMhz > 0 ? Model.formatFreq(g.clockMhz, Commons.I18n.formatNumber) : "Idle")
                      }
                      if (Model.isNum(g.power)) bits.push(Model.formatWatts(g.power, Commons.I18n.formatNumber))
                      return bits.join(" · ")
                    }
                  }
                }
              }

              BorderSurface {
                id: npuOverviewCard
                visible: parent.hasNpu
                width: parent.cardW
                implicitHeight: npuOverviewCol.implicitHeight + Style.space(16)
                color: root.subtleBg
                borderSpec: Border.controlSpec("normal", root.foreground, Commons.Color.accent)
                radius: Style.cornerRadius

                readonly property var npu: root.snapshot ? root.snapshot.npu : null

                Column {
                  id: npuOverviewCol
                  anchors.left: parent.left
                  anchors.right: parent.right
                  anchors.verticalCenter: parent.verticalCenter
                  anchors.margins: Style.space(8)
                  spacing: Style.space(5)

                  Item {
                    width: parent.width
                    implicitHeight: npuNameTxt.implicitHeight

                    PlainText {
                      id: npuNameTxt
                      anchors.left: parent.left
                      anchors.right: npuValTxt.left
                      anchors.rightMargin: Style.space(6)
                      text: "󰧑 " + (npuOverviewCard.npu ? npuOverviewCard.npu.name : "NPU")
                      color: root.foreground
                      font.family: root.fontFamily
                      font.pixelSize: Style.font.caption
                      font.bold: true
                      elide: Text.ElideRight
                    }

                    PlainText {
                      id: npuValTxt
                      anchors.right: parent.right
                      text: {
                        var n = npuOverviewCard.npu
                        if (!n) return "—"
                        if (Model.isNum(n.usage)) return Model.formatPct(n.usage, Commons.I18n.formatNumber)
                        if (Model.isNum(n.temp)) return Model.formatTemp(n.temp, Commons.I18n.formatNumber)
                        return "—"
                      }
                      color: {
                        var n = npuOverviewCard.npu
                        if (!n) return root.foreground
                        if (Model.isNum(n.usage)) return root.pctColor(n.usage)
                        return root.tempColor(n.temp)
                      }
                      font.family: root.fontFamily
                      font.pixelSize: Style.font.caption
                      font.bold: true
                    }
                  }

                  MetricBar {
                    visible: npuOverviewCard.npu !== null && Model.isNum(npuOverviewCard.npu.usage)
                    width: parent.width
                    barHeight: Style.space(5)
                    value: (npuOverviewCard.npu && Model.isNum(npuOverviewCard.npu.usage)) ? npuOverviewCard.npu.usage : 0
                    foreground: root.foreground
                    accentColor: Commons.Color.accent
                  }

                  PlainText {
                    width: parent.width
                    color: root.dim
                    font.family: root.fontFamily
                    font.pixelSize: Style.font.caption
                    elide: Text.ElideRight
                    text: {
                      var n = npuOverviewCard.npu
                      if (!n) return ""
                      var bits = []
                      if (Model.isNum(n.usage) && Model.isNum(n.temp)) bits.push(Model.formatTemp(n.temp, Commons.I18n.formatNumber))
                      if (Model.isNum(n.power)) bits.push(Model.formatWatts(n.power, Commons.I18n.formatNumber))
                      if (Model.isNum(n.memUsed) && Model.isNum(n.memTotal)) {
                        bits.push(Model.formatMiB(n.memUsed, Commons.I18n.formatNumber) + "/" + Model.formatMiB(n.memTotal, Commons.I18n.formatNumber))
                      }
                      if (bits.length === 0 && !Model.isNum(n.usage)) {
                        return strings.t("label.npuSensorOnly")
                      }
                      return bits.join(" · ")
                    }
                  }
                }
              }
            }

            // ---- Power & 24h Energy ----
            PanelSeparator {
              visible: root.snapshot !== null && (Model.isNum(root.snapshot.power.watts) || root.summaryData !== null)
              foreground: root.foreground
            }

            Column {
              visible: root.snapshot !== null && (Model.isNum(root.snapshot.power.watts) || root.summaryData !== null)
              width: parent.width
              spacing: Style.space(6)

              Item {
                width: parent.width
                implicitHeight: Math.max(pwrHdr.implicitHeight, pwrStateTxt.implicitHeight)

                PanelSectionHeader {
                  id: pwrHdr
                  text: strings.t("section.power")
                  foreground: root.foreground
                  fontFamily: root.fontFamily
                  anchors.left: parent.left
                  anchors.verticalCenter: parent.verticalCenter
                }

                PlainText {
                  id: pwrStateTxt
                  anchors.right: parent.right
                  anchors.verticalCenter: parent.verticalCenter
                  color: (root.snapshot && root.snapshot.power.charging) ? Commons.Color.accent : root.dim
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.caption
                  font.bold: !!(root.snapshot && root.snapshot.power.charging)
                  text: {
                    if (!root.snapshot) return ""
                    var p = root.snapshot.power
                    var bits = []
                    if (Model.isNum(p.watts)) {
                      bits.push((p.charging ? "󰚥 " : "󱐋 ") + Model.formatPowerSigned(p.watts, p.charging, Commons.I18n.formatNumber))
                    }
                    if (Model.isNum(p.battW)) {
                      bits.push(p.charging ? strings.t("label.charging") : strings.t("label.discharging"))
                    } else if (p.onAc === true) {
                      bits.push(strings.t("label.onAc"))
                    }
                    if (Model.isNum(p.battMin) && p.battMin > 0 && p.onAc === false) {
                      bits.push(Model.formatMinutes(p.battMin, Commons.I18n.formatNumber) + " " + strings.t("label.remaining"))
                    }
                    return bits.join(" · ")
                  }
                }
              }

              Sparkline {
                visible: root.snapshot !== null && root.snapshot.power.history.length >= 2
                width: parent.width
                implicitHeight: Style.space(32)
                points: root.snapshot ? root.snapshot.power.history : []
                autoScale: true
                minVal: 0
                unit: "W"
                decimals: 1
                foreground: root.foreground
                lineColor: (root.snapshot && root.snapshot.power.charging) ? Commons.Color.accent : Commons.Color.warning
                fontFamily: root.fontFamily
              }

              PlainText {
                visible: root.summaryData !== null && (Model.isNum(root.summaryData.avgW) || Model.isNum(root.summaryData.kwh))
                width: parent.width
                color: root.dim
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
                elide: Text.ElideRight
                text: {
                  var s = root.summaryData
                  if (!s) return ""
                  var bits = []
                  if (Model.isNum(s.avgW)) bits.push(strings.t("label.avg24h") + " " + Model.formatWatts(s.avgW, Commons.I18n.formatNumber))
                  if (Model.isNum(s.kwh)) {
                    var en = Commons.I18n.formatNumber(s.kwh, s.kwh < 0.1 ? 3 : 2) + " kWh"
                    if (Model.isNum(s.cost)) en += " (" + s.currency + Commons.I18n.formatNumber(s.cost, 2) + ")"
                    bits.push(en)
                  }
                  if (Model.isNum(s.idleW)) bits.push(strings.t("label.idleEst") + " " + Model.formatWatts(s.idleW, Commons.I18n.formatNumber))
                  return bits.join(" · ")
                }
              }
            }

            // ---- Disk & Network Dual-Channel Graphs ----
            PanelSeparator { foreground: root.foreground }

            Row {
              width: parent.width
              spacing: Style.space(10)

              // Disk R/W
              Column {
                width: (parent.width - parent.spacing) / 2
                spacing: Style.space(4)

                Item {
                  width: parent.width
                  implicitHeight: dskOvHdr.implicitHeight

                  PlainText {
                    id: dskOvHdr
                    anchors.left: parent.left
                    text: {
                      var base = "󰋊 " + strings.t("label.diskRead") + "/" + strings.t("label.diskWrite")
                      if (root.snapshot && Model.isNum(root.snapshot.maxDiskAwait) && root.snapshot.maxDiskAwait > 0) {
                        base += " · " + Commons.I18n.formatNumber(root.snapshot.maxDiskAwait, 1) + "ms"
                      }
                      return base
                    }
                    color: root.dim
                    font.family: root.fontFamily
                    font.pixelSize: Style.font.caption
                    font.bold: true
                  }
                }

                Sparkline {
                  visible: root.snapshot !== null && root.snapshot.diskReadHistory.length >= 2
                  width: parent.width
                  implicitHeight: Style.space(32)
                  points: root.snapshot ? root.snapshot.diskReadHistory : []
                  secondaryPoints: root.snapshot ? root.snapshot.diskWriteHistory : []
                  autoScale: true
                  minVal: 0
                  unit: "kibps"
                  primaryPrefix: "R "
                  secondaryPrefix: "W "
                  foreground: root.foreground
                  lineColor: Commons.Color.accent
                  secondaryColor: Commons.Color.warning
                  fontFamily: root.fontFamily
                }

                Row {
                  width: parent.width
                  spacing: Style.space(6)

                  PlainText {
                    color: Commons.Color.accent
                    font.family: root.fontFamily
                    font.pixelSize: Style.font.caption
                    font.bold: true
                    text: root.snapshot ? ("R " + Model.formatKiBps(root.snapshot.totalDiskR, Commons.I18n.formatNumber)) : "—"
                  }

                  PlainText {
                    color: Commons.Color.warning
                    font.family: root.fontFamily
                    font.pixelSize: Style.font.caption
                    font.bold: true
                    text: root.snapshot ? ("W " + Model.formatKiBps(root.snapshot.totalDiskW, Commons.I18n.formatNumber)) : ""
                  }
                }
              }

              // Network Down/Up
              Column {
                width: (parent.width - parent.spacing) / 2
                spacing: Style.space(4)

                Item {
                  width: parent.width
                  implicitHeight: netOvHdr.implicitHeight

                  PlainText {
                    id: netOvHdr
                    anchors.left: parent.left
                    anchors.right: parent.right
                    elide: Text.ElideRight
                    text: {
                      if (root.snapshot && Model.isNum(root.snapshot.wifi.rssi)) {
                        return "󰖩 " + strings.t("label.wifi") + " " + Commons.I18n.formatNumber(Math.round(root.snapshot.wifi.rssi)) + " dBm"
                      }
                      var t = "󰛳 " + strings.t("label.netRx") + "/" + strings.t("label.netTx")
                      if (root.snapshot && Model.isNum(root.snapshot.tcp.estab)) {
                        t += " · " + Commons.I18n.formatNumber(Math.round(root.snapshot.tcp.estab)) + " TCP"
                      }
                      return t
                    }
                    color: root.dim
                    font.family: root.fontFamily
                    font.pixelSize: Style.font.caption
                    font.bold: true
                  }
                }

                Sparkline {
                  visible: root.snapshot !== null && root.snapshot.netRxHistory.length >= 2
                  width: parent.width
                  implicitHeight: Style.space(32)
                  points: root.snapshot ? root.snapshot.netRxHistory : []
                  secondaryPoints: root.snapshot ? root.snapshot.netTxHistory : []
                  autoScale: true
                  minVal: 0
                  unit: "kibps"
                  primaryPrefix: "▼ "
                  secondaryPrefix: "▲ "
                  foreground: root.foreground
                  lineColor: Commons.Color.accent
                  secondaryColor: Commons.Color.warning
                  fontFamily: root.fontFamily
                }

                Row {
                  width: parent.width
                  spacing: Style.space(6)

                  PlainText {
                    color: Commons.Color.accent
                    font.family: root.fontFamily
                    font.pixelSize: Style.font.caption
                    font.bold: true
                    text: root.snapshot ? ("▼ " + Model.formatKiBps(root.snapshot.totalRx, Commons.I18n.formatNumber)) : "—"
                  }

                  PlainText {
                    color: Commons.Color.warning
                    font.family: root.fontFamily
                    font.pixelSize: Style.font.caption
                    font.bold: true
                    text: root.snapshot ? ("▲ " + Model.formatKiBps(root.snapshot.totalTx, Commons.I18n.formatNumber)) : ""
                  }
                }
              }
            }
          }

          // =================================================================
          // TAB 2: TOP PROCESSES (CPU / RAM / Disk / GPU + VRAM)
          // =================================================================
          Column {
            visible: !root.settingsOpen && root.snapshot !== null && root.activeTab === "processes"
            width: parent.width
            spacing: Style.space(8)

            Item {
              width: parent.width
              implicitHeight: Math.max(procHdr.implicitHeight, procSortGroup.implicitHeight)

              PanelSectionHeader {
                id: procHdr
                text: strings.t("section.processes")
                foreground: root.foreground
                fontFamily: root.fontFamily
                anchors.left: parent.left
                anchors.verticalCenter: parent.verticalCenter
              }

              ButtonGroup {
                id: procSortGroup
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                focusable: false
                foreground: root.foreground
                fontFamily: root.fontFamily
                fontSize: Style.font.caption
                spacing: Style.space(3)
                value: root.topSort
                options: [
                  { value: "cpu", label: strings.t("sort.cpu") },
                  { value: "mem", label: strings.t("sort.mem") },
                  { value: "disk", label: strings.t("sort.disk") },
                  { value: "gpu", label: strings.t("sort.gpu") }
                ]
                onChanged: function(v) { root.setTopSort(v) }
              }
            }

            PlainText {
              visible: !root.topData || root.topData.procs.length === 0
              width: parent.width
              text: strings.t("label.noProcesses")
              color: root.dim
              font.family: root.fontFamily
              font.pixelSize: Style.font.bodySmall
            }

            Repeater {
              model: root.topData ? root.topData.procs : []

              BorderSurface {
                required property var modelData
                width: parent.width
                implicitHeight: procRowCol.implicitHeight + Style.space(10)
                color: root.subtleBg
                borderSpec: Border.controlSpec("normal", root.foreground, Commons.Color.accent)
                radius: Style.cornerRadius

                Column {
                  id: procRowCol
                  anchors.left: parent.left
                  anchors.right: parent.right
                  anchors.verticalCenter: parent.verticalCenter
                  anchors.margins: Style.space(6)
                  spacing: Style.space(4)

                  Item {
                    width: parent.width
                    implicitHeight: Math.max(pName.implicitHeight, pMetrics.implicitHeight)

                    PlainText {
                      id: pName
                      anchors.left: parent.left
                      anchors.right: pMetrics.left
                      anchors.rightMargin: Style.space(8)
                      text: modelData.name + "  " + (modelData.pid > 0 ? ("#" + modelData.pid) : "")
                      color: root.foreground
                      font.family: root.fontFamily
                      font.pixelSize: Style.font.caption
                      font.bold: true
                      elide: Text.ElideRight
                    }

                    PlainText {
                      id: pMetrics
                      anchors.right: parent.right
                      color: root.foreground
                      font.family: root.fontFamily
                      font.pixelSize: Style.font.caption
                      text: {
                        var bits = []
                        if (Model.isNum(modelData.cpu)) bits.push("CPU " + Model.formatPct(modelData.cpu, Commons.I18n.formatNumber))
                        if (Model.isNum(modelData.mem) && modelData.mem > 0) bits.push(Model.formatBytes(modelData.mem, Commons.I18n.formatNumber))
                        if (modelData.diskTotal > 0 && root.topSort === "disk") {
                          bits.push("I/O " + Model.formatBytes(modelData.diskTotal, Commons.I18n.formatNumber))
                        }
                        if (Model.isNum(modelData.gpu) && (modelData.gpu > 0 || root.topSort === "gpu")) {
                          var gs = "󰢮 " + Model.formatPct(modelData.gpu, Commons.I18n.formatNumber)
                          if (Model.isNum(modelData.gpuMem) && modelData.gpuMem > 0) {
                            gs += " " + Model.formatBytes(modelData.gpuMem, Commons.I18n.formatNumber)
                          }
                          bits.push(gs)
                        } else if (Model.isNum(modelData.gpuMem) && modelData.gpuMem > 0) {
                          bits.push("󰢮 " + Model.formatBytes(modelData.gpuMem, Commons.I18n.formatNumber))
                        }
                        return bits.join(" · ")
                      }
                    }
                  }

                  MetricBar {
                    width: parent.width
                    barHeight: Style.space(3)
                    value: modelData.barPct
                    useSemanticColor: root.topSort === "cpu" || root.topSort === "gpu"
                    foreground: root.foreground
                    accentColor: Commons.Color.accent
                  }
                }
              }
            }
          }

          // =================================================================
          // TAB 3: SENSORS (Full iStat-style grouped live hardware sensors)
          // =================================================================
          Column {
            id: sensorsTab
            visible: !root.settingsOpen && root.activeTab === "sensors"
            width: parent.width
            spacing: Style.space(8)

            readonly property var filteredGroups: Model.filterSensorGroups(root.sensorsData, root.sensorGroup, root.sensorQuery)

            PlainText {
              visible: root.isRemote
              width: parent.width
              text: strings.t("sensors.localOnlyHint")
              color: Commons.Color.warning
              font.family: root.fontFamily
              font.pixelSize: Style.font.caption
              wrapMode: Text.WordWrap
            }

            // Live search filter
            Row {
              width: parent.width
              spacing: Style.space(6)

              TextField {
                id: sensorFilterInput
                width: parent.width - (clearFilterBtn.visible ? clearFilterBtn.implicitWidth + parent.spacing : 0)
                placeholderText: strings.t("sensors.filterPlaceholder")
                foreground: root.foreground
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
                verticalPadding: Style.space(4)
                onTextChanged: root.sensorQuery = text
                Keys.onEscapePressed: {
                  text = ""
                  root.sensorQuery = ""
                  keyCatcher.forceActiveFocus()
                }
              }

              Button {
                id: clearFilterBtn
                visible: root.sensorQuery !== ""
                iconText: "󰅖"
                bordered: true
                foreground: root.foreground
                fontFamily: root.fontFamily
                onClicked: {
                  sensorFilterInput.text = ""
                  root.sensorQuery = ""
                }
              }
            }

            // Group category filter chips
            Flow {
              visible: root.sensorsData !== null && root.sensorsData.groups.length > 0
              width: parent.width
              spacing: Style.space(4)

              Button {
                text: strings.t("sensors.all") + (root.sensorsData ? (" (" + Commons.I18n.formatNumber(root.sensorsData.total) + ")") : "")
                selected: root.sensorGroup === "all"
                bordered: true
                horizontalPadding: Style.space(6)
                verticalPadding: Style.space(2)
                foreground: root.foreground
                fontFamily: root.fontFamily
                fontSize: Style.font.caption
                onClicked: root.sensorGroup = "all"
              }

              Repeater {
                model: root.sensorsData ? root.sensorsData.groups : []

                Button {
                  required property var modelData
                  text: modelData.title + " (" + Commons.I18n.formatNumber(modelData.count) + ")"
                  selected: root.sensorGroup === modelData.id
                  bordered: true
                  horizontalPadding: Style.space(6)
                  verticalPadding: Style.space(2)
                  foreground: root.foreground
                  fontFamily: root.fontFamily
                  fontSize: Style.font.caption
                  onClicked: root.sensorGroup = modelData.id
                }
              }
            }

            PlainText {
              visible: root.sensorsData === null
              width: parent.width
              text: strings.t("sensors.loading")
              color: root.dim
              font.family: root.fontFamily
              font.pixelSize: Style.font.bodySmall
            }

            PlainText {
              visible: root.sensorsData !== null && sensorsTab.filteredGroups.length === 0
              width: parent.width
              text: strings.t("sensors.empty")
              color: root.dim
              font.family: root.fontFamily
              font.pixelSize: Style.font.bodySmall
            }

            // Grouped Sensor Cards
            Repeater {
              model: sensorsTab.filteredGroups

              BorderSurface {
                required property var modelData
                width: parent.width
                implicitHeight: grpCol.implicitHeight + Style.space(14)
                color: root.subtleBg
                borderSpec: Border.controlSpec("normal", root.foreground, Commons.Color.accent)
                radius: Style.cornerRadius

                Column {
                  id: grpCol
                  anchors.left: parent.left
                  anchors.right: parent.right
                  anchors.verticalCenter: parent.verticalCenter
                  anchors.margins: Style.space(7)
                  spacing: Style.space(5)

                  Item {
                    width: parent.width
                    implicitHeight: grpTitle.implicitHeight

                    PanelSectionHeader {
                      id: grpTitle
                      anchors.left: parent.left
                      text: modelData.title.toUpperCase()
                      foreground: root.foreground
                      fontFamily: root.fontFamily
                    }

                    PlainText {
                      visible: Model.isNum(modelData.maxTemp)
                      anchors.right: parent.right
                      anchors.verticalCenter: parent.verticalCenter
                      color: root.tempColor(modelData.maxTemp)
                      font.family: root.fontFamily
                      font.pixelSize: Style.font.caption
                      font.bold: true
                      text: "max " + Model.formatTemp(modelData.maxTemp, Commons.I18n.formatNumber)
                    }
                  }

                  Grid {
                    id: sensorReadingsGrid
                    width: parent.width
                    columns: 2
                    columnSpacing: Style.space(12)
                    rowSpacing: Style.space(3)
                    readonly property real cellW: (width - columnSpacing) / 2

                    Repeater {
                      model: modelData.readings

                      Item {
                        required property var modelData
                        width: sensorReadingsGrid.cellW
                        implicitHeight: Math.max(srLbl.implicitHeight, srVal.implicitHeight)

                        PlainText {
                          id: srLbl
                          anchors.left: parent.left
                          anchors.right: srVal.left
                          anchors.rightMargin: Style.space(6)
                          text: modelData.label
                          color: root.dim
                          font.family: root.fontFamily
                          font.pixelSize: Style.font.caption
                          elide: Text.ElideRight
                        }

                        PlainText {
                          id: srVal
                          anchors.right: parent.right
                          text: Model.formatSensorValue(modelData, Commons.I18n.formatNumber)
                          color: {
                            if (modelData.unit === "C" && Model.isNum(modelData.num)) return root.tempColor(modelData.num)
                            if (modelData.unit === "%" && Model.isNum(modelData.num)) return root.pctColor(modelData.num)
                            if (modelData.unit === "W" && Model.isNum(modelData.num) && modelData.num > 0.2) return Commons.Color.accent
                            return root.foreground
                          }
                          font.family: root.fontFamily
                          font.pixelSize: Style.font.caption
                          font.bold: true
                        }
                      }
                    }
                  }
                }
              }
            }
          }

          // =================================================================
          // TAB 4: SILICON (Cores, GPUs, NPU, Thermals & Fans)
          // =================================================================
          Column {
            visible: !root.settingsOpen && root.snapshot !== null && root.activeTab === "silicon"
            width: parent.width
            spacing: Style.space(12)

            Column {
              visible: root.snapshot !== null && root.snapshot.cpu.cores.length > 0
              width: parent.width
              spacing: Style.space(6)

              Item {
                width: parent.width
                implicitHeight: coresHdr.implicitHeight

                PanelSectionHeader {
                  id: coresHdr
                  text: strings.t("section.cores")
                  foreground: root.foreground
                  fontFamily: root.fontFamily
                  anchors.left: parent.left
                }

                PlainText {
                  anchors.right: parent.right
                  anchors.verticalCenter: parent.verticalCenter
                  color: root.dim
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.caption
                  text: {
                    if (!root.activeStatus || !root.activeStatus.info) return ""
                    var i = root.activeStatus.info
                    var parts = []
                    if (i.coresE > 0) parts.push(Commons.I18n.formatNumber(i.coresE) + "E")
                    var pCount = i.coresP > 0 ? i.coresP : (i.coresE > 0 ? Math.max(0, i.cores - i.coresE - i.coresS) : 0)
                    if (pCount > 0) parts.push(Commons.I18n.formatNumber(pCount) + "P")
                    if (i.coresS > 0) parts.push(Commons.I18n.formatNumber(i.coresS) + "S")
                    return parts.join(" + ")
                  }
                }
              }

              Grid {
                id: coreGrid
                width: parent.width
                columns: (root.snapshot && root.snapshot.cpu.cores.length > 12) ? 3 : 2
                columnSpacing: Style.space(6)
                rowSpacing: Style.space(5)
                readonly property real cellW: (width - columnSpacing * (columns - 1)) / columns

                Repeater {
                  model: root.snapshot ? root.snapshot.cpu.cores : []

                  BorderSurface {
                    required property var modelData
                    width: coreGrid.cellW
                    implicitHeight: coreCellCol.implicitHeight + Style.space(10)
                    color: root.subtleBg
                    borderSpec: Border.controlSpec("normal", root.foreground, Commons.Color.accent)
                    radius: Style.cornerRadius

                    Column {
                      id: coreCellCol
                      anchors.left: parent.left
                      anchors.right: parent.right
                      anchors.verticalCenter: parent.verticalCenter
                      anchors.margins: Style.space(5)
                      spacing: Style.space(3)

                      Item {
                        width: parent.width
                        implicitHeight: coreLbl.implicitHeight

                        PlainText {
                          id: coreLbl
                          anchors.left: parent.left
                          text: (modelData.tier !== "" ? modelData.tier : "C") + Commons.I18n.formatNumber(modelData.index)
                          color: modelData.tier === "E" ? root.dim
                            : (modelData.tier === "S" ? Commons.Color.warning : root.foreground)
                          font.family: root.fontFamily
                          font.pixelSize: Style.font.caption
                          font.bold: true
                        }

                        PlainText {
                          anchors.right: parent.right
                          color: root.pctColor(modelData.usage)
                          font.family: root.fontFamily
                          font.pixelSize: Style.font.caption
                          text: Model.formatPct(modelData.usage, Commons.I18n.formatNumber)
                            + (Model.isNum(modelData.temp) ? (" " + Model.formatTemp(modelData.temp, Commons.I18n.formatNumber)) : "")
                        }
                      }

                      MetricBar {
                        width: parent.width
                        barHeight: Style.space(4)
                        value: Model.isNum(modelData.usage) ? modelData.usage : 0
                        foreground: root.foreground
                        accentColor: Commons.Color.accent
                      }
                    }
                  }
                }
              }
            }

            // GPUs Detailed
            PanelSeparator {
              visible: root.snapshot !== null && root.snapshot.gpus.length > 0
              foreground: root.foreground
            }

            Column {
              visible: root.snapshot !== null && root.snapshot.gpus.length > 0
              width: parent.width
              spacing: Style.space(8)

              PanelSectionHeader {
                text: strings.t("section.gpu")
                foreground: root.foreground
                fontFamily: root.fontFamily
              }

              Repeater {
                model: root.snapshot ? root.snapshot.gpus : []

                BorderSurface {
                  required property var modelData
                  width: parent.width
                  implicitHeight: gpuDetCol.implicitHeight + Style.space(16)
                  color: root.subtleBg
                  borderSpec: Border.controlSpec("normal", root.foreground, Commons.Color.accent)
                  radius: Style.cornerRadius

                  Column {
                    id: gpuDetCol
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    anchors.margins: Style.space(8)
                    spacing: Style.space(6)

                    Item {
                      width: parent.width
                      implicitHeight: gpuDetName.implicitHeight

                      PlainText {
                        id: gpuDetName
                        anchors.left: parent.left
                        anchors.right: gpuDetPct.left
                        anchors.rightMargin: Style.space(6)
                        text: modelData.name
                        color: root.foreground
                        font.family: root.fontFamily
                        font.pixelSize: Style.font.bodySmall
                        font.bold: true
                        elide: Text.ElideRight
                      }

                      PlainText {
                        id: gpuDetPct
                        anchors.right: parent.right
                        text: Model.formatPct(modelData.usage, Commons.I18n.formatNumber)
                        color: root.pctColor(modelData.usage)
                        font.family: root.fontFamily
                        font.pixelSize: Style.font.bodySmall
                        font.bold: true
                      }
                    }

                    Sparkline {
                      visible: modelData.history && modelData.history.length >= 2
                      width: parent.width
                      implicitHeight: Style.space(32)
                      points: modelData.history || []
                      minVal: 0
                      maxVal: 100
                      unit: "%"
                      foreground: root.foreground
                      lineColor: Commons.Color.accent
                      fontFamily: root.fontFamily
                    }

                    PlainText {
                      width: parent.width
                      color: root.dim
                      font.family: root.fontFamily
                      font.pixelSize: Style.font.caption
                      text: {
                        var bits = []
                        if (Model.isNum(modelData.temp)) bits.push(strings.t("label.temp") + " " + Model.formatTemp(modelData.temp, Commons.I18n.formatNumber))
                        if (Model.isNum(modelData.clockMhz)) bits.push(strings.t("label.clock") + " " + (modelData.clockMhz > 0 ? Model.formatFreq(modelData.clockMhz, Commons.I18n.formatNumber) : "0 MHz"))
                        if (Model.isNum(modelData.power)) {
                          var pw = Model.formatWatts(modelData.power, Commons.I18n.formatNumber)
                          if (Model.isNum(modelData.powerLimit)) pw += " / " + Model.formatWatts(modelData.powerLimit, Commons.I18n.formatNumber)
                          bits.push(pw)
                        }
                        if (Model.isNum(modelData.fanPct)) bits.push("󰈐 " + Model.formatPct(modelData.fanPct, Commons.I18n.formatNumber))
                        return bits.join(" · ")
                      }
                    }

                    Column {
                      visible: Model.isNum(modelData.memUsed) && Model.isNum(modelData.memTotal) && modelData.memTotal > 0
                      width: parent.width
                      spacing: Style.space(3)

                      Item {
                        width: parent.width
                        implicitHeight: vramLbl.implicitHeight

                        PlainText {
                          id: vramLbl
                          anchors.left: parent.left
                          text: strings.t("label.vram")
                          color: root.dim
                          font.family: root.fontFamily
                          font.pixelSize: Style.font.caption
                        }

                        PlainText {
                          anchors.right: parent.right
                          color: root.foreground
                          font.family: root.fontFamily
                          font.pixelSize: Style.font.caption
                          text: Model.formatMiB(modelData.memUsed, Commons.I18n.formatNumber)
                            + " / " + Model.formatMiB(modelData.memTotal, Commons.I18n.formatNumber)
                        }
                      }

                      MetricBar {
                        width: parent.width
                        barHeight: Style.space(4)
                        value: modelData.memTotal > 0 ? (modelData.memUsed / modelData.memTotal) * 100 : 0
                        foreground: root.foreground
                        accentColor: Commons.Color.accent
                      }
                    }
                  }
                }
              }
            }

            // NPU Detailed
            PanelSeparator {
              visible: root.snapshot !== null && root.snapshot.npu !== null
              foreground: root.foreground
            }

            Column {
              visible: root.snapshot !== null && root.snapshot.npu !== null
              width: parent.width
              spacing: Style.space(6)

              PanelSectionHeader {
                text: strings.t("section.npu")
                foreground: root.foreground
                fontFamily: root.fontFamily
              }

              BorderSurface {
                width: parent.width
                implicitHeight: npuDetCol.implicitHeight + Style.space(16)
                color: root.subtleBg
                borderSpec: Border.controlSpec("normal", root.foreground, Commons.Color.accent)
                radius: Style.cornerRadius

                Column {
                  id: npuDetCol
                  anchors.left: parent.left
                  anchors.right: parent.right
                  anchors.verticalCenter: parent.verticalCenter
                  anchors.margins: Style.space(8)
                  spacing: Style.space(5)

                  Item {
                    width: parent.width
                    implicitHeight: npuDetName.implicitHeight

                    PlainText {
                      id: npuDetName
                      anchors.left: parent.left
                      text: "󰧑 " + (root.snapshot && root.snapshot.npu ? root.snapshot.npu.name : "NPU")
                      color: root.foreground
                      font.family: root.fontFamily
                      font.pixelSize: Style.font.bodySmall
                      font.bold: true
                    }

                    PlainText {
                      anchors.right: parent.right
                      color: root.snapshot && root.snapshot.npu ? root.tempColor(root.snapshot.npu.temp) : root.foreground
                      font.family: root.fontFamily
                      font.pixelSize: Style.font.bodySmall
                      font.bold: true
                      text: {
                        var n = root.snapshot ? root.snapshot.npu : null
                        if (!n) return ""
                        var bits = []
                        if (Model.isNum(n.usage)) bits.push(Model.formatPct(n.usage, Commons.I18n.formatNumber))
                        if (Model.isNum(n.temp)) bits.push(Model.formatTemp(n.temp, Commons.I18n.formatNumber))
                        return bits.join(" · ")
                      }
                    }
                  }

                  Sparkline {
                    visible: root.snapshot && root.snapshot.npu && root.snapshot.npu.history && root.snapshot.npu.history.length >= 2
                    width: parent.width
                    implicitHeight: Style.space(32)
                    points: (root.snapshot && root.snapshot.npu && root.snapshot.npu.history) ? root.snapshot.npu.history : []
                    minVal: 0
                    maxVal: 100
                    unit: "%"
                    foreground: root.foreground
                    lineColor: Commons.Color.accent
                    fontFamily: root.fontFamily
                  }

                  MetricBar {
                    visible: root.snapshot && root.snapshot.npu && Model.isNum(root.snapshot.npu.usage)
                    width: parent.width
                    barHeight: Style.space(5)
                    value: (root.snapshot && root.snapshot.npu && Model.isNum(root.snapshot.npu.usage)) ? root.snapshot.npu.usage : 0
                    foreground: root.foreground
                    accentColor: Commons.Color.accent
                  }

                  PlainText {
                    visible: root.snapshot && root.snapshot.npu && !Model.isNum(root.snapshot.npu.usage)
                    width: parent.width
                    text: strings.t("label.npuSensorOnly")
                    color: root.dim
                    font.family: root.fontFamily
                    font.pixelSize: Style.font.caption
                    wrapMode: Text.WordWrap
                  }
                }
              }
            }

            // Thermals & Fans
            PanelSeparator {
              visible: root.snapshot !== null && (root.snapshot.thermals.length > 0 || root.snapshot.fans.length > 0)
              foreground: root.foreground
            }

            Column {
              visible: root.snapshot !== null && (root.snapshot.thermals.length > 0 || root.snapshot.fans.length > 0)
              width: parent.width
              spacing: Style.space(6)

              PanelSectionHeader {
                text: strings.t("section.thermals")
                foreground: root.foreground
                fontFamily: root.fontFamily
              }

              Grid {
                id: thermalGrid
                width: parent.width
                columns: 2
                columnSpacing: Style.space(12)
                rowSpacing: Style.space(4)
                readonly property real cellW: (width - columnSpacing) / 2

                Repeater {
                  model: root.snapshot ? root.snapshot.thermals : []

                  Item {
                    required property var modelData
                    width: thermalGrid.cellW
                    implicitHeight: thLbl.implicitHeight

                    PlainText {
                      id: thLbl
                      anchors.left: parent.left
                      text: "󰔏 " + modelData.label
                      color: root.dim
                      font.family: root.fontFamily
                      font.pixelSize: Style.font.caption
                    }

                    PlainText {
                      anchors.right: parent.right
                      text: Model.formatTemp(modelData.temp, Commons.I18n.formatNumber)
                      color: root.tempColor(modelData.temp)
                      font.family: root.fontFamily
                      font.pixelSize: Style.font.caption
                      font.bold: true
                    }
                  }
                }

                Repeater {
                  model: root.snapshot ? root.snapshot.fans : []

                  Item {
                    required property var modelData
                    width: thermalGrid.cellW
                    implicitHeight: fanLbl.implicitHeight

                    PlainText {
                      id: fanLbl
                      anchors.left: parent.left
                      text: "󰈐 " + modelData.label
                      color: root.dim
                      font.family: root.fontFamily
                      font.pixelSize: Style.font.caption
                    }

                    PlainText {
                      anchors.right: parent.right
                      text: Commons.I18n.formatNumber(Math.round(modelData.rpm)) + " RPM"
                      color: root.foreground
                      font.family: root.fontFamily
                      font.pixelSize: Style.font.caption
                      font.bold: true
                    }
                  }
                }
              }
            }
          }

          // =================================================================
          // TAB 5: FLEET (All configured machines side-by-side)
          // =================================================================
          Column {
            visible: !root.settingsOpen && root.activeTab === "fleet"
            width: parent.width
            spacing: Style.space(8)

            // Summary + Sort Header
            Item {
              width: parent.width
              implicitHeight: Math.max(fleetSumCol.implicitHeight, fleetSortGroup.implicitHeight)

              Column {
                id: fleetSumCol
                anchors.left: parent.left
                anchors.verticalCenter: parent.verticalCenter
                spacing: Style.space(1)

                PanelSectionHeader {
                  text: root.fleetData
                    ? strings.t("fleet.online")
                        .arg(Commons.I18n.formatNumber(root.fleetData.onlineCount))
                        .arg(Commons.I18n.formatNumber(root.fleetData.totalCount))
                    : strings.t("tab.fleet")
                  foreground: root.foreground
                  fontFamily: root.fontFamily
                }

                PlainText {
                  visible: root.fleetData !== null && Model.isNum(root.fleetData.totalWatts)
                  color: Commons.Color.accent
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.caption
                  font.bold: true
                  text: root.fleetData && Model.isNum(root.fleetData.totalWatts)
                    ? ("󱐋 " + strings.t("fleet.totalPower").arg(Model.formatWatts(root.fleetData.totalWatts, Commons.I18n.formatNumber)))
                    : ""
                }
              }

              ButtonGroup {
                id: fleetSortGroup
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                focusable: false
                foreground: root.foreground
                fontFamily: root.fontFamily
                fontSize: Style.font.caption
                spacing: Style.space(3)
                value: root.fleetSort
                options: [
                  { value: "default", label: strings.t("fleet.sort.default") },
                  { value: "cpu", label: strings.t("fleet.sort.cpu") },
                  { value: "power", label: strings.t("fleet.sort.power") },
                  { value: "temp", label: strings.t("fleet.sort.temp") },
                  { value: "mem", label: strings.t("fleet.sort.mem") }
                ]
                onChanged: function(v) { root.setFleetSort(v) }
              }
            }

            PlainText {
              visible: root.fleetData === null
              width: parent.width
              text: strings.t("fleet.loading")
              color: root.dim
              font.family: root.fontFamily
              font.pixelSize: Style.font.bodySmall
            }

            Repeater {
              model: root.fleetData ? root.fleetData.hosts : []

              BorderSurface {
                id: fleetCard
                required property var modelData
                width: parent.width
                implicitHeight: fleetCardCol.implicitHeight + Style.space(14)
                readonly property bool isCurrent: (modelData.isLocal && !root.isRemote) || (!modelData.isLocal && root.selectedHost === modelData.key)
                color: fleetHover.hovered ? Style.hoverFillFor(root.foreground, Commons.Color.accent) : root.subtleBg
                borderSpec: Border.controlSpec(isCurrent ? "selected" : (fleetHover.hovered ? "hover-cursor" : "normal"), root.foreground, Commons.Color.accent)
                radius: Style.cornerRadius

                MouseArea {
                  anchors.fill: parent
                  cursorShape: Qt.PointingHandCursor
                  onClicked: root.inspectFleetHost(fleetCard.modelData.isLocal ? "" : fleetCard.modelData.key)
                }

                HoverHandler {
                  id: fleetHover
                }

                Column {
                  id: fleetCardCol
                  anchors.left: parent.left
                  anchors.right: parent.right
                  anchors.verticalCenter: parent.verticalCenter
                  anchors.margins: Style.space(7)
                  spacing: Style.space(5)

                  // Host header row
                  Item {
                    width: parent.width
                    implicitHeight: Math.max(flNameRow.implicitHeight, flRightRow.implicitHeight)

                    Row {
                      id: flNameRow
                      anchors.left: parent.left
                      anchors.right: flRightRow.left
                      anchors.rightMargin: Style.space(6)
                      anchors.verticalCenter: parent.verticalCenter
                      spacing: Style.space(6)

                      Rectangle {
                        width: Style.space(7)
                        height: Style.space(7)
                        radius: width / 2
                        anchors.verticalCenter: parent.verticalCenter
                        color: fleetCard.modelData.online ? Commons.Color.accent : Commons.Color.urgent
                      }

                      PlainText {
                        text: fleetCard.modelData.displayName
                          + (fleetCard.modelData.isLocal ? (" · " + strings.t("host.local")) : "")
                        color: root.foreground
                        font.family: root.fontFamily
                        font.pixelSize: Style.font.bodySmall
                        font.bold: true
                        elide: Text.ElideRight
                      }
                    }

                    Row {
                      id: flRightRow
                      anchors.right: parent.right
                      anchors.verticalCenter: parent.verticalCenter
                      spacing: Style.space(8)

                      PlainText {
                        visible: fleetCard.modelData.online && Model.isNum(fleetCard.modelData.hotTemp)
                        anchors.verticalCenter: parent.verticalCenter
                        text: Model.formatTemp(fleetCard.modelData.hotTemp, Commons.I18n.formatNumber)
                        color: root.tempColor(fleetCard.modelData.hotTemp)
                        font.family: root.fontFamily
                        font.pixelSize: Style.font.caption
                        font.bold: true
                      }

                      PlainText {
                        visible: fleetCard.modelData.online && Model.isNum(fleetCard.modelData.watts)
                        anchors.verticalCenter: parent.verticalCenter
                        text: Model.formatPowerSigned(fleetCard.modelData.watts, fleetCard.modelData.charging, Commons.I18n.formatNumber)
                        color: fleetCard.modelData.charging ? Commons.Color.accent : root.foreground
                        font.family: root.fontFamily
                        font.pixelSize: Style.font.caption
                        font.bold: true
                      }

                      PlainText {
                        visible: !fleetCard.modelData.online
                        anchors.verticalCenter: parent.verticalCenter
                        text: strings.t("fleet.offline")
                        color: Commons.Color.urgent
                        font.family: root.fontFamily
                        font.pixelSize: Style.font.caption
                        font.bold: true
                      }

                      PanelActionButton {
                        iconText: "󰆍"
                        size: Style.space(20)
                        fontSize: Style.font.caption
                        tooltipText: strings.t("action.openTui")
                        foreground: root.foreground
                        fontFamily: root.fontFamily
                        onClicked: root.launchTuiForHost(fleetCard.modelData.isLocal ? "" : fleetCard.modelData.key)
                      }
                    }
                  }

                  // CPU & RAM bars side-by-side
                  Row {
                    visible: fleetCard.modelData.online
                    width: parent.width
                    spacing: Style.space(10)
                    readonly property real halfW: (width - spacing) / 2

                    Column {
                      width: parent.halfW
                      spacing: Style.space(3)

                      Item {
                        width: parent.width
                        implicitHeight: flCpuLbl.implicitHeight

                        PlainText {
                          id: flCpuLbl
                          anchors.left: parent.left
                          text: strings.t("kpi.cpu")
                          color: root.dim
                          font.family: root.fontFamily
                          font.pixelSize: Style.font.caption
                        }

                        PlainText {
                          anchors.right: parent.right
                          text: Model.formatPct(fleetCard.modelData.cpu, Commons.I18n.formatNumber)
                          color: root.pctColor(fleetCard.modelData.cpu)
                          font.family: root.fontFamily
                          font.pixelSize: Style.font.caption
                          font.bold: true
                        }
                      }

                      MetricBar {
                        width: parent.width
                        barHeight: Style.space(4)
                        value: Model.isNum(fleetCard.modelData.cpu) ? fleetCard.modelData.cpu : 0
                        foreground: root.foreground
                        accentColor: Commons.Color.accent
                      }
                    }

                    Column {
                      width: parent.halfW
                      spacing: Style.space(3)

                      Item {
                        width: parent.width
                        implicitHeight: flMemLbl.implicitHeight

                        PlainText {
                          id: flMemLbl
                          anchors.left: parent.left
                          text: strings.t("kpi.memory")
                          color: root.dim
                          font.family: root.fontFamily
                          font.pixelSize: Style.font.caption
                        }

                        PlainText {
                          anchors.right: parent.right
                          text: Model.isNum(fleetCard.modelData.memUsed) && Model.isNum(fleetCard.modelData.memTotal)
                            ? (Model.formatMiB(fleetCard.modelData.memUsed, Commons.I18n.formatNumber)
                              + "/" + Model.formatMiB(fleetCard.modelData.memTotal, Commons.I18n.formatNumber))
                            : Model.formatPct(fleetCard.modelData.memPct, Commons.I18n.formatNumber)
                          color: root.pctColor(fleetCard.modelData.memPct)
                          font.family: root.fontFamily
                          font.pixelSize: Style.font.caption
                          font.bold: true
                        }
                      }

                      MetricBar {
                        width: parent.width
                        barHeight: Style.space(4)
                        value: Model.isNum(fleetCard.modelData.memPct) ? fleetCard.modelData.memPct : 0
                        foreground: root.foreground
                        accentColor: Commons.Color.accent
                      }
                    }
                  }

                  // Extra row: GPU / NPU / Battery / Net / Offline reason
                  PlainText {
                    visible: text !== ""
                    width: parent.width
                    color: fleetCard.modelData.online ? root.dim : Commons.Color.urgent
                    font.family: root.fontFamily
                    font.pixelSize: Style.font.caption
                    elide: Text.ElideRight
                    text: {
                      var h = fleetCard.modelData
                      if (!h.online) return h.error
                      var bits = []
                      if (Model.isNum(h.gpuUsage)) {
                        var gs = "󰢮 " + Model.formatPct(h.gpuUsage, Commons.I18n.formatNumber)
                        if (Model.isNum(h.gpuTemp)) gs += " " + Model.formatTemp(h.gpuTemp, Commons.I18n.formatNumber)
                        bits.push(gs)
                      }
                      if (Model.isNum(h.npuUsage)) bits.push("󰧑 " + Model.formatPct(h.npuUsage, Commons.I18n.formatNumber))
                      if (Model.isNum(h.battPct)) bits.push("Batt " + Commons.I18n.formatNumber(Math.round(h.battPct)) + "%")
                      if (h.netRx > 0 || h.netTx > 0) {
                        bits.push("▼" + Model.formatKiBps(h.netRx, Commons.I18n.formatNumber) + " ▲" + Model.formatKiBps(h.netTx, Commons.I18n.formatNumber))
                      }
                      return bits.join(" · ")
                    }
                  }
                }
              }
            }

            PlainText {
              visible: root.fleetData !== null && root.fleetData.hosts.length > 0
              width: parent.width
              horizontalAlignment: Text.AlignHCenter
              text: strings.t("fleet.clickToInspect")
              color: root.dim
              font.family: root.fontFamily
              font.pixelSize: Style.font.caption
            }
          }

          // =================================================================
          // TAB 6: SYSTEM (Filesystems, Disks, Net, Ports, Marks, Daemon)
          // =================================================================
          Column {
            visible: !root.settingsOpen && root.snapshot !== null && root.activeTab === "system"
            width: parent.width
            spacing: Style.space(12)

            // Filesystems
            Column {
              visible: root.snapshot !== null && root.snapshot.filesystems.length > 0
              width: parent.width
              spacing: Style.space(8)

              PanelSectionHeader {
                text: strings.t("section.filesystems")
                foreground: root.foreground
                fontFamily: root.fontFamily
              }

              Repeater {
                model: root.snapshot ? root.snapshot.filesystems : []

                Column {
                  required property var modelData
                  width: parent.width
                  spacing: Style.space(3)

                  Item {
                    width: parent.width
                    implicitHeight: fsMnt.implicitHeight

                    PlainText {
                      id: fsMnt
                      anchors.left: parent.left
                      anchors.right: fsSize.left
                      anchors.rightMargin: Style.space(6)
                      text: modelData.mount + (modelData.devs !== "" ? (" (" + modelData.devs + ")") : "")
                      color: root.foreground
                      font.family: root.fontFamily
                      font.pixelSize: Style.font.caption
                      font.bold: true
                      elide: Text.ElideMiddle
                    }

                    PlainText {
                      id: fsSize
                      anchors.right: parent.right
                      color: root.dim
                      font.family: root.fontFamily
                      font.pixelSize: Style.font.caption
                      text: Model.formatMiB(modelData.usedMiB, Commons.I18n.formatNumber)
                        + " / " + Model.formatMiB(modelData.sizeMiB, Commons.I18n.formatNumber)
                        + " (" + Model.formatPct(modelData.pct, Commons.I18n.formatNumber) + ")"
                    }
                  }

                  MetricBar {
                    width: parent.width
                    barHeight: Style.space(5)
                    value: modelData.pct
                    warnAt: 85
                    urgentAt: 95
                    foreground: root.foreground
                    accentColor: Commons.Color.accent
                  }
                }
              }
            }

            // Block Devices & SMART
            PanelSeparator {
              visible: root.snapshot !== null && root.snapshot.disks.length > 0
              foreground: root.foreground
            }

            Column {
              visible: root.snapshot !== null && root.snapshot.disks.length > 0
              width: parent.width
              spacing: Style.space(6)

              Item {
                width: parent.width
                implicitHeight: Math.max(sysDskHdr.implicitHeight, sysDskLegend.implicitHeight)

                PanelSectionHeader {
                  id: sysDskHdr
                  text: strings.t("section.disks")
                  foreground: root.foreground
                  fontFamily: root.fontFamily
                  anchors.left: parent.left
                  anchors.verticalCenter: parent.verticalCenter
                }

                Row {
                  id: sysDskLegend
                  anchors.right: parent.right
                  anchors.verticalCenter: parent.verticalCenter
                  spacing: Style.space(8)

                  PlainText {
                    color: Commons.Color.accent
                    font.family: root.fontFamily
                    font.pixelSize: Style.font.caption
                    font.bold: true
                    text: root.snapshot ? ("R " + Model.formatKiBps(root.snapshot.totalDiskR, Commons.I18n.formatNumber)) : ""
                  }

                  PlainText {
                    color: Commons.Color.warning
                    font.family: root.fontFamily
                    font.pixelSize: Style.font.caption
                    font.bold: true
                    text: root.snapshot ? ("W " + Model.formatKiBps(root.snapshot.totalDiskW, Commons.I18n.formatNumber)) : ""
                  }
                }
              }

              Sparkline {
                visible: root.snapshot !== null && root.snapshot.diskReadHistory.length >= 2
                width: parent.width
                implicitHeight: Style.space(36)
                points: root.snapshot ? root.snapshot.diskReadHistory : []
                secondaryPoints: root.snapshot ? root.snapshot.diskWriteHistory : []
                autoScale: true
                minVal: 0
                unit: "kibps"
                primaryPrefix: "R "
                secondaryPrefix: "W "
                foreground: root.foreground
                lineColor: Commons.Color.accent
                secondaryColor: Commons.Color.warning
                fontFamily: root.fontFamily
              }

              Repeater {
                model: root.snapshot ? root.snapshot.disks : []

                BorderSurface {
                  required property var modelData
                  width: parent.width
                  implicitHeight: dskCol.implicitHeight + Style.space(12)
                  color: root.subtleBg
                  borderSpec: Border.controlSpec("normal", root.foreground, Commons.Color.accent)
                  radius: Style.cornerRadius

                  Column {
                    id: dskCol
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    anchors.margins: Style.space(6)
                    spacing: Style.space(3)

                    Item {
                      width: parent.width
                      implicitHeight: dskName.implicitHeight

                      PlainText {
                        id: dskName
                        anchors.left: parent.left
                        text: "󰋊 " + modelData.dev
                        color: root.foreground
                        font.family: root.fontFamily
                        font.pixelSize: Style.font.caption
                        font.bold: true
                      }

                      PlainText {
                        anchors.right: parent.right
                        color: (modelData.health !== null && modelData.health > 0)
                          ? Commons.Color.urgent : root.dim
                        font.family: root.fontFamily
                        font.pixelSize: Style.font.caption
                        text: {
                          var bits = []
                          bits.push("R " + Model.formatKiBps(modelData.readKib, Commons.I18n.formatNumber))
                          bits.push("W " + Model.formatKiBps(modelData.writeKib, Commons.I18n.formatNumber))
                          if (Model.isNum(modelData.utilPct)) bits.push(Model.formatPct(modelData.utilPct, Commons.I18n.formatNumber))
                          if (Model.isNum(modelData.awaitMs) && modelData.awaitMs > 0) {
                            bits.push(Commons.I18n.formatNumber(modelData.awaitMs, 1) + "ms")
                          }
                          return bits.join(" · ")
                        }
                      }
                    }

                    PlainText {
                      visible: modelData.health !== null || modelData.wear !== null || modelData.smartStatus !== "" || Model.isNum(modelData.rio)
                      width: parent.width
                      color: (modelData.health !== null && modelData.health > 0)
                        ? Commons.Color.urgent : root.dim
                      font.family: root.fontFamily
                      font.pixelSize: Style.font.caption
                      text: {
                        var bits = []
                        if (modelData.health !== null || modelData.smartStatus !== "") {
                          var ok = (modelData.health === 0) || (modelData.smartStatus === "ok")
                          bits.push("SMART " + (ok ? strings.t("label.healthOk") : strings.t("label.healthWarn")))
                        }
                        if (Model.isNum(modelData.wear)) bits.push(strings.t("label.wear") + " " + Model.formatPct(modelData.wear, Commons.I18n.formatNumber))
                        if (Model.isNum(modelData.spare)) bits.push(strings.t("label.spare") + " " + Model.formatPct(modelData.spare, Commons.I18n.formatNumber))
                        if (Model.isNum(modelData.err) && modelData.err > 0) bits.push("Err " + Commons.I18n.formatNumber(modelData.err))
                        if (Model.isNum(modelData.rio) || Model.isNum(modelData.wio)) {
                          bits.push("IOPS " + Commons.I18n.formatNumber(Math.round((modelData.rio || 0) + (modelData.wio || 0))))
                        }
                        return bits.join(" · ")
                      }
                    }
                  }
                }
              }
            }

            // Network Interfaces & Wi-Fi & TCP
            PanelSeparator {
              visible: root.snapshot !== null && root.snapshot.interfaces.length > 0
              foreground: root.foreground
            }

            Column {
              visible: root.snapshot !== null && root.snapshot.interfaces.length > 0
              width: parent.width
              spacing: Style.space(6)

              Item {
                width: parent.width
                implicitHeight: netHdr.implicitHeight

                PanelSectionHeader {
                  id: netHdr
                  text: strings.t("section.network")
                  foreground: root.foreground
                  fontFamily: root.fontFamily
                  anchors.left: parent.left
                }

                PlainText {
                  anchors.right: parent.right
                  anchors.verticalCenter: parent.verticalCenter
                  color: root.dim
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.caption
                  text: {
                    if (!root.snapshot) return ""
                    var bits = []
                    if (Model.isNum(root.snapshot.wifi.rssi)) {
                      var w = "󰖩 " + Commons.I18n.formatNumber(Math.round(root.snapshot.wifi.rssi)) + " dBm"
                      if (Model.isNum(root.snapshot.wifi.rate)) w += " " + Commons.I18n.formatNumber(Math.round(root.snapshot.wifi.rate)) + " Mb/s"
                      bits.push(w)
                    }
                    if (Model.isNum(root.snapshot.tcp.estab)) {
                      bits.push(strings.t("label.tcp") + " " + Commons.I18n.formatNumber(Math.round(root.snapshot.tcp.estab)))
                    }
                    return bits.join(" · ")
                  }
                }
              }

              Sparkline {
                visible: root.snapshot !== null && root.snapshot.netRxHistory.length >= 2
                width: parent.width
                implicitHeight: Style.space(36)
                points: root.snapshot ? root.snapshot.netRxHistory : []
                secondaryPoints: root.snapshot ? root.snapshot.netTxHistory : []
                autoScale: true
                minVal: 0
                unit: "kibps"
                primaryPrefix: "▼ "
                secondaryPrefix: "▲ "
                foreground: root.foreground
                lineColor: Commons.Color.accent
                secondaryColor: Commons.Color.warning
                fontFamily: root.fontFamily
              }

              Repeater {
                model: root.snapshot ? root.snapshot.interfaces : []

                Item {
                  required property var modelData
                  width: parent.width
                  implicitHeight: ifCol.implicitHeight

                  Column {
                    id: ifCol
                    anchors.left: parent.left
                    anchors.right: ifRates.left
                    anchors.rightMargin: Style.space(8)
                    spacing: Style.space(1)

                    PlainText {
                      width: parent.width
                      text: (modelData.kind === "wifi" ? "󰖩 " : "󰛳 ") + modelData.name
                        + (modelData.kind !== "" ? (" · " + modelData.kind) : "")
                      color: modelData.isVirtual ? root.dim : root.foreground
                      font.family: root.fontFamily
                      font.pixelSize: Style.font.caption
                      font.bold: !modelData.isVirtual
                      elide: Text.ElideRight
                    }

                    PlainText {
                      visible: modelData.addr !== "" || Model.isNum(modelData.rxTotMiB)
                      width: parent.width
                      color: root.dim
                      font.family: root.fontFamily
                      font.pixelSize: Style.font.caption
                      elide: Text.ElideRight
                      text: {
                        var bits = []
                        if (modelData.addr !== "") bits.push(modelData.addr)
                        if (Model.isNum(modelData.rxTotMiB) && Model.isNum(modelData.txTotMiB)) {
                          bits.push("Σ ▼" + Model.formatMiB(modelData.rxTotMiB, Commons.I18n.formatNumber)
                            + " ▲" + Model.formatMiB(modelData.txTotMiB, Commons.I18n.formatNumber))
                        }
                        return bits.join(" · ")
                      }
                    }
                  }

                  PlainText {
                    id: ifRates
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    color: root.foreground
                    font.family: root.fontFamily
                    font.pixelSize: Style.font.caption
                    text: "▼ " + Model.formatKiBps(modelData.rxKib, Commons.I18n.formatNumber)
                      + "  ▲ " + Model.formatKiBps(modelData.txKib, Commons.I18n.formatNumber)
                  }
                }
              }
            }

            // Listening Ports
            PanelSeparator {
              visible: root.portsData !== null
              foreground: root.foreground
            }

            Column {
              visible: root.portsData !== null
              width: parent.width
              spacing: Style.space(5)

              Item {
                width: parent.width
                implicitHeight: Math.max(portsHdr.implicitHeight, portsToggleBtn.implicitHeight)

                PanelSectionHeader {
                  id: portsHdr
                  text: strings.t("section.ports") + (root.portsData ? (" (" + Commons.I18n.formatNumber(root.portsData.unique) + ")") : "")
                  foreground: root.foreground
                  fontFamily: root.fontFamily
                  anchors.left: parent.left
                  anchors.verticalCenter: parent.verticalCenter
                }

                Button {
                  id: portsToggleBtn
                  visible: root.portsData !== null && root.portsData.sockets.length > 8
                  anchors.right: parent.right
                  anchors.verticalCenter: parent.verticalCenter
                  text: root.showAllPorts ? strings.t("label.showLessPorts") : strings.t("label.showAllPorts")
                  bordered: false
                  horizontalPadding: Style.space(6)
                  verticalPadding: Style.space(2)
                  foreground: root.foreground
                  fontFamily: root.fontFamily
                  fontSize: Style.font.caption
                  onClicked: root.showAllPorts = !root.showAllPorts
                }
              }

              PlainText {
                visible: root.portsData !== null && root.portsData.sockets.length === 0
                width: parent.width
                text: strings.t("label.noPorts")
                color: root.dim
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
              }

              Repeater {
                model: root.portsData
                  ? (root.showAllPorts ? root.portsData.sockets : root.portsData.sockets.slice(0, 8))
                  : []

                Item {
                  required property var modelData
                  width: parent.width
                  implicitHeight: portLeft.implicitHeight

                  PlainText {
                    id: portLeft
                    anchors.left: parent.left
                    anchors.right: portRight.left
                    anchors.rightMargin: Style.space(8)
                    text: "󰌗 " + modelData.proto + " :" + modelData.port + (modelData.addr !== "" ? (" (" + modelData.addr + ")") : "")
                    color: root.foreground
                    font.family: root.fontFamily
                    font.pixelSize: Style.font.caption
                    elide: Text.ElideRight
                  }

                  PlainText {
                    id: portRight
                    anchors.right: parent.right
                    color: modelData.named ? root.foreground : root.dim
                    font.family: root.fontFamily
                    font.pixelSize: Style.font.caption
                    font.bold: modelData.named
                    text: modelData.named
                      ? (modelData.name + (modelData.pid ? (" #" + modelData.pid) : ""))
                      : "system"
                  }
                }
              }
            }

            // Recent Events & Marks
            PanelSeparator {
              visible: root.marksData !== null
              foreground: root.foreground
            }

            Column {
              visible: root.marksData !== null
              width: parent.width
              spacing: Style.space(4)

              PanelSectionHeader {
                text: strings.t("section.marks")
                foreground: root.foreground
                fontFamily: root.fontFamily
              }

              PlainText {
                visible: root.marksData !== null && root.marksData.length === 0
                width: parent.width
                text: strings.t("label.noMarks")
                color: root.dim
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
              }

              Repeater {
                model: root.marksData ? root.marksData.slice(0, 6) : []

                Item {
                  required property var modelData
                  width: parent.width
                  implicitHeight: mkTxt.implicitHeight

                  PlainText {
                    id: mkTxt
                    anchors.left: parent.left
                    anchors.right: mkTime.left
                    anchors.rightMargin: Style.space(8)
                    text: "󰃃 [" + modelData.kind + "] " + (modelData.text !== "" ? modelData.text : modelData.kind)
                    color: modelData.kind === "mark" ? Commons.Color.accent : root.foreground
                    font.family: root.fontFamily
                    font.pixelSize: Style.font.caption
                    elide: Text.ElideRight
                  }

                  PlainText {
                    id: mkTime
                    anchors.right: parent.right
                    color: root.dim
                    font.family: root.fontFamily
                    font.pixelSize: Style.font.caption
                    text: Model.formatRelativeTime(modelData.t, root.snapshot ? root.snapshot.timestamp : 0, Commons.I18n.formatNumber)
                  }
                }
              }
            }

            // Bedside Daemon & Storage Info (Local)
            PanelSeparator {
              visible: root.activeStatus !== null
              foreground: root.foreground
            }

            Column {
              visible: root.activeStatus !== null
              width: parent.width
              spacing: Style.space(4)

              PanelSectionHeader {
                text: strings.t("section.daemon")
                foreground: root.foreground
                fontFamily: root.fontFamily
              }

              InfoLine {
                visible: root.activeStatus && root.activeStatus.info && root.activeStatus.info.board !== ""
                label: strings.t("label.board")
                value: root.activeStatus && root.activeStatus.info ? root.activeStatus.info.board : ""
              }

              InfoLine {
                label: strings.t("label.version")
                value: {
                  if (!root.activeStatus || !root.activeStatus.info) return "—"
                  var v = root.activeStatus.info.version || ""
                  if (root.activeStatus.info.build) v += " (" + root.activeStatus.info.build + ")"
                  return v || "—"
                }
              }

              InfoLine {
                visible: root.activeStatus && root.activeStatus.info && root.activeStatus.info.qcom !== ""
                label: strings.t("label.helpers")
                value: root.activeStatus && root.activeStatus.info ? ("qcom: " + root.activeStatus.info.qcom) : ""
              }

              InfoLine {
                visible: root.activeStatus && root.activeStatus.storage !== null
                label: strings.t("label.historyDb")
                value: {
                  if (!root.activeStatus || !root.activeStatus.storage) return "—"
                  var st = root.activeStatus.storage
                  var s = Model.formatBytes(st.bytes, Commons.I18n.formatNumber)
                  if (Model.isNum(st.limitBytes)) s += " / " + Model.formatBytes(st.limitBytes, Commons.I18n.formatNumber)
                  return s
                }
              }
            }
          }
        }
      }
    }
  }

  // ---- Inline Helper Components ----

  component KpiTile: BorderSurface {
    id: kpiCard
    property string label: ""
    property string value: "—"
    property string sub: ""
    property color valueColor: root.foreground

    implicitHeight: tileCol.implicitHeight + Style.space(12)
    color: root.subtleBg
    borderSpec: Border.controlSpec("normal", root.foreground, Commons.Color.accent)
    radius: Style.cornerRadius

    Column {
      id: tileCol
      anchors.left: parent.left
      anchors.right: parent.right
      anchors.verticalCenter: parent.verticalCenter
      anchors.margins: Style.space(6)
      spacing: Style.space(2)

      PlainText {
        width: parent.width
        text: kpiCard.label.toUpperCase()
        color: root.dim
        font.family: root.fontFamily
        font.pixelSize: Style.font.caption
        font.bold: true
        elide: Text.ElideRight
      }

      PlainText {
        width: parent.width
        text: kpiCard.value
        color: kpiCard.valueColor
        font.family: root.fontFamily
        font.pixelSize: Style.font.subtitle
        font.bold: true
        elide: Text.ElideRight
      }

      PlainText {
        visible: kpiCard.sub !== ""
        width: parent.width
        text: kpiCard.sub
        color: root.dim
        font.family: root.fontFamily
        font.pixelSize: Style.font.caption
        elide: Text.ElideRight
      }
    }
  }

  component TierMiniCard: Column {
    id: tierCard
    property string label: ""
    property real value: 0
    spacing: Style.space(3)

    Item {
      width: parent.width
      implicitHeight: tLbl.implicitHeight

      PlainText {
        id: tLbl
        anchors.left: parent.left
        text: tierCard.label
        color: root.dim
        font.family: root.fontFamily
        font.pixelSize: Style.font.caption
      }

      PlainText {
        anchors.right: parent.right
        text: Model.formatPct(tierCard.value, Commons.I18n.formatNumber)
        color: root.pctColor(tierCard.value)
        font.family: root.fontFamily
        font.pixelSize: Style.font.caption
        font.bold: true
      }
    }

    MetricBar {
      width: parent.width
      barHeight: Style.space(4)
      value: tierCard.value
      foreground: root.foreground
      accentColor: Commons.Color.accent
    }
  }

  component InfoLine: Item {
    id: infoRow
    property string label: ""
    property string value: ""
    width: parent.width
    implicitHeight: Math.max(ilLbl.implicitHeight, ilVal.implicitHeight)

    PlainText {
      id: ilLbl
      anchors.left: parent.left
      text: infoRow.label
      color: root.dim
      font.family: root.fontFamily
      font.pixelSize: Style.font.caption
    }

    PlainText {
      id: ilVal
      anchors.right: parent.right
      anchors.left: ilLbl.right
      anchors.leftMargin: Style.space(12)
      horizontalAlignment: Text.AlignRight
      text: infoRow.value
      color: root.foreground
      font.family: root.fontFamily
      font.pixelSize: Style.font.caption
      elide: Text.ElideMiddle
    }
  }
}
