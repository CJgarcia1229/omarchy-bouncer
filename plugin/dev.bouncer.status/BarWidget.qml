import QtQuick
import QtQuick.Controls
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "Model.js" as Model
import "."

// Bouncer status in the bar. Shares a single poller across all monitors via
// BouncerStore, shows running/queued counts and urgent states in the bar, and
// opens a themed popup with machine cards, active jobs, queue, and controls.
//
// Settings (the widget's entry in shell.json):
//   command          "bouncer"  the CLI to run (a name on PATH or an absolute path)
//   pollSeconds      15         refresh interval while all popups are closed (3-300)
//   openPollSeconds  5          refresh interval while any popup is open (2-300)
//   longWaitMinutes  10         a queued job waiting this long turns the widget urgent (0 = never)
BarWidget {
  id: root
  moduleName: "dev.bouncer.status"

  readonly property string command: {
    var c = String(setting("command", "bouncer"))
    return c.length > 0 && c.length <= 256 && c.indexOf("\n") < 0 ? c : "bouncer"
  }
  readonly property int pollSeconds: Math.max(3, Math.min(300, Number(setting("pollSeconds", 15)) || 15))
  readonly property int openPollSeconds: Math.max(2, Math.min(300, Number(setting("openPollSeconds", 5)) || 5))
  readonly property int longWaitSeconds: Math.max(0, Math.min(1440, Number(setting("longWaitMinutes", 10)) || 0)) * 60

  readonly property var view: BouncerStore.view
  readonly property bool fetched: BouncerStore.hasFetched
  property bool popupOpen: false
  property string holdTarget: ""
  property bool holdPauseRunning: true
  property string confirmActionKey: ""
  property string actionError: ""
  property int _storeClientId: 0

  readonly property string activeActionError: {
    if (actionError !== "") return actionError
    if (BouncerStore.actionTimedOut) return strings.t("popup.timedOut")
    return BouncerStore.actionError
  }
  readonly property bool up: view.up
  readonly property bool down: fetched && !up
  readonly property bool urgentState: up && (view.unreachCount > 0 || view.heldCount > 0 || view.pausedCount > 0 || view.longWait === true)

  // Every state differs by both glyph shape and color.
  readonly property string statusGlyph: !fetched ? "\u{F048B}"
    : !up ? "\u{F048F}"
    : view.unreachCount > 0 ? "\u{F048E}"
    : view.heldCount > 0 ? "\u{F033E}"
    : view.pausedCount > 0 ? "\u{F0297}"
    : view.longWait === true ? "\u{F0954}"
    : "\u{F048B}"

  // Idle shows only the clean normal-brightness server icon; active shows tight "3·2" or "3".
  readonly property string countLabel: !fetched || !up || vertical || (view.runningCount === 0 && view.queuedCount === 0)
    ? ""
    : Commons.I18n.formatNumber(view.runningCount) + (view.queuedCount > 0 ? "·" + Commons.I18n.formatNumber(view.queuedCount) : "")

  // For dev/look-popup.sh, which grabs the popup's surface.
  readonly property Item popupSurface: flick.parent ? flick.parent.parent : null

  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  Commons.Translations { id: strings; directory: Qt.resolvedUrl("i18n") }

  Component.onCompleted: {
    root._storeClientId = BouncerStore.register(root)
  }

  Component.onDestruction: {
    if (root._storeClientId > 0) BouncerStore.unregister(root._storeClientId)
  }

  function syncStore() {
    if (root._storeClientId > 0) BouncerStore.update(root._storeClientId, root)
  }

  onCommandChanged: syncStore()
  onPollSecondsChanged: syncStore()
  onOpenPollSecondsChanged: syncStore()
  onLongWaitSecondsChanged: syncStore()

  // The shape `omarchy-shell shell toggle dev.bouncer.status` expects, so a key
  // binding can summon the popup.
  readonly property bool opened: popupOpen
  function open() { popupOpen = true }
  function close() { popupOpen = false }

  function refresh() {
    BouncerStore.refresh(true)
  }

  function openDashboard() {
    if (root.down) return
    Quickshell.execDetached([root.command, "gui"])
  }

  function openHoldForm(machine) {
    if (!Model.safeMachineName(machine)) return
    root.holdPauseRunning = true
    root.confirmActionKey = ""
    confirmResetTimer.stop()
    root.holdTarget = machine
  }

  function hold(machine, reason, pauseRunning) {
    if (!Model.safeMachineName(machine)) return
    var shouldPause = pauseRunning === undefined ? root.holdPauseRunning : !!pauseRunning
    var text = String(reason || "").replace(/\s+/g, " ").trim()
    if (text === "") text = strings.t("popup.defaultReason")
    var argv = [root.command, "hold", machine]
    if (!shouldPause) argv.push("--no-pause")
    argv.push("--reason=" + text.substring(0, 200))
    runAction(argv)
    holdTarget = ""
  }

  function release(machine) {
    if (!Model.safeMachineName(machine)) return
    runAction([root.command, "release", machine])
  }

  function stopJob(id) {
    if (!Model.safeLeaseId(id)) return
    runAction([root.command, "cancel", id, "--stop"])
  }

  function cancelJob(id) {
    if (!Model.safeLeaseId(id)) return
    runAction([root.command, "cancel", id])
  }

  function triggerConfirmedAction(key, callback) {
    if (root.confirmActionKey === key) {
      root.confirmActionKey = ""
      confirmResetTimer.stop()
      callback()
    } else {
      root.confirmActionKey = key
      confirmResetTimer.restart()
    }
  }

  function runAction(argv) {
    root.actionError = ""
    BouncerStore.runAction(argv)
  }

  function dismissActionError() {
    root.actionError = ""
    BouncerStore.clearError()
  }

  function memText(gb) { return Commons.I18n.formatNumber(gb, 1) }

  function numText(value) {
    var rounded = Math.round(value * 10) / 10
    return Math.abs(rounded - Math.round(rounded)) < 0.05
      ? Commons.I18n.formatNumber(Math.round(rounded))
      : Commons.I18n.formatNumber(rounded, 1)
  }

  function duration(seconds) {
    var p = Model.durationParts(seconds)
    if (p.unit === "s") return strings.t("time.s").arg(Commons.I18n.formatNumber(p.a))
    if (p.unit === "m") return strings.t("time.m").arg(Commons.I18n.formatNumber(p.a))
    var mins = p.b < 10
      ? Commons.I18n.formatNumber(0) + Commons.I18n.formatNumber(p.b)
      : Commons.I18n.formatNumber(p.b)
    return strings.t("time.h").arg(Commons.I18n.formatNumber(p.a)).arg(mins)
  }

  function jobMemText(job) {
    if (job.measuredGb >= 0) return strings.t("popup.jobMem").arg(memText(job.measuredGb)).arg(memText(job.reservedGb))
    return strings.t("popup.jobMemReserved").arg(memText(job.reservedGb))
  }

  function laneSummaryParts() {
    var parts = []
    for (var i = 0; i < view.lanes.length; i++) {
      var l = view.lanes[i]
      parts.push(l.name + " " + numText(l.used) + "/" + numText(l.cap))
    }
    return parts
  }

  function headerSummaryText() {
    if (!fetched) return strings.t("popup.loading")
    if (!up) return strings.t("popup.offlineBadge")
    if (view.runningCount === 0 && view.queuedCount === 0) return strings.t("popup.idleBadge")
    if (view.runningCount > 0 && view.queuedCount > 0) {
      return strings.t("popup.summaryRunningQueued")
        .arg(Commons.I18n.formatNumber(view.runningCount))
        .arg(Commons.I18n.formatNumber(view.queuedCount))
    }
    if (view.runningCount > 0) {
      return strings.t("popup.summaryRunning").arg(Commons.I18n.formatNumber(view.runningCount))
    }
    return strings.t("popup.summaryQueued").arg(Commons.I18n.formatNumber(view.queuedCount))
  }

  function machineTip(m) {
    if (!m.reachable) return strings.t("tip.machineUnreachable").arg(m.name)
    var key = m.held ? "tip.machineHeld" : m.paused ? "tip.machinePaused" : "tip.machine"
    return strings.t(key).arg(m.name).arg(memText(m.memFreeGb)).arg(String(m.running)).arg(String(m.queued))
  }

  readonly property string tooltip: {
    if (!fetched) return strings.t("tip.loading")
    if (!up) return strings.t("tip.down")
    if (view.machines.length === 0) return strings.t("tip.empty")
    var lines = []
    for (var i = 0; i < view.machines.length; i++) lines.push(machineTip(view.machines[i]))
    if (view.lanesActive && view.lanes.length > 0) {
      lines.push(strings.t("tip.lanes").arg(laneSummaryParts().join(" · ")))
    }
    return lines.join("\n")
  }

  onPopupOpenChanged: {
    syncStore()
    if (!popupOpen) {
      holdTarget = ""
      confirmActionKey = ""
      confirmResetTimer.stop()
      dismissActionError()
    }
  }

  Timer {
    id: confirmResetTimer
    interval: 4000
    repeat: false
    onTriggered: root.confirmActionKey = ""
  }

  // Locked destructive button widths so Stop/Cancel <-> Confirm? causes 0px horizontal shift.
  TextMetrics {
    id: tmStop
    font.family: Style.font.family
    font.pixelSize: Math.max(10, Style.font.bodySmall - 1)
    font.bold: true
    text: strings.t("popup.stop")
  }
  TextMetrics {
    id: tmCancel
    font.family: Style.font.family
    font.pixelSize: Math.max(10, Style.font.bodySmall - 1)
    font.bold: true
    text: strings.t("popup.cancel")
  }
  TextMetrics {
    id: tmConfirm
    font.family: Style.font.family
    font.pixelSize: Math.max(10, Style.font.bodySmall - 1)
    font.bold: true
    text: strings.t("popup.confirm")
  }

  BarIconButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: root.statusGlyph
    labelText: root.countLabel
    slotSize: Style.bar.statusSlot
    active: root.urgentState
    dimmed: root.down
    tooltipText: root.tooltip
    onPressed: function(mouseButton) {
      if (mouseButton === Qt.RightButton) root.refresh()
      else if (mouseButton === Qt.MiddleButton) root.openDashboard()
      else root.popupOpen = !root.popupOpen
    }
  }

  PopupCard {
    id: popup
    anchorItem: root
    bar: root.bar
    owner: root
    open: root.popupOpen
    contentWidth: popup.fittedContentWidth(Style.space(432))
    contentHeight: popup.fittedContentHeight(column.implicitHeight)

    // Theme-aware WCAG AA contrast tokens for both dark and light Omarchy themes.
    readonly property color text: Commons.Color.popups.text
    readonly property bool isLight: {
      var bg = Commons.Color.popups.background
      if (bg && bg.r !== undefined) return (0.2126 * bg.r + 0.7152 * bg.g + 0.0722 * bg.b) > 0.45
      return (0.2126 * text.r + 0.7152 * text.g + 0.0722 * text.b) < 0.45
    }
    readonly property color dim: Commons.Util.alpha(text, isLight ? 0.86 : 0.72)
    readonly property color subtle: Commons.Util.alpha(text, isLight ? 0.68 : 0.54)
    readonly property color cardFill: Commons.Util.alpha(text, isLight ? 0.035 : 0.045)
    readonly property color cardHover: Commons.Util.alpha(text, isLight ? 0.065 : 0.075)
    readonly property color cardBorder: Commons.Util.alpha(text, isLight ? 0.16 : 0.12)
    readonly property color dividerColor: Commons.Util.alpha(text, isLight ? 0.12 : 0.10)
    readonly property color urgentText: isLight ? Qt.darker(Commons.Color.urgent, 1.2) : Commons.Color.urgent
    readonly property color urgentFill: Commons.Util.alpha(Commons.Color.urgent, isLight ? 0.06 : 0.08)
    readonly property color urgentBorder: Commons.Util.alpha(Commons.Color.urgent, isLight ? 0.48 : 0.45)
    readonly property color urgentChipFill: Commons.Util.alpha(Commons.Color.urgent, isLight ? 0.09 : 0.16)
    readonly property color accentFill: Commons.Util.alpha(Commons.Color.accent, isLight ? 0.10 : 0.16)
    readonly property color accentBorder: Commons.Util.alpha(Commons.Color.accent, isLight ? 0.42 : 0.36)
    readonly property color trackFill: Commons.Util.alpha(text, isLight ? 0.14 : 0.13)
    readonly property color mutedBar: Commons.Util.alpha(text, isLight ? 0.46 : 0.44)
    readonly property color badgeFill: Commons.Util.alpha(text, isLight ? 0.06 : 0.08)
    readonly property color btnFill: Commons.Util.alpha(text, isLight ? 0.08 : 0.09)
    readonly property color btnHover: Commons.Util.alpha(text, isLight ? 0.15 : 0.16)
    readonly property color btnPressed: Commons.Util.alpha(text, isLight ? 0.21 : 0.22)
    readonly property color btnBorder: Commons.Util.alpha(text, isLight ? 0.24 : 0.20)
    readonly property color btnHoverBorder: Commons.Util.alpha(text, isLight ? 0.36 : 0.32)

    readonly property real stopBtnWidth: Math.ceil(Math.max(tmStop.width, tmConfirm.width)) + Style.space(16)
    readonly property real cancelBtnWidth: Math.ceil(Math.max(tmCancel.width, tmConfirm.width)) + Style.space(16)

    component Label: Text {
      textFormat: Text.PlainText
      color: popup.text
      font.family: Style.font.family
      font.pixelSize: Style.font.body
      elide: Text.ElideRight
    }

    component SectionHeader: Row {
      id: secHdr
      property string title: ""
      property int count: -1
      property bool urgent: false
      property bool accented: false
      spacing: Style.space(6)
      topPadding: Style.space(2)

      Label {
        anchors.verticalCenter: parent.verticalCenter
        text: secHdr.title
        color: popup.dim
        font.pixelSize: Style.font.bodySmall
        font.bold: true
        font.capitalization: Font.AllUppercase
        font.letterSpacing: 0.7
      }

      Rectangle {
        visible: secHdr.count >= 0
        anchors.verticalCenter: parent.verticalCenter
        radius: height / 2
        implicitWidth: countLabel.implicitWidth + Style.space(10)
        implicitHeight: countLabel.implicitHeight + Style.space(2)
        color: secHdr.urgent ? popup.urgentChipFill
          : secHdr.accented ? popup.accentFill
          : popup.badgeFill

        Label {
          id: countLabel
          anchors.centerIn: parent
          text: Commons.I18n.formatNumber(secHdr.count)
          font.pixelSize: Math.max(10, Style.font.bodySmall - 1)
          font.bold: true
          color: secHdr.urgent ? popup.urgentText
            : secHdr.accented ? Commons.Color.accent
            : popup.dim
        }
      }
    }

    // Passive metadata pill: flat, borderless full-capsule so it never looks like a button.
    component BadgePill: Rectangle {
      id: pill
      property string text: ""
      property color textColor: popup.dim
      property color fillColor: popup.badgeFill
      property bool boldText: false
      property bool uppercase: false
      property color dotColor: "transparent"
      radius: height / 2
      color: fillColor
      border.width: 0
      implicitWidth: pillRow.implicitWidth + Style.space(12)
      implicitHeight: pillRow.implicitHeight + Style.space(3)

      Row {
        id: pillRow
        anchors.centerIn: parent
        spacing: Style.space(5)

        Rectangle {
          visible: pill.dotColor.a > 0
          anchors.verticalCenter: parent.verticalCenter
          width: Style.space(5)
          height: Style.space(5)
          radius: width / 2
          color: pill.dotColor
        }

        Label {
          anchors.verticalCenter: parent.verticalCenter
          text: pill.text
          color: pill.textColor
          font.pixelSize: Math.max(9, Style.font.bodySmall - 1)
          font.bold: pill.boldText
          font.capitalization: pill.uppercase ? Font.AllUppercase : Font.MixedCase
          font.letterSpacing: pill.uppercase ? 0.5 : 0
        }
      }
    }

    // Interactive button: distinct rounded-rect chrome, elevated surface, border, press & Tab focus ring.
    component MiniActionButton: Rectangle {
      id: miniBtn
      property string text: ""
      property bool urgent: false
      property bool accented: false
      property bool disabled: false
      property real padX: Style.space(14)
      property real padY: Style.space(5)
      property real minW: 0
      property real minH: Style.space(22)
      signal clicked()

      activeFocusOnTab: !disabled
      radius: Style.space(5)
      implicitWidth: Math.max(minW, miniTxt.implicitWidth + padX)
      implicitHeight: Math.max(minH, miniTxt.implicitHeight + padY)
      opacity: disabled ? 0.45 : 1.0
      color: urgent
        ? (miniMouse.pressed ? Commons.Util.alpha(Commons.Color.urgent, popup.isLight ? 0.28 : 0.34)
          : miniMouse.containsMouse ? Commons.Util.alpha(Commons.Color.urgent, popup.isLight ? 0.20 : 0.26)
          : Commons.Util.alpha(Commons.Color.urgent, popup.isLight ? 0.14 : 0.20))
        : accented
        ? (miniMouse.pressed ? Commons.Util.alpha(Commons.Color.accent, popup.isLight ? 0.26 : 0.32)
          : miniMouse.containsMouse ? Commons.Util.alpha(Commons.Color.accent, popup.isLight ? 0.20 : 0.25)
          : popup.accentFill)
        : (miniMouse.pressed ? popup.btnPressed
          : miniMouse.containsMouse ? popup.btnHover
          : popup.btnFill)
      border.width: 1
      border.color: urgent ? Commons.Color.urgent
        : accented ? popup.accentBorder
        : (miniMouse.containsMouse ? popup.btnHoverBorder : popup.btnBorder)

      Behavior on color { ColorAnimation { duration: Style.duration(110) } }
      Behavior on border.color { ColorAnimation { duration: Style.duration(110) } }

      // 2px keyboard focus ring
      Rectangle {
        visible: miniBtn.activeFocus
        anchors.fill: parent
        anchors.margins: -2
        radius: parent.radius + 2
        color: "transparent"
        border.width: 2
        border.color: Commons.Color.accent
      }

      Label {
        id: miniTxt
        anchors.centerIn: parent
        text: miniBtn.text
        font.pixelSize: Math.max(10, Style.font.bodySmall - 1)
        font.bold: true
        color: miniBtn.urgent ? popup.urgentText
          : miniBtn.accented ? Commons.Color.accent
          : popup.text
      }

      Keys.onReturnPressed: function(event) {
        if (miniBtn.disabled) return
        event.accepted = true
        miniBtn.clicked()
      }
      Keys.onEnterPressed: function(event) {
        if (miniBtn.disabled) return
        event.accepted = true
        miniBtn.clicked()
      }
      Keys.onSpacePressed: function(event) {
        if (miniBtn.disabled) return
        event.accepted = true
        miniBtn.clicked()
      }

      MouseArea {
        id: miniMouse
        anchors.fill: parent
        enabled: !miniBtn.disabled
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: miniBtn.clicked()
      }
    }

    component IconChipButton: Rectangle {
      id: iconBtn
      property string glyph: ""
      property string tipText: ""
      property bool spinning: false
      property bool ghost: false
      property bool urgent: false
      property color glyphColor: urgent ? popup.urgentText : popup.dim
      signal clicked()

      activeFocusOnTab: true
      radius: Style.space(5)
      implicitWidth: Style.space(26)
      implicitHeight: Style.space(24)
      color: urgent
        ? (iconMouse.pressed ? Commons.Util.alpha(Commons.Color.urgent, 0.28)
          : iconMouse.containsMouse ? Commons.Util.alpha(Commons.Color.urgent, 0.18)
          : ghost ? "transparent" : popup.urgentChipFill)
        : (iconMouse.pressed ? popup.btnPressed
          : iconMouse.containsMouse ? popup.btnHover
          : ghost ? "transparent" : popup.btnFill)
      border.width: ghost && !iconMouse.containsMouse && !iconBtn.activeFocus ? 0 : 1
      border.color: urgent ? popup.urgentBorder
        : (iconMouse.containsMouse ? popup.btnHoverBorder : popup.btnBorder)

      Behavior on color { ColorAnimation { duration: Style.duration(110) } }
      Behavior on border.color { ColorAnimation { duration: Style.duration(110) } }

      Rectangle {
        visible: iconBtn.activeFocus
        anchors.fill: parent
        anchors.margins: -2
        radius: parent.radius + 2
        color: "transparent"
        border.width: 2
        border.color: Commons.Color.accent
      }

      Text {
        id: glyphText
        anchors.centerIn: parent
        textFormat: Text.PlainText
        text: iconBtn.glyph
        font.family: Style.font.family
        font.pixelSize: Style.font.body
        color: iconBtn.urgent ? popup.urgentText
          : (iconMouse.containsMouse ? popup.text : iconBtn.glyphColor)

        RotationAnimation on rotation {
          running: iconBtn.spinning
          from: 0
          to: 360
          duration: Style.duration(900)
          loops: Animation.Infinite
          onRunningChanged: if (!running) glyphText.rotation = 0
        }
      }

      Keys.onReturnPressed: function(event) { event.accepted = true; iconBtn.clicked() }
      Keys.onEnterPressed: function(event) { event.accepted = true; iconBtn.clicked() }
      Keys.onSpacePressed: function(event) { event.accepted = true; iconBtn.clicked() }

      MouseArea {
        id: iconMouse
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: iconBtn.clicked()
      }

      PanelToolTip {
        visible: iconMouse.containsMouse && iconBtn.tipText !== ""
        text: iconBtn.tipText
      }
    }

    Flickable {
      id: flick
      anchors.fill: parent
      contentWidth: width
      contentHeight: column.implicitHeight
      clip: true
      boundsBehavior: Flickable.StopAtBounds
      interactive: contentHeight > height

      ScrollBar.vertical: ScrollBar {
        id: vbar
        policy: flick.contentHeight > flick.height ? ScrollBar.AsNeeded : ScrollBar.AlwaysOff
        width: Style.space(4)
        contentItem: Rectangle {
          implicitWidth: Style.space(4)
          radius: width / 2
          color: Commons.Util.alpha(popup.text, vbar.pressed ? 0.45 : vbar.active ? 0.28 : 0.0)
          Behavior on color { ColorAnimation { duration: Style.duration(150) } }
        }
        background: Item {}
      }

      // Escape cancels an open Hold form or pending confirmation before dismissing the popup.
      Keys.onEscapePressed: function(event) {
        if (root.holdTarget !== "") {
          root.holdTarget = ""
          event.accepted = true
        } else if (root.confirmActionKey !== "") {
          root.confirmActionKey = ""
          confirmResetTimer.stop()
          event.accepted = true
        } else {
          event.accepted = false
        }
      }

      Column {
        id: column
        width: flick.width
        spacing: Style.space(10)

        // Header: Row 1 (icon + title | Refresh + Dashboard), Row 2 (status + urgent causes + active lanes)
        Column {
          width: parent.width
          spacing: Style.space(7)

          Item {
            width: parent.width
            height: Math.max(titleGroup.implicitHeight, headerActions.implicitHeight)

            Row {
              id: titleGroup
              anchors.left: parent.left
              anchors.verticalCenter: parent.verticalCenter
              spacing: Style.space(6)

              Label {
                anchors.verticalCenter: parent.verticalCenter
                text: root.statusGlyph
                font.pixelSize: Style.font.subtitle
                color: !root.fetched ? popup.dim
                  : (root.down || root.urgentState) ? popup.urgentText
                  : root.view.runningCount > 0 ? Commons.Color.accent
                  : popup.text
              }

              Label {
                anchors.verticalCenter: parent.verticalCenter
                text: strings.t("popup.title")
                font.pixelSize: Style.font.subtitle
                font.bold: true
              }
            }

            Row {
              id: headerActions
              visible: !root.down
              anchors.right: parent.right
              anchors.verticalCenter: parent.verticalCenter
              spacing: Style.space(6)

              IconChipButton {
                anchors.verticalCenter: parent.verticalCenter
                glyph: "\u{F0450}"
                tipText: strings.t("popup.refresh")
                spinning: BouncerStore.refreshing
                onClicked: root.refresh()
              }

              MiniActionButton {
                id: dashboardButton
                anchors.verticalCenter: parent.verticalCenter
                minH: Style.space(24)
                padX: Style.space(16)
                text: strings.t("popup.openDashboard")
                onClicked: { root.openDashboard(); root.close() }
              }
            }
          }

          // Row 2: i18n-safe Flow of status pill, dedicated urgent cause pills, and active model lanes
          Flow {
            width: parent.width
            spacing: Style.space(6)

            // Primary workload/status capsule (always calm/accent for healthy job counts; urgent only when Offline)
            BadgePill {
              text: root.headerSummaryText()
              boldText: root.down || (root.up && (root.view.runningCount > 0 || root.view.queuedCount > 0))
              dotColor: !root.fetched ? popup.subtle
                : root.down ? Commons.Color.urgent
                : (root.view.runningCount > 0 || root.view.queuedCount > 0) ? Commons.Color.accent
                : popup.subtle
              textColor: root.down ? popup.urgentText
                : (root.up && (root.view.runningCount > 0 || root.view.queuedCount > 0)) ? Commons.Color.accent
                : popup.dim
              fillColor: root.down ? popup.urgentChipFill
                : (root.up && (root.view.runningCount > 0 || root.view.queuedCount > 0)) ? popup.accentFill
                : popup.badgeFill
            }

            // Dedicated urgent cause pills (never conflating healthy job counts with alerts)
            BadgePill {
              visible: root.up && root.view.unreachCount > 0
              text: strings.t("popup.causeOffline").arg(Commons.I18n.formatNumber(root.view.unreachCount))
              boldText: true
              dotColor: Commons.Color.urgent
              textColor: popup.urgentText
              fillColor: popup.urgentChipFill
            }

            BadgePill {
              visible: root.up && root.view.heldCount > 0
              text: strings.t("popup.causeHeld").arg(Commons.I18n.formatNumber(root.view.heldCount))
              boldText: true
              dotColor: Commons.Color.urgent
              textColor: popup.urgentText
              fillColor: popup.urgentChipFill
            }

            BadgePill {
              visible: root.up && root.view.pausedCount > 0
              text: strings.t("popup.causePaused").arg(Commons.I18n.formatNumber(root.view.pausedCount))
              boldText: true
              dotColor: Commons.Color.urgent
              textColor: popup.urgentText
              fillColor: popup.urgentChipFill
            }

            BadgePill {
              visible: root.up && root.view.longWait === true
              text: strings.t("popup.waited").arg(root.duration(root.view.maxWaitS))
              boldText: true
              dotColor: Commons.Color.urgent
              textColor: popup.urgentText
              fillColor: popup.urgentChipFill
            }

            // Active model lanes (shown when any lane is in use)
            Repeater {
              model: root.up && root.view.lanesActive ? root.view.lanes : []

              BadgePill {
                required property var modelData
                text: modelData.name + " " + root.numText(modelData.used) + "/" + root.numText(modelData.cap)
                boldText: modelData.full
                dotColor: modelData.used > 0 ? Commons.Color.accent : popup.subtle
                textColor: modelData.full ? Commons.Color.accent : (modelData.used > 0 ? popup.text : popup.dim)
                fillColor: modelData.full ? popup.accentFill : popup.badgeFill
              }
            }
          }
        }

        // Initial startup loading card (prevents offline flash before first poll completes)
        Rectangle {
          visible: !root.fetched
          width: parent.width
          implicitHeight: loadingText.implicitHeight + Style.space(20)
          radius: Style.space(8)
          color: popup.cardFill
          border.width: 1
          border.color: popup.cardBorder

          Label {
            id: loadingText
            anchors.centerIn: parent
            width: Math.min(implicitWidth, parent.width - Style.space(20))
            horizontalAlignment: Text.AlignHCenter
            text: strings.t("tip.loading")
            font.pixelSize: Style.font.bodySmall
            color: popup.dim
          }
        }

        // Daemon down card (only shown after first poll confirms daemon is unreachable)
        Rectangle {
          visible: root.down
          width: parent.width
          implicitHeight: downCol.implicitHeight + Style.space(20)
          radius: Style.space(8)
          color: popup.urgentFill
          border.width: 1
          border.color: popup.urgentBorder

          Column {
            id: downCol
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.margins: Style.space(10)
            spacing: Style.space(6)

            Item {
              width: parent.width
              height: Math.max(downTitle.implicitHeight, downRefreshBtn.implicitHeight)

              Label {
                id: downTitle
                anchors.left: parent.left
                anchors.right: downRefreshBtn.left
                anchors.rightMargin: Style.space(8)
                anchors.verticalCenter: parent.verticalCenter
                text: strings.t("popup.down")
                font.bold: true
                color: popup.urgentText
              }

              MiniActionButton {
                id: downRefreshBtn
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                text: strings.t("popup.refresh")
                urgent: true
                onClicked: root.refresh()
              }
            }

            Text {
              readonly property string downErrMsg: BouncerStore.pollTimedOut
                ? strings.t("popup.timedOut")
                : root.view.error
              width: parent.width
              visible: downErrMsg !== ""
              textFormat: Text.PlainText
              text: downErrMsg
              font.family: Style.font.family
              font.pixelSize: Style.font.bodySmall
              color: popup.dim
              wrapMode: Text.Wrap
              maximumLineCount: 2
              elide: Text.ElideRight
              lineHeight: 1.25
            }

            Text {
              width: parent.width
              textFormat: Text.PlainText
              text: strings.t("popup.downHint")
              font.family: Style.font.family
              font.pixelSize: Style.font.bodySmall
              color: popup.dim
              wrapMode: Text.WordWrap
              lineHeight: 1.25
            }
          }
        }

        // Config error banner
        Rectangle {
          visible: root.up && root.view.configError !== ""
          width: parent.width
          implicitHeight: cfgErrRow.implicitHeight + Style.space(14)
          radius: Style.space(7)
          color: popup.urgentFill
          border.width: 1
          border.color: popup.urgentBorder

          Row {
            id: cfgErrRow
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            anchors.margins: Style.space(8)
            spacing: Style.space(6)

            Label {
              text: "\u{F0028}"
              color: popup.urgentText
              font.pixelSize: Style.font.body
            }

            Text {
              width: parent.width - Style.space(22)
              textFormat: Text.PlainText
              text: strings.t("popup.configError").arg(root.view.configError)
              font.family: Style.font.family
              font.pixelSize: Style.font.bodySmall
              color: popup.urgentText
              wrapMode: Text.WordWrap
              lineHeight: 1.25
            }
          }
        }

        // Action error banner with matching urgent ghost dismiss button
        Rectangle {
          visible: root.activeActionError !== ""
          width: parent.width
          implicitHeight: Math.max(actErrText.implicitHeight, dismissErrBtn.implicitHeight) + Style.space(14)
          radius: Style.space(7)
          color: popup.urgentFill
          border.width: 1
          border.color: popup.urgentBorder

          Label {
            id: actErrIcon
            anchors.left: parent.left
            anchors.leftMargin: Style.space(9)
            anchors.verticalCenter: parent.verticalCenter
            text: "\u{F0028}"
            color: popup.urgentText
          }

          Text {
            id: actErrText
            anchors.left: actErrIcon.right
            anchors.leftMargin: Style.space(6)
            anchors.right: dismissErrBtn.left
            anchors.rightMargin: Style.space(6)
            anchors.verticalCenter: parent.verticalCenter
            textFormat: Text.PlainText
            text: strings.t("popup.actionFailed").arg(root.activeActionError)
            font.family: Style.font.family
            font.pixelSize: Style.font.bodySmall
            color: popup.urgentText
            wrapMode: Text.WordWrap
            lineHeight: 1.25
          }

          IconChipButton {
            id: dismissErrBtn
            anchors.right: parent.right
            anchors.rightMargin: Style.space(6)
            anchors.verticalCenter: parent.verticalCenter
            implicitWidth: Style.space(22)
            implicitHeight: Style.space(22)
            ghost: true
            urgent: true
            glyph: "\u{F0156}"
            tipText: strings.t("popup.dismiss")
            onClicked: root.dismissActionError()
          }
        }

        // Empty-fleet card when broker is up with no configured machines
        Rectangle {
          visible: root.up && root.view.machines.length === 0
          width: parent.width
          implicitHeight: emptyFleetText.implicitHeight + Style.space(20)
          radius: Style.space(8)
          color: popup.cardFill
          border.width: 1
          border.color: popup.cardBorder

          Text {
            id: emptyFleetText
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            anchors.margins: Style.space(10)
            horizontalAlignment: Text.AlignHCenter
            textFormat: Text.PlainText
            text: strings.t("tip.empty")
            font.family: Style.font.family
            font.pixelSize: Style.font.bodySmall
            color: popup.dim
            wrapMode: Text.WordWrap
          }
        }

        // Machines section
        Column {
          id: machinesSection
          visible: root.up && root.view.machines.length > 0
          width: parent.width
          spacing: Style.space(7)

          SectionHeader {
            title: strings.t("popup.machines")
            count: root.view.machines.length
            urgent: root.view.heldCount > 0 || root.view.pausedCount > 0 || root.view.unreachCount > 0
          }

          Repeater {
            model: root.up ? root.view.machines : []

            Rectangle {
              id: card
              required property var modelData
              readonly property var m: modelData
              readonly property var fractions: Model.memFractions(m)
              readonly property bool isAbnormal: !m.reachable || m.held || m.paused
              readonly property bool showHoldForm: root.holdTarget === m.name && !m.held && m.reachable && m.safeName

              width: parent.width
              implicitHeight: cardCol.implicitHeight + Style.space(20)
              radius: Style.space(8)
              color: card.isAbnormal ? popup.urgentFill : popup.cardFill
              border.width: 1
              border.color: card.isAbnormal ? popup.urgentBorder : popup.cardBorder

              Behavior on color { ColorAnimation { duration: Style.duration(180) } }
              Behavior on border.color { ColorAnimation { duration: Style.duration(180) } }

              onShowHoldFormChanged: {
                if (showHoldForm) {
                  Qt.callLater(function() {
                    if (!card.showHoldForm) return
                    var bottom = machinesSection.y + card.y + card.height
                    if (bottom > flick.contentY + flick.height) {
                      flick.contentY = Math.min(Math.max(0, flick.contentHeight - flick.height), bottom - flick.height)
                    }
                  })
                }
              }

              Column {
                id: cardCol
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.margins: Style.space(10)
                spacing: Style.space(6)

                // Machine header: uniform gridline dot + name + state badge + CPU badge + Hold/Release button
                Item {
                  width: parent.width
                  height: Math.max(machineLeftRow.implicitHeight, actionButton.implicitHeight)

                  MiniActionButton {
                    id: actionButton
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    visible: card.m.safeName && card.m.reachable && (card.m.held || !card.showHoldForm)
                    disabled: BouncerStore.actionBusy
                    text: card.m.held ? strings.t("popup.release") : strings.t("popup.hold")
                    onClicked: {
                      if (card.m.held) root.release(card.m.name)
                      else root.openHoldForm(card.m.name)
                    }
                  }

                  Row {
                    id: machineLeftRow
                    anchors.left: parent.left
                    anchors.right: actionButton.visible ? actionButton.left : parent.right
                    anchors.rightMargin: actionButton.visible ? Style.space(8) : 0
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: Style.space(6)
                    clip: true

                    Rectangle {
                      id: machineDot
                      anchors.verticalCenter: parent.verticalCenter
                      width: Style.space(7)
                      height: Style.space(7)
                      radius: width / 2
                      color: card.isAbnormal ? Commons.Color.urgent
                        : card.m.running > 0 ? Commons.Color.accent
                        : popup.subtle
                    }

                    Label {
                      id: nameText
                      anchors.verticalCenter: parent.verticalCenter
                      readonly property real badgesW: (stateBadge.visible ? stateBadge.implicitWidth + machineLeftRow.spacing : 0)
                        + (cpuBadge.visible ? cpuBadge.implicitWidth + machineLeftRow.spacing : 0)
                      width: Math.min(implicitWidth, Math.max(0, machineLeftRow.width - machineDot.width - machineLeftRow.spacing - badgesW))
                      text: card.m.name
                      font.bold: true

                      HoverHandler { id: nameHover }
                      PanelToolTip {
                        visible: nameHover.hovered && nameText.truncated
                        text: card.m.name
                      }
                    }

                    BadgePill {
                      id: stateBadge
                      anchors.verticalCenter: parent.verticalCenter
                      visible: card.isAbnormal
                      uppercase: true
                      boldText: true
                      text: !card.m.reachable ? strings.t("popup.offlineBadge")
                        : card.m.held ? strings.t("popup.heldBadge")
                        : strings.t("popup.pausedBadge")
                      textColor: popup.urgentText
                      fillColor: popup.urgentChipFill
                    }

                    BadgePill {
                      id: cpuBadge
                      anchors.verticalCenter: parent.verticalCenter
                      visible: card.m.reachable && card.m.hasCpu
                      text: strings.t("popup.cpu").arg(root.numText(card.m.cpu.reserved)).arg(root.numText(card.m.cpu.cap))
                      textColor: popup.dim
                      fillColor: popup.badgeFill

                      HoverHandler { id: cpuHover }
                      PanelToolTip {
                        visible: cpuHover.hovered && card.m.cpu.load !== null
                        text: card.m.cpu.load !== null
                          ? strings.t("popup.cpuLoad")
                              .arg(root.numText(card.m.cpu.reserved))
                              .arg(root.numText(card.m.cpu.cap))
                              .arg(Commons.I18n.formatNumber(card.m.cpu.load, 1))
                          : ""
                      }
                    }
                  }
                }

                // Memory bar (8px rounded track with crisp straight inner seam between leased and other)
                Rectangle {
                  id: memTrack
                  visible: card.m.reachable && card.m.hasMem
                  width: parent.width
                  height: Style.space(8)
                  radius: height / 2
                  color: popup.trackFill

                  readonly property real resW: width * card.fractions.reserved
                  readonly property real unmW: width * card.fractions.unmanaged
                  readonly property real usedW: Math.min(width, resW + unmW)

                  Rectangle {
                    id: usedBar
                    height: parent.height
                    radius: height / 2
                    width: memTrack.usedW
                    visible: width > 0.5
                    color: popup.mutedBar
                    Behavior on width { NumberAnimation { duration: Style.duration(220); easing.type: Easing.OutCubic } }
                  }

                  Rectangle {
                    id: resBar
                    height: parent.height
                    radius: height / 2
                    width: memTrack.resW
                    visible: width > 0.5
                    color: Commons.Color.accent
                    Behavior on width { NumberAnimation { duration: Style.duration(220); easing.type: Easing.OutCubic } }

                    // Flatten ONLY the inner right seam when unmanaged follows reserved
                    Rectangle {
                      visible: memTrack.unmW > 0.5 && resBar.width > resBar.radius
                      anchors.right: parent.right
                      width: Math.min(parent.radius, parent.width - parent.radius)
                      height: parent.height
                      color: parent.color
                    }
                  }
                }

                // Clean 2-part memory legend (bold free + dot swatches with GB units)
                Item {
                  id: memLegendRow
                  visible: card.m.reachable && card.m.hasMem
                  width: parent.width
                  readonly property bool wrapLegend: memLeft.implicitWidth + memRight.implicitWidth + Style.space(6) > width
                  height: wrapLegend
                    ? memLeft.implicitHeight + memRight.implicitHeight + Style.space(3)
                    : Math.max(memLeft.implicitHeight, memRight.implicitHeight)

                  Row {
                    id: memLeft
                    anchors.left: parent.left
                    anchors.top: parent.top
                    spacing: Style.space(4)

                    Label {
                      text: strings.t("popup.memFree").arg(root.memText(card.m.memFreeGb))
                      font.pixelSize: Style.font.bodySmall
                      font.bold: true
                      color: popup.text
                    }
                    Label {
                      text: strings.t("popup.memOfCap").arg(root.memText(card.m.memCapGb))
                      font.pixelSize: Style.font.bodySmall
                      color: popup.dim
                    }
                  }

                  Row {
                    id: memRight
                    x: memLegendRow.wrapLegend ? 0 : Math.max(0, memLegendRow.width - implicitWidth)
                    y: memLegendRow.wrapLegend ? memLeft.implicitHeight + Style.space(3) : 0
                    spacing: Style.space(8)

                    Row {
                      spacing: Style.space(4)
                      Rectangle {
                        anchors.verticalCenter: parent.verticalCenter
                        width: Style.space(6)
                        height: Style.space(6)
                        radius: width / 2
                        color: card.m.memReservedGb > 0 ? Commons.Color.accent : popup.subtle
                      }
                      Label {
                        anchors.verticalCenter: parent.verticalCenter
                        text: strings.t("popup.memLeased").arg(root.memText(card.m.memReservedGb))
                        font.pixelSize: Style.font.bodySmall
                        color: popup.dim
                      }
                    }

                    Row {
                      spacing: Style.space(4)
                      Rectangle {
                        anchors.verticalCenter: parent.verticalCenter
                        width: Style.space(6)
                        height: Style.space(6)
                        radius: width / 2
                        color: card.m.memUnmanagedGb > 0 ? popup.mutedBar : popup.subtle
                      }
                      Label {
                        anchors.verticalCenter: parent.verticalCenter
                        text: strings.t("popup.memOther").arg(root.memText(card.m.memUnmanagedGb))
                        font.pixelSize: Style.font.bodySmall
                        color: popup.dim
                      }
                    }
                  }
                }

                // Subtle divider above GPUs when both mem and GPUs exist
                Rectangle {
                  visible: card.m.reachable && card.m.hasMem && card.m.gpus.length > 0
                  width: parent.width
                  height: 1
                  color: popup.dividerColor
                }

                // GPU rows with explicit util/VRAM labels and 4px VRAM micro-bars
                Repeater {
                  model: card.m.reachable ? card.m.gpus : []

                  Column {
                    required property var modelData
                    width: cardCol.width
                    spacing: Style.space(3)

                    Item {
                      width: parent.width
                      height: Math.max(gpuNameLabel.implicitHeight, gpuStatsRow.implicitHeight)

                      Label {
                        id: gpuNameLabel
                        anchors.left: parent.left
                        anchors.right: gpuStatsRow.left
                        anchors.rightMargin: Style.space(8)
                        anchors.verticalCenter: parent.verticalCenter
                        text: modelData.displayName
                        font.pixelSize: Style.font.bodySmall
                        color: Commons.Util.alpha(popup.text, popup.isLight ? 0.88 : 0.86)

                        HoverHandler { id: gpuNameHover }
                        PanelToolTip {
                          visible: gpuNameHover.hovered && gpuNameLabel.truncated
                          text: modelData.displayName
                        }
                      }

                      Row {
                        id: gpuStatsRow
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: Style.space(5)

                        Label {
                          text: strings.t("popup.gpuUtil").arg(Commons.I18n.formatNumber(modelData.util))
                          font.pixelSize: Style.font.bodySmall
                          font.bold: modelData.util >= 70
                          color: modelData.util >= 70 ? Commons.Color.accent : popup.dim
                        }

                        Label {
                          visible: modelData.totalMb > 0
                          text: "·"
                          font.pixelSize: Style.font.bodySmall
                          color: popup.subtle
                        }

                        Label {
                          visible: modelData.totalMb > 0
                          text: strings.t("popup.gpuVram")
                            .arg(root.memText(modelData.usedMb / 1024))
                            .arg(root.memText(modelData.totalMb / 1024))
                          font.pixelSize: Style.font.bodySmall
                          font.bold: modelData.vramRatio >= 0.9
                          color: modelData.vramRatio >= 0.9 ? popup.urgentText
                            : modelData.vramRatio >= 0.7 ? Commons.Color.accent
                            : popup.dim
                        }
                      }
                    }

                    Rectangle {
                      visible: modelData.totalMb > 0
                      width: parent.width
                      height: Style.space(4)
                      radius: height / 2
                      color: popup.trackFill

                      Rectangle {
                        height: parent.height
                        radius: height / 2
                        width: parent.width * modelData.vramRatio
                        visible: width > 0.5
                        color: modelData.vramRatio >= 0.9 ? Commons.Color.urgent
                          : modelData.vramRatio >= 0.15 ? Commons.Color.accent
                          : popup.mutedBar
                        Behavior on width { NumberAnimation { duration: Style.duration(220); easing.type: Easing.OutCubic } }
                      }
                    }
                  }
                }

                // Unreachable notice
                Item {
                  visible: !card.m.reachable
                  width: parent.width
                  height: unreachText.implicitHeight

                  Text {
                    id: unreachText
                    width: parent.width
                    textFormat: Text.PlainText
                    text: card.m.note !== "" ? card.m.note
                      : card.m.linkError !== "" ? card.m.linkError
                      : strings.t("popup.unreachable")
                    font.family: Style.font.family
                    font.pixelSize: Style.font.bodySmall
                    color: popup.urgentText
                    wrapMode: Text.WordWrap
                    maximumLineCount: 2
                    elide: Text.ElideRight
                    lineHeight: 1.25
                  }

                  HoverHandler { id: unreachableHover }
                  PanelToolTip {
                    visible: unreachableHover.hovered && (unreachText.truncated || (card.m.linkError !== "" && card.m.linkError !== card.m.note))
                    width: Math.min(implicitWidth, Style.space(340))
                    text: card.m.linkError !== "" ? card.m.linkError : card.m.note
                  }
                }

                // Holds / pause notices
                Repeater {
                  model: card.m.holds

                  Item {
                    required property var modelData
                    width: cardCol.width
                    height: holdNoticeText.implicitHeight

                    Text {
                      id: holdNoticeText
                      width: parent.width
                      textFormat: Text.PlainText
                      text: modelData.kind === "pause"
                        ? (card.m.pausedBy !== "" ? strings.t("popup.paused").arg(card.m.pausedBy) : strings.t("popup.pausedNoName"))
                        : (modelData.reason !== "" ? strings.t("popup.held").arg(modelData.reason) : strings.t("popup.heldNoReason"))
                      font.family: Style.font.family
                      font.pixelSize: Style.font.bodySmall
                      color: popup.urgentText
                      wrapMode: Text.WordWrap
                      maximumLineCount: 2
                      elide: Text.ElideRight
                      lineHeight: 1.25
                    }

                    HoverHandler { id: holdHover }
                    PanelToolTip {
                      visible: holdHover.hovered && holdNoticeText.truncated
                      width: Math.min(implicitWidth, Style.space(340))
                      text: modelData.reason
                    }
                  }
                }

                // Standalone pause trigger (active without a hold entry)
                Text {
                  width: parent.width
                  visible: card.m.paused && card.m.holds.filter(function(h) { return h.kind === "pause" }).length === 0
                  textFormat: Text.PlainText
                  text: card.m.pausedBy !== "" ? strings.t("popup.paused").arg(card.m.pausedBy) : strings.t("popup.pausedNoName")
                  font.family: Style.font.family
                  font.pixelSize: Style.font.bodySmall
                  color: popup.urgentText
                  wrapMode: Text.WordWrap
                  maximumLineCount: 2
                  elide: Text.ElideRight
                  lineHeight: 1.25
                }

                // Clean inline Hold form separated by a 1px hairline divider (never shown on an already-held machine)
                Column {
                  visible: card.showHoldForm
                  width: parent.width
                  spacing: Style.space(8)

                  Rectangle {
                    width: parent.width
                    height: 1
                    color: popup.dividerColor
                  }

                  TextField {
                    id: holdField
                    width: parent.width
                    maximumLength: 120
                    placeholderText: strings.t("popup.reasonPlaceholder")
                    foreground: popup.text
                    font.pixelSize: Style.font.bodySmall
                    verticalPadding: Style.space(4)
                    onAccepted: root.hold(card.m.name, text, root.holdPauseRunning)
                    onVisibleChanged: if (visible) { text = ""; forceActiveFocus() }
                    Keys.onEscapePressed: function(event) {
                      root.holdTarget = ""
                      event.accepted = true
                    }
                  }

                  // Full-width row for "Pause running jobs" toggle (zero i18n clipping in all 50 locales)
                  Item {
                    id: pauseToggleRow
                    width: parent.width
                    implicitHeight: Math.max(pauseTrack.height, pauseLabel.implicitHeight) + Style.space(2)
                    activeFocusOnTab: true

                    Rectangle {
                      visible: pauseToggleRow.activeFocus
                      anchors.fill: parent
                      anchors.margins: -2
                      radius: Style.space(5)
                      color: "transparent"
                      border.width: 2
                      border.color: Commons.Color.accent
                    }

                    Rectangle {
                      id: pauseTrack
                      anchors.left: parent.left
                      anchors.verticalCenter: parent.verticalCenter
                      width: Style.space(28)
                      height: Style.space(16)
                      radius: height / 2
                      color: root.holdPauseRunning ? popup.accentFill : popup.trackFill
                      border.width: 1
                      border.color: root.holdPauseRunning ? Commons.Color.accent : popup.cardBorder

                      Behavior on color { ColorAnimation { duration: Style.duration(150) } }
                      Behavior on border.color { ColorAnimation { duration: Style.duration(150) } }

                      Rectangle {
                        width: Style.space(10)
                        height: Style.space(10)
                        radius: width / 2
                        anchors.verticalCenter: parent.verticalCenter
                        x: root.holdPauseRunning ? parent.width - width - Style.space(3) : Style.space(3)
                        color: root.holdPauseRunning ? Commons.Color.accent : popup.dim

                        Behavior on x { NumberAnimation { duration: Style.duration(150); easing.type: Easing.OutCubic } }
                        Behavior on color { ColorAnimation { duration: Style.duration(150) } }
                      }
                    }

                    Text {
                      id: pauseLabel
                      anchors.left: pauseTrack.right
                      anchors.leftMargin: Style.space(7)
                      anchors.right: parent.right
                      anchors.verticalCenter: parent.verticalCenter
                      textFormat: Text.PlainText
                      text: strings.t("popup.pauseRunning")
                      font.family: Style.font.family
                      font.pixelSize: Style.font.bodySmall
                      color: root.holdPauseRunning ? popup.text : popup.dim
                      wrapMode: Text.WordWrap
                    }

                    Keys.onSpacePressed: function(event) {
                      root.holdPauseRunning = !root.holdPauseRunning
                      event.accepted = true
                    }
                    Keys.onReturnPressed: function(event) {
                      root.holdPauseRunning = !root.holdPauseRunning
                      event.accepted = true
                    }
                    Keys.onEnterPressed: function(event) {
                      root.holdPauseRunning = !root.holdPauseRunning
                      event.accepted = true
                    }

                    MouseArea {
                      anchors.fill: parent
                      cursorShape: Qt.PointingHandCursor
                      onClicked: root.holdPauseRunning = !root.holdPauseRunning
                    }
                  }

                  // Right-aligned form buttons (Hold uses urgent confirm styling, not healthy green)
                  Item {
                    width: parent.width
                    height: holdFormButtons.implicitHeight

                    Row {
                      id: holdFormButtons
                      anchors.right: parent.right
                      spacing: Style.space(6)

                      MiniActionButton {
                        text: strings.t("popup.cancel")
                        onClicked: root.holdTarget = ""
                      }

                      MiniActionButton {
                        text: strings.t("popup.hold")
                        urgent: true
                        disabled: BouncerStore.actionBusy
                        onClicked: root.hold(card.m.name, holdField.text, root.holdPauseRunning)
                      }
                    }
                  }
                }
              }
            }
          }
        }

        // Clean idle banner when machines exist, nothing is running, and queue is empty
        Rectangle {
          visible: root.up && root.view.machines.length > 0 && root.view.running.length === 0 && root.view.queue.length === 0
          width: parent.width
          implicitHeight: quietRow.implicitHeight + Style.space(18)
          radius: Style.space(8)
          color: popup.cardFill
          border.width: 1
          border.color: popup.cardBorder

          Row {
            id: quietRow
            anchors.centerIn: parent
            spacing: Style.space(7)

            Label {
              anchors.verticalCenter: parent.verticalCenter
              text: "\u{F012C}"
              color: Commons.Color.accent
              font.pixelSize: Style.font.body
            }

            Label {
              anchors.verticalCenter: parent.verticalCenter
              text: strings.t("popup.allQuiet")
              color: popup.dim
              font.pixelSize: Style.font.bodySmall
            }
          }
        }

        // Running jobs section (2-row cards: Row 1 full-width title + fixed-width Stop; Row 2 metadata + adjacent RAM bar)
        Column {
          visible: root.up && root.view.running.length > 0
          width: parent.width
          spacing: Style.space(6)

          SectionHeader {
            title: strings.t("popup.running")
            count: root.view.runningCount
            accented: true
          }

          Repeater {
            model: root.up ? root.view.running : []

            Rectangle {
              id: runCard
              required property var modelData
              readonly property string stopKey: "stop:" + modelData.id
              readonly property bool confirming: root.confirmActionKey === stopKey

              width: parent.width
              implicitHeight: runCol.implicitHeight + Style.space(16)
              radius: Style.space(7)
              color: runCardHover.hovered ? popup.cardHover : popup.cardFill
              border.width: 1
              border.color: modelData.paused || confirming ? popup.urgentBorder : popup.cardBorder

              Behavior on color { ColorAnimation { duration: Style.duration(120) } }
              Behavior on border.color { ColorAnimation { duration: Style.duration(150) } }

              HoverHandler { id: runCardHover }

              Column {
                id: runCol
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.leftMargin: Style.space(10)
                anchors.rightMargin: Style.space(10)
                anchors.topMargin: Style.space(8)
                spacing: Style.space(5)

                // Row 1: full-width bold job name + zero-shift fixed-width Stop / Confirm? button
                Item {
                  width: parent.width
                  height: Math.max(runName.implicitHeight, runStopBtn.implicitHeight)

                  MiniActionButton {
                    id: runStopBtn
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    visible: modelData.safeId
                    minW: popup.stopBtnWidth
                    disabled: BouncerStore.actionBusy
                    urgent: runCard.confirming
                    text: runCard.confirming ? strings.t("popup.confirm") : strings.t("popup.stop")
                    onClicked: root.triggerConfirmedAction(runCard.stopKey, function() {
                      root.stopJob(modelData.id)
                    })
                  }

                  Item {
                    anchors.left: parent.left
                    anchors.right: runStopBtn.visible ? runStopBtn.left : parent.right
                    anchors.rightMargin: runStopBtn.visible ? Style.space(8) : 0
                    anchors.verticalCenter: parent.verticalCenter
                    height: runName.implicitHeight

                    Label {
                      id: runName
                      width: parent.width
                      text: modelData.name
                      font.bold: true
                    }

                    HoverHandler { id: runTitleHover }
                    PanelToolTip {
                      visible: runTitleHover.hovered && (runName.truncated || modelData.kind !== "")
                      width: Math.min(implicitWidth, Style.space(340))
                      text: modelData.name
                        + (modelData.id !== "" ? " (" + modelData.id + (modelData.kind !== "" ? " · " + modelData.kind : "") + ")" : "")
                    }
                  }
                }

                // Row 2: wrapping Flow so long hostnames + localized PAUSED never clip the RAM micro-bar
                Flow {
                  id: runMetaFlow
                  width: parent.width
                  spacing: Style.space(6)
                  readonly property real lineH: Math.max(runMachinePill.implicitHeight, Style.space(18))

                  BadgePill {
                    id: runMachinePill
                    visible: modelData.machine !== ""
                    text: modelData.machine
                  }

                  BadgePill {
                    visible: modelData.paused
                    uppercase: true
                    boldText: true
                    text: strings.t("popup.pausedBadge")
                    textColor: popup.urgentText
                    fillColor: popup.urgentChipFill
                  }

                  Row {
                    height: runMetaFlow.lineH
                    spacing: Style.space(6)

                    Label {
                      anchors.verticalCenter: parent.verticalCenter
                      text: modelData.elapsedS >= 0 ? root.duration(modelData.elapsedS) : "–"
                      font.pixelSize: Style.font.bodySmall
                      color: popup.dim
                    }

                    Label {
                      anchors.verticalCenter: parent.verticalCenter
                      text: "·"
                      font.pixelSize: Style.font.bodySmall
                      color: popup.subtle
                    }

                    Row {
                      anchors.verticalCenter: parent.verticalCenter
                      spacing: Style.space(6)

                      Label {
                        anchors.verticalCenter: parent.verticalCenter
                        text: root.jobMemText(modelData)
                        font.pixelSize: Style.font.bodySmall
                        color: modelData.memOver ? popup.urgentText : popup.dim
                      }

                      Rectangle {
                        visible: modelData.memRatio >= 0
                        anchors.verticalCenter: parent.verticalCenter
                        width: Style.space(48)
                        height: Style.space(5)
                        radius: height / 2
                        color: popup.trackFill

                        Rectangle {
                          height: parent.height
                          radius: height / 2
                          width: parent.width * Math.max(0, modelData.memRatio)
                          visible: width > 0.5
                          color: modelData.memOver ? Commons.Color.urgent
                            : modelData.paused ? popup.mutedBar
                            : Commons.Color.accent
                          Behavior on width { NumberAnimation { duration: Style.duration(200); easing.type: Easing.OutCubic } }
                        }
                      }

                      HoverHandler { id: ramBarHover }
                      PanelToolTip {
                        visible: ramBarHover.hovered && modelData.memRatio >= 0
                        text: strings.t("popup.ramTooltip")
                          .arg(root.memText(modelData.measuredGb))
                          .arg(root.memText(modelData.reservedGb))
                          .arg(Commons.I18n.formatNumber(modelData.reservedGb > 0 ? Math.round((modelData.measuredGb / modelData.reservedGb) * 100) : 0))
                      }
                    }
                  }
                }
              }
            }
          }
        }

        // Queue section (Row 1 full-width title + fixed-width Cancel; Row 2 machine + ETA/waited; Row 3 2-line reason)
        Column {
          visible: root.up && root.view.queue.length > 0
          width: parent.width
          spacing: Style.space(6)

          SectionHeader {
            title: strings.t("popup.queue")
            count: root.view.queuedCount
            urgent: root.view.longWait === true
          }

          Repeater {
            model: root.up ? root.view.queue : []

            Rectangle {
              id: queueCard
              required property var modelData
              readonly property bool isLongWait: root.longWaitSeconds > 0 && modelData.waitedS >= root.longWaitSeconds
              readonly property string cancelKey: "cancel:" + modelData.id
              readonly property bool confirming: root.confirmActionKey === cancelKey
              readonly property string timingBadge: isLongWait
                ? strings.t("popup.waited").arg(root.duration(modelData.waitedS))
                : (modelData.etaInS >= 0 ? strings.t("popup.eta").arg(root.duration(modelData.etaInS))
                  : (modelData.waitedS > 0 ? strings.t("popup.waited").arg(root.duration(modelData.waitedS)) : ""))

              width: parent.width
              implicitHeight: queueCol.implicitHeight + Style.space(16)
              radius: Style.space(7)
              color: queueCardHover.hovered ? popup.cardHover : (isLongWait ? popup.urgentFill : popup.cardFill)
              border.width: 1
              border.color: isLongWait || confirming ? popup.urgentBorder : popup.cardBorder

              Behavior on color { ColorAnimation { duration: Style.duration(120) } }
              Behavior on border.color { ColorAnimation { duration: Style.duration(150) } }

              HoverHandler { id: queueCardHover }

              Column {
                id: queueCol
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.leftMargin: Style.space(10)
                anchors.rightMargin: Style.space(10)
                anchors.topMargin: Style.space(8)
                spacing: Style.space(5)

                // Row 1: full-width bold job name + zero-shift fixed-width Cancel / Confirm? button
                Item {
                  width: parent.width
                  height: Math.max(queueName.implicitHeight, queueCancelBtn.implicitHeight)

                  MiniActionButton {
                    id: queueCancelBtn
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    visible: modelData.safeId
                    minW: popup.cancelBtnWidth
                    disabled: BouncerStore.actionBusy
                    urgent: queueCard.confirming
                    text: queueCard.confirming ? strings.t("popup.confirm") : strings.t("popup.cancel")
                    onClicked: root.triggerConfirmedAction(queueCard.cancelKey, function() {
                      root.cancelJob(modelData.id)
                    })
                  }

                  Item {
                    anchors.left: parent.left
                    anchors.right: queueCancelBtn.visible ? queueCancelBtn.left : parent.right
                    anchors.rightMargin: queueCancelBtn.visible ? Style.space(8) : 0
                    anchors.verticalCenter: parent.verticalCenter
                    height: queueName.implicitHeight

                    Label {
                      id: queueName
                      width: parent.width
                      text: modelData.name
                      font.bold: true
                    }

                    HoverHandler { id: queueTitleHover }
                    PanelToolTip {
                      visible: queueTitleHover.hovered && queueName.truncated
                      width: Math.min(implicitWidth, Style.space(350))
                      text: modelData.name + (modelData.id !== "" ? " (" + modelData.id + ")" : "")
                    }
                  }
                }

                // Row 2: machine tag + unambiguous ETA / waited pill
                Row {
                  width: parent.width
                  spacing: Style.space(6)
                  visible: modelData.machine !== "" || queueCard.timingBadge !== ""

                  BadgePill {
                    anchors.verticalCenter: parent.verticalCenter
                    visible: modelData.machine !== ""
                    text: modelData.machine
                  }

                  BadgePill {
                    anchors.verticalCenter: parent.verticalCenter
                    visible: queueCard.timingBadge !== ""
                    text: queueCard.timingBadge
                    boldText: queueCard.isLongWait
                    textColor: queueCard.isLongWait ? popup.urgentText : popup.dim
                    fillColor: queueCard.isLongWait ? popup.urgentChipFill : popup.badgeFill
                  }
                }

                // Row 3: clean 2-line wrapped wait reason (tooltip only over reason text, never over Cancel button)
                Item {
                  width: parent.width
                  height: queueReasonText.implicitHeight

                  Text {
                    id: queueReasonText
                    width: parent.width
                    textFormat: Text.PlainText
                    text: modelData.waitReason !== "" ? modelData.waitReason : strings.t("popup.noReason")
                    font.family: Style.font.family
                    font.pixelSize: Style.font.bodySmall
                    color: queueCard.isLongWait ? popup.urgentText : popup.dim
                    wrapMode: Text.WordWrap
                    maximumLineCount: 2
                    elide: Text.ElideRight
                    lineHeight: 1.25
                  }

                  HoverHandler { id: queueReasonHover }
                  PanelToolTip {
                    visible: queueReasonHover.hovered && (queueReasonText.truncated || queueName.truncated)
                    width: Math.min(implicitWidth, Style.space(350))
                    text: modelData.name
                      + (modelData.id !== "" ? " (" + modelData.id + ")" : "")
                      + "\n" + (modelData.waitReason !== "" ? modelData.waitReason : strings.t("popup.noReason"))
                  }
                }
              }
            }
          }
        }
      }
    }
  }
}
