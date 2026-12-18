pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io
import "Model.js" as Model

// Shared single-poller store across all BarWidget instances (multi-monitor safe).
// Even on a 4-monitor desktop, only ONE `bouncer status --json` process and ONE
// timer run at a time; opening a popup on any monitor accelerates polling to
// `openPollSeconds` immediately and broadcasts fresh state to every bar instance.
QtObject {
  id: store

  property string command: "bouncer"
  property int pollSeconds: 15
  property int openPollSeconds: 5
  property int longWaitSeconds: 600

  property var view: Model.parse("", 0, 0)
  property bool hasFetched: false
  property bool pollTimedOut: false
  property bool refreshing: poll.running
  property bool actionBusy: action.running
  property string actionError: ""
  property bool actionTimedOut: false

  property string _lastRawText: ""
  property double _lastFetchedAtS: 0
  property int _pollGeneration: 0
  property bool _repollAfterCurrent: false
  property bool _initialRefreshScheduled: false

  property var _clients: []
  property int _nextClientId: 1
  property bool anyPopupOpen: false
  property int activeIntervalMs: 15000

  function register(client) {
    var id = _nextClientId++
    _clients.push({
      id: id,
      command: client.command,
      pollSeconds: client.pollSeconds,
      openPollSeconds: client.openPollSeconds,
      longWaitSeconds: client.longWaitSeconds,
      popupOpen: client.popupOpen === true
    })
    _recompute(false, false, false)
    if (!hasFetched && !poll.running && !_initialRefreshScheduled) {
      _initialRefreshScheduled = true
      Qt.callLater(_runScheduledInitialRefresh)
    }
    return id
  }

  function update(id, client) {
    var changedCommand = false
    var changedLongWait = false
    var openedPopup = false
    for (var i = 0; i < _clients.length; i++) {
      if (_clients[i].id === id) {
        if (_clients[i].command !== client.command) changedCommand = true
        if (_clients[i].longWaitSeconds !== client.longWaitSeconds) changedLongWait = true
        if (!_clients[i].popupOpen && client.popupOpen) openedPopup = true
        _clients[i].command = client.command
        _clients[i].pollSeconds = client.pollSeconds
        _clients[i].openPollSeconds = client.openPollSeconds
        _clients[i].longWaitSeconds = client.longWaitSeconds
        _clients[i].popupOpen = client.popupOpen === true
        break
      }
    }
    _recompute(openedPopup, changedCommand, changedLongWait)
  }

  function unregister(id) {
    var next = []
    for (var i = 0; i < _clients.length; i++) {
      if (_clients[i].id !== id) next.push(_clients[i])
    }
    _clients = next
    _recompute(false, false, false)
  }

  function _runScheduledInitialRefresh() {
    _initialRefreshScheduled = false
    if (_clients.length > 0 && !hasFetched) refresh(false)
  }

  function _recompute(wantRefresh, commandChanged, longWaitChanged) {
    if (_clients.length === 0) {
      anyPopupOpen = false
      timer.stop()
      return
    }
    var cmd = _clients[_clients.length - 1].command
    var minPoll = _clients[0].pollSeconds
    var minOpenPoll = _clients[0].openPollSeconds
    var lw = _clients[_clients.length - 1].longWaitSeconds
    var anyOpen = false
    for (var i = 0; i < _clients.length; i++) {
      var c = _clients[i]
      if (c.command !== "bouncer") cmd = c.command
      if (c.pollSeconds < minPoll) minPoll = c.pollSeconds
      if (c.openPollSeconds < minOpenPoll) minOpenPoll = c.openPollSeconds
      if (c.popupOpen) anyOpen = true
    }
    var prevCmd = command
    var prevInterval = activeIntervalMs
    command = cmd
    pollSeconds = minPoll
    openPollSeconds = minOpenPoll
    longWaitSeconds = lw
    anyPopupOpen = anyOpen
    activeIntervalMs = (anyOpen ? openPollSeconds : pollSeconds) * 1000

    if (prevCmd !== command || commandChanged) {
      _pollGeneration++
      _lastRawText = ""
      _lastFetchedAtS = 0
      hasFetched = false
      pollTimedOut = false
      if (poll.running) {
        _repollAfterCurrent = true
        poll.running = false
      } else if (!_initialRefreshScheduled) {
        _initialRefreshScheduled = true
        Qt.callLater(_runScheduledInitialRefresh)
      }
    } else {
      if (longWaitChanged && hasFetched) {
        view = Model.parse(_lastRawText, _lastFetchedAtS, longWaitSeconds)
      }
      if (wantRefresh) refresh(true)
    }

    if (!timer.running) {
      timer.start()
    } else if (prevInterval !== activeIntervalMs) {
      timer.restart()
    }
  }

  function refresh(queueIfBusy) {
    if (_clients.length === 0) return
    if (poll.running) {
      if (queueIfBusy) _repollAfterCurrent = true
      return
    }
    _repollAfterCurrent = false
    poll.pollGen = _pollGeneration
    poll.collectedText = ""
    poll.streamDone = false
    poll.exited = false
    poll.lastExitCode = 0
    poll.command = ["bash", "-o", "pipefail", "-c", "timeout 4 \"$0\" status --json 2>&1 | head -c 1048577", command]
    poll.running = true
  }

  function _maybeFinalizePoll() {
    if (!poll.streamDone || !poll.exited) return
    if (poll.pollGen !== store._pollGeneration) {
      if (store._repollAfterCurrent) {
        store._repollAfterCurrent = false
        Qt.callLater(function() { store.refresh(false) })
      }
      return
    }
    var nowS = Date.now() / 1000
    store._lastRawText = poll.collectedText
    store._lastFetchedAtS = nowS
    store.hasFetched = true
    store.pollTimedOut = (poll.lastExitCode === 124)
    store.view = Model.parse(poll.collectedText, nowS, store.longWaitSeconds)
    if (store._repollAfterCurrent) {
      store._repollAfterCurrent = false
      Qt.callLater(function() { store.refresh(false) })
    }
  }

  function runAction(argv) {
    if (action.running) return false
    actionError = ""
    actionTimedOut = false
    action.command = ["timeout", "10"].concat(argv)
    action.running = true
    actionGuardTimer.restart()
    return true
  }

  function clearError() {
    actionError = ""
    actionTimedOut = false
  }

  // Idle cost: one short process every `pollSeconds` shared across all monitors.
  // Runs never overlap, are killed by `timeout`, and output is cut at 1 MiB.
  property Process poll: Process {
    id: poll
    property int pollGen: 0
    property string collectedText: ""
    property bool streamDone: false
    property bool exited: false
    property int lastExitCode: 0

    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        poll.collectedText = text
        poll.streamDone = true
        store._maybeFinalizePoll()
      }
    }
    onExited: function(exitCode) {
      poll.lastExitCode = exitCode
      poll.exited = true
      if (poll.pollGen !== store._pollGeneration && store._repollAfterCurrent) {
        store._repollAfterCurrent = false
        Qt.callLater(function() { store.refresh(false) })
        return
      }
      store._maybeFinalizePoll()
    }
  }

  property Process action: Process {
    id: action
    stdout: StdioCollector { id: actionOut; waitForEnd: true }
    stderr: StdioCollector { id: actionErr; waitForEnd: true }
    onExited: function(exitCode) {
      actionGuardTimer.stop()
      if (exitCode !== 0) {
        if (exitCode === 124) {
          store.actionTimedOut = true
          store.actionError = ""
        } else if (!store.actionTimedOut) {
          var raw = actionErr.text.trim() !== "" ? actionErr.text : actionOut.text
          var line = Model.parse("not json " + raw, 0, 0).error.replace(/^not json /, "")
          store.actionError = line === "" ? String(exitCode) : line
        }
      }
      store.refresh(true)
    }
  }

  // Belt-and-suspenders guard so a wedged CLI can never lock actionBusy forever.
  property Timer actionGuardTimer: Timer {
    id: actionGuardTimer
    interval: 12000
    repeat: false
    onTriggered: {
      if (action.running) {
        store.actionTimedOut = true
        store.actionError = ""
        action.running = false
      }
    }
  }

  property Timer timer: Timer {
    id: timer
    interval: store.activeIntervalMs
    running: false
    repeat: true
    onTriggered: store.refresh(false)
  }
}
