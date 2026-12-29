import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Ui

Panel {
  id: root
  moduleName: "io.github.calvincorreli.saunabar"
  ipcTarget: "io.github.calvincorreli.saunabar"
  manageIpc: false

  readonly property string backendPath: decodeURIComponent(String(Qt.resolvedUrl("saunabar-api.py")).replace(/^file:\/\//, ""))

  readonly property color foreground: bar ? bar.foreground : Color.foreground
  readonly property color background: bar ? bar.background : Color.background
  readonly property color accent: Color.accent
  readonly property color urgent: bar ? bar.urgent : Color.urgent
  readonly property color dim: Qt.darker(foreground, 1.55)
  readonly property color warmOrange: "#F07A22"
  readonly property color readyGreen: "#34C759"
  readonly property color opBlue: "#0D7AF0"
  readonly property string fontFamily: bar ? bar.fontFamily : Style.font.family

  // Settings (can also be toggled live inside the panel)
  property string tempUnitOverride: ""
  readonly property string tempUnit: tempUnitOverride !== "" ? tempUnitOverride : String(setting("temperatureUnit", "F"))
  readonly property int refreshIntervalSec: Math.max(30, Number(setting("refreshIntervalSec", 60)) || 60)
  property bool notifyWhenReady: setting("notifyWhenReady", true) !== false
  property bool notifyTenMinutesLeft: setting("notifyTenMinutesLeft", true) !== false
  property bool showLightControl: setting("showLightControl", true) !== false
  property bool showFanControl: setting("showFanControl", true) !== false

  // Live state
  property bool signedIn: false
  property string signedInEmail: ""
  property bool onePasswordAvailable: false
  property var devices: []
  property string selectedDeviceId: ""
  property bool loading: false
  property bool sendingCommand: false
  property bool signingIn: false
  property bool loadingOnePassword: false
  property var onePasswordMatches: []
  property string errorMessage: ""
  property bool showingSettings: false

  // Sign-in form inputs
  property string emailInput: ""
  property string passwordInput: ""

  // Notification latching per heating session
  property var notifiedReadyIds: ({})
  property var notifiedTenMinIds: ({})
  property var lastActiveIds: ({})
  property var manuallyStoppedIds: ({})

  readonly property var currentDevice: {
    if (!devices || devices.length === 0) return null
    for (var i = 0; i < devices.length; i++) {
      if (devices[i].id === selectedDeviceId) return devices[i]
    }
    return devices[0]
  }

  readonly property bool isSaunaActive: signedIn && currentDevice !== null && currentDevice.active === true
  readonly property bool showBarTemp: signedIn && currentDevice !== null && currentDevice.currentTempC !== null && currentDevice.currentTempC !== undefined
  readonly property string barTempLabel: showBarTemp ? formatTemp(currentDevice.currentTempC) : ""
  property int flameTick: 0

  Timer {
    interval: 260
    running: root.isSaunaActive
    repeat: true
    onTriggered: root.flameTick = (root.flameTick + 1) % 4
  }

  implicitWidth: (bar && bar.vertical) ? bar.barSize : button.slotSize
  implicitHeight: (bar && bar.vertical) ? button.slotSize : (bar ? bar.barSize : Style.bar.sizeHorizontal)

  function alpha(c, a) {
    return Qt.rgba(c.r, c.g, c.b, a)
  }

  function displayTemp(celsius) {
    if (celsius === null || celsius === undefined) return "--"
    var c = Number(celsius)
    if (!isFinite(c)) return "--"
    if (tempUnit === "C") return String(Math.round(c))
    return String(Math.round(c * 9.0 / 5.0 + 32.0))
  }

  function formatTemp(celsius) {
    return displayTemp(celsius) + "°" + tempUnit
  }

  function formatReadyTime(unixSec) {
    if (!unixSec) return ""
    var d = new Date(Number(unixSec) * 1000)
    return Qt.formatTime(d, "h:mm AP")
  }

  function formatHeatingRate(rateCPerMin) {
    if (rateCPerMin === null || rateCPerMin === undefined) return ""
    var r = Number(rateCPerMin)
    if (!isFinite(r) || r <= 0) return ""
    var val = (tempUnit === "F") ? (r * 9.0 / 5.0) : r
    return "+" + val.toFixed(1) + "°" + tempUnit + "/min"
  }

  function toggleUnit() {
    tempUnitOverride = (tempUnit === "F") ? "C" : "F"
  }

  function sendNotification(title, body) {
    if (!notifyProc.running) {
      notifyProc.command = ["notify-send", "-a", "SaunaBar", title, body]
      notifyProc.running = true
    }
  }

  function sendRestartableNotification(deviceId, title, body) {
    if (!notifyActionProc.running) {
      notifyActionProc.pendingDeviceId = String(deviceId)
      notifyActionProc.command = ["notify-send", "-a", "SaunaBar", "-A", "restart=Start Another Hour", title, body]
      notifyActionProc.running = true
    }
  }

  function evaluateNotifications(list) {
    if (!list) return
    var readyMap = Object.assign({}, notifiedReadyIds)
    var tenMap = Object.assign({}, notifiedTenMinIds)
    var activeMap = Object.assign({}, lastActiveIds)
    var manualMap = Object.assign({}, manuallyStoppedIds)
    for (var i = 0; i < list.length; i++) {
      var d = list[i]
      var wasActive = !!activeMap[d.id]
      activeMap[d.id] = !!d.active
      if (!d.active) {
        delete readyMap[d.id]
        delete tenMap[d.id]
        if (wasActive && notifyTenMinutesLeft && !manualMap[d.id]) {
          sendRestartableNotification(
            d.id,
            d.displayName + " Timer Ended",
            "The 60-minute cycle finished. Click \"Start Another Hour\" if you're still in the sauna."
          )
        }
        delete manualMap[d.id]
        continue
      }
      if (notifyWhenReady && d.isTargetReached && !readyMap[d.id]) {
        readyMap[d.id] = true
        var tempLabel = (d.currentTempC !== null && d.currentTempC !== undefined)
          ? formatTemp(d.currentTempC) : formatTemp(d.targetTempC)
        sendNotification(d.displayName + " is Ready", "Reached target temperature (" + tempLabel + ").")
      }
      if (notifyTenMinutesLeft && d.remainingTimeMinutes > 0 && d.remainingTimeMinutes <= 10 && !tenMap[d.id]) {
        tenMap[d.id] = true
        sendRestartableNotification(
          d.id,
          d.displayName + " — " + d.remainingTimeMinutes + " min left",
          "Auto-shutoff in " + d.remainingTimeMinutes + " min. Click \"Start Another Hour\" to reset the timer."
        )
      }
    }
    notifiedReadyIds = readyMap
    notifiedTenMinIds = tenMap
    lastActiveIds = activeMap
    manuallyStoppedIds = manualMap
  }

  function applyApiResponse(text) {
    var trimmed = String(text || "").trim()
    if (!trimmed) return
    var res = null
    try {
      res = JSON.parse(trimmed)
    } catch (e) {
      errorMessage = "Could not parse MyHarvia response."
      return
    }

    if (res.ok === false) {
      errorMessage = res.error || "MyHarvia request failed."
      if (res.authError === true && !signedIn) {
        signedIn = false
      }
      return
    }

    if (res.needsChoice === true && res.items) {
      onePasswordMatches = res.items
      errorMessage = ""
      return
    }

    errorMessage = ""
    onePasswordMatches = []
    if (res.onePasswordAvailable !== undefined) {
      onePasswordAvailable = !!res.onePasswordAvailable
    }
    if (res.signedIn !== undefined) {
      signedIn = !!res.signedIn
    }
    if (res.email !== undefined) {
      signedInEmail = String(res.email || "")
    }
    if (res.devices !== undefined) {
      devices = res.devices || []
      if (devices.length > 0) {
        var found = false
        for (var i = 0; i < devices.length; i++) {
          if (devices[i].id === selectedDeviceId) { found = true; break }
        }
        if (!found) selectedDeviceId = devices[0].id
      }
      evaluateNotifications(devices)
    }
    if (signedIn) {
      passwordInput = ""
    }
  }

  function refreshStatus() {
    if (statusProc.running) return
    loading = true
    statusProc.command = ["python3", root.backendPath, "status"]
    statusProc.running = true
  }

  function submitSignIn() {
    var em = emailInput.trim()
    if (!em || !passwordInput) {
      errorMessage = "Enter your MyHarvia email and password."
      return
    }
    if (signInProc.running) return
    signingIn = true
    errorMessage = ""
    signInProc.pendingPayload = JSON.stringify({ email: em, password: passwordInput }) + "\n"
    signInProc.command = ["python3", root.backendPath, "signin"]
    signInProc.running = true
  }

  function signInWithOnePassword(itemId, vaultId) {
    if (opProc.running) return
    loadingOnePassword = true
    errorMessage = ""
    var cmd = ["python3", root.backendPath, "op-signin"]
    if (itemId) {
      cmd.push(String(itemId))
      if (vaultId) cmd.push(String(vaultId))
    }
    opProc.command = cmd
    opProc.running = true
  }

  function signOut() {
    if (cmdProc.running) return
    showingSettings = false
    cmdProc.command = ["python3", root.backendPath, "signout"]
    cmdProc.running = true
  }

  function sendDeviceState(payloadObj, optimisticPatch) {
    var dev = currentDevice
    if (!dev || cmdProc.running) return

    // Optimistic local update
    if (optimisticPatch) {
      var updated = []
      for (var i = 0; i < devices.length; i++) {
        var item = Object.assign({}, devices[i])
        if (item.id === dev.id) {
          for (var k in optimisticPatch) item[k] = optimisticPatch[k]
        }
        updated.push(item)
      }
      devices = updated
    }

    sendingCommand = true
    errorMessage = ""
    cmdProc.command = ["python3", root.backendPath, "set", dev.id, JSON.stringify(payloadObj)]
    cmdProc.running = true
  }

  function togglePower() {
    var dev = currentDevice
    if (!dev) return
    var nextActive = !dev.active
    if (nextActive && dev.startBlockReason) {
      errorMessage = dev.startBlockReason
      return
    }
    var manualMap = Object.assign({}, manuallyStoppedIds)
    if (!nextActive) manualMap[dev.id] = true
    else delete manualMap[dev.id]
    manuallyStoppedIds = manualMap
    sendDeviceState({ active: nextActive ? 1 : 0 }, { active: nextActive })
  }

  function restartCycle(deviceId) {
    var id = deviceId || (currentDevice ? currentDevice.id : "")
    if (!id || cmdProc.running) return
    var manualMap = Object.assign({}, manuallyStoppedIds)
    manualMap[id] = true
    manuallyStoppedIds = manualMap
    var tenMap = Object.assign({}, notifiedTenMinIds)
    delete tenMap[id]
    notifiedTenMinIds = tenMap
    sendingCommand = true
    errorMessage = ""
    cmdProc.command = ["python3", root.backendPath, "restart", String(id)]
    cmdProc.running = true
  }

  function setTargetTempC(celsius) {
    var clamped = Math.max(40, Math.min(90, Math.round(celsius)))
    sendDeviceState({ targetTemp: clamped }, { targetTempC: clamped })
  }

  function stepTargetTemp(deltaDisplay) {
    var dev = currentDevice
    if (!dev) return
    var curC = Number(dev.targetTempC || 80)
    var nextC = curC
    if (tempUnit === "C") {
      nextC = curC + deltaDisplay
    } else {
      var curF = Math.round(curC * 9.0 / 5.0 + 32.0)
      nextC = Math.round(((curF + deltaDisplay) - 32.0) * 5.0 / 9.0)
      if (nextC === curC) nextC = curC + (deltaDisplay > 0 ? 1 : -1)
    }
    setTargetTempC(nextC)
  }

  function toggleLight() {
    var dev = currentDevice
    if (!dev) return
    var next = !dev.lightsOn
    sendDeviceState({ light: next ? 1 : 0 }, { lightsOn: next })
  }

  function toggleFan() {
    var dev = currentDevice
    if (!dev) return
    var next = !dev.fanOn
    sendDeviceState({ fan: next ? 1 : 0 }, { fanOn: next })
  }

  Component.onCompleted: refreshStatus()

  Timer {
    interval: (root.opened ? 15 : root.refreshIntervalSec) * 1000
    running: root.signedIn
    repeat: true
    onTriggered: root.refreshStatus()
  }

  Process {
    id: statusProc
    running: false
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        root.loading = false
        root.applyApiResponse(text)
      }
    }
    onExited: root.loading = false
  }

  Process {
    id: cmdProc
    running: false
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        root.sendingCommand = false
        root.applyApiResponse(text)
      }
    }
    onExited: root.sendingCommand = false
  }

  Process {
    id: signInProc
    property string pendingPayload: ""
    running: false
    stdinEnabled: true
    onRunningChanged: {
      if (running && pendingPayload !== "") {
        write(pendingPayload)
        pendingPayload = ""
      }
    }
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        root.signingIn = false
        root.applyApiResponse(text)
      }
    }
    onExited: root.signingIn = false
  }

  Process {
    id: opProc
    running: false
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        root.loadingOnePassword = false
        root.applyApiResponse(text)
      }
    }
    onExited: root.loadingOnePassword = false
  }

  Process {
    id: notifyProc
    running: false
  }

  Process {
    id: notifyActionProc
    property string pendingDeviceId: ""
    running: false
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        if (String(text || "").trim() === "restart" && notifyActionProc.pendingDeviceId !== "") {
          root.restartCycle(notifyActionProc.pendingDeviceId)
        }
        notifyActionProc.pendingDeviceId = ""
      }
    }
    onExited: notifyActionProc.pendingDeviceId = ""
  }

  IpcHandler {
    target: root.ipcTarget
    function open(): void { root.open() }
    function close(): void { root.close() }
    function show(): void { root.open() }
    function hide(): void { root.close() }
    function toggle(): void { root.toggle() }
    function refresh(): string { root.refreshStatus(); return "ok" }
  }

  // Bar widget button
  BarIconButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: "󰈸"
    labelText: !vertical ? root.barTempLabel : ""
    slotSize: Style.bar.iconSlot * (root.showBarTemp && !vertical ? 2.4 : 1)
    active: root.isSaunaActive
    foreground: root.isSaunaActive
      ? (["#FF3B1F", "#FF6B00", "#FFB300", "#FF521B"][root.flameTick % 4])
      : root.foreground
    tooltipText: root.currentDevice
      ? (root.currentDevice.displayName + (root.currentDevice.currentTempC !== null ? " • " + root.formatTemp(root.currentDevice.currentTempC) : ""))
      : "SaunaBar"
    onPressed: function(b) {
      if (b === Qt.RightButton) root.refreshStatus()
      else root.toggle()
    }
  }

  // Popup panel
  KeyboardPanel {
    id: panel
    anchorItem: button
    owner: root
    bar: root.bar
    open: root.opened
    focusTarget: keyCatcher
    contentWidth: panel.fittedContentWidth(Style.space(390))
    contentHeight: panel.fittedContentHeight(contentColumn.implicitHeight, Style.space(660))

    PanelKeyCatcher {
      id: keyCatcher
      anchors.fill: parent
      onCloseRequested: root.close()
      onTabRequested: function(direction) { root.switchPanel(direction) }

      Flickable {
        id: flick
        anchors.fill: parent
        contentWidth: width
        contentHeight: contentColumn.implicitHeight
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        flickableDirection: Flickable.VerticalFlick
        interactive: contentHeight > height
        ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

        Column {
          id: contentColumn
          width: flick.width
          spacing: Style.space(16)

          // =================================================================
          // SIGNED-OUT WELCOME SCREEN
          // =================================================================
          Column {
            visible: !root.signedIn
            width: parent.width
            spacing: Style.space(18)
            topPadding: Style.space(8)
            bottomPadding: Style.space(6)

            // Centered emblem + warm headline
            Column {
              width: parent.width
              spacing: Style.space(10)

              Rectangle {
                anchors.horizontalCenter: parent.horizontalCenter
                width: Style.space(56)
                height: Style.space(56)
                radius: Style.space(16)
                color: root.warmOrange

                Text {
                  anchors.centerIn: parent
                  text: "󰈸"
                  color: "#FFFFFF"
                  font.family: root.fontFamily
                  font.pixelSize: Style.space(28)
                }
              }

              Text {
                width: parent.width
                horizontalAlignment: Text.AlignHCenter
                text: "Welcome to SaunaBar."
                color: root.foreground
                font.family: root.fontFamily
                font.pixelSize: Style.space(22)
                font.bold: true
              }

              Text {
                width: parent.width
                horizontalAlignment: Text.AlignHCenter
                text: "Connect your MyHarvia account so you can warm up the sauna right from your bar."
                color: root.dim
                wrapMode: Text.WordWrap
                font.family: root.fontFamily
                font.pixelSize: Style.font.body
              }
            }

            // One-click 1Password sign-in
            Column {
              visible: root.onePasswordAvailable
              width: parent.width
              spacing: Style.space(10)

              Button {
                width: parent.width
                text: root.loadingOnePassword ? "Waiting for 1Password…" : "Sign in with 1Password"
                iconText: "󰌋"
                foreground: "#FFFFFF"
                background: root.opBlue
                accent: root.opBlue
                horizontalPadding: Style.space(16)
                verticalPadding: Style.space(11)
                fontSize: Style.font.subtitle
                enabled: !root.loadingOnePassword && !root.signingIn
                onClicked: root.signInWithOnePassword("", "")
              }

              // Multi-match 1Password picker
              Column {
                visible: root.onePasswordMatches.length > 0
                width: parent.width
                spacing: Style.space(6)

                Text {
                  text: "Which 1Password login is your sauna?"
                  color: root.dim
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.caption
                }

                Repeater {
                  model: root.onePasswordMatches
                  delegate: Button {
                    required property var modelData
                    width: parent.width
                    leftAlign: true
                    bordered: true
                    iconText: "󰌋"
                    text: modelData.title + (modelData.usernameHint ? "  (" + modelData.usernameHint + ")" : "")
                    horizontalPadding: Style.space(12)
                    verticalPadding: Style.space(9)
                    onClicked: root.signInWithOnePassword(modelData.id, modelData.vaultId)
                  }
                }
              }

              Row {
                width: parent.width
                spacing: Style.space(8)
                Rectangle {
                  width: (parent.width - orLabel.implicitWidth - Style.space(16)) / 2
                  height: 1
                  anchors.verticalCenter: parent.verticalCenter
                  color: root.alpha(root.foreground, 0.14)
                }
                Text {
                  id: orLabel
                  text: "or sign in with email"
                  color: root.dim
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.caption
                }
                Rectangle {
                  width: (parent.width - orLabel.implicitWidth - Style.space(16)) / 2
                  height: 1
                  anchors.verticalCenter: parent.verticalCenter
                  color: root.alpha(root.foreground, 0.14)
                }
              }
            }

            // Email & password form
            Column {
              width: parent.width
              spacing: Style.space(12)

              Column {
                width: parent.width
                spacing: Style.space(5)
                Text {
                  text: "MyHarvia email"
                  color: root.dim
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.caption
                  font.bold: true
                }
                TextField {
                  width: parent.width
                  text: root.emailInput
                  placeholderText: "you@example.com"
                  verticalPadding: Style.space(10)
                  horizontalPadding: Style.space(12)
                  onTextChanged: root.emailInput = text
                }
              }

              Column {
                width: parent.width
                spacing: Style.space(5)
                Text {
                  text: "Password"
                  color: root.dim
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.caption
                  font.bold: true
                }
                TextField {
                  width: parent.width
                  text: root.passwordInput
                  password: true
                  placeholderText: "Your MyHarvia password"
                  verticalPadding: Style.space(10)
                  horizontalPadding: Style.space(12)
                  onTextChanged: root.passwordInput = text
                  onAccepted: root.submitSignIn()
                }
              }

              Button {
                width: parent.width
                text: root.signingIn ? "Signing you in…" : "Sign in to MyHarvia"
                foreground: "#FFFFFF"
                background: root.warmOrange
                accent: root.warmOrange
                horizontalPadding: Style.space(16)
                verticalPadding: Style.space(11)
                fontSize: Style.font.subtitle
                enabled: !root.signingIn && !root.loadingOnePassword && root.emailInput.trim() !== "" && root.passwordInput !== ""
                onClicked: root.submitSignIn()
              }
            }

            // Error callout
            Rectangle {
              visible: root.errorMessage !== ""
              width: parent.width
              height: signInErrText.implicitHeight + Style.space(18)
              radius: Style.space(10)
              color: root.alpha(root.warmOrange, 0.16)

              Text {
                id: signInErrText
                anchors.fill: parent
                anchors.margins: Style.space(9)
                text: root.errorMessage
                color: root.foreground
                wrapMode: Text.WordWrap
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
              }
            }

            Text {
              width: parent.width
              horizontalAlignment: Text.AlignHCenter
              text: "Credentials are stored locally in ~/.config/saunabar (0600)."
              color: root.dim
              font.family: root.fontFamily
              font.pixelSize: Style.font.caption
            }
          }

          // =================================================================
          // SIGNED-IN DASHBOARD
          // =================================================================
          Column {
            visible: root.signedIn && !root.showingSettings
            width: parent.width
            spacing: Style.space(14)

            // Header bar
            RowLayout {
              width: parent.width
              spacing: Style.space(8)

              Text {
                Layout.fillWidth: true
                text: root.currentDevice ? root.currentDevice.displayName : "My Sauna"
                color: root.foreground
                font.family: root.fontFamily
                font.pixelSize: Style.space(17)
                font.bold: true
                elide: Text.ElideRight
              }

              Button {
                iconText: "󰑐"
                iconSpinning: root.loading
                tooltipText: "Refresh"
                onClicked: root.refreshStatus()
              }

              Button {
                iconText: "󰒓"
                tooltipText: "Settings"
                onClicked: root.showingSettings = true
              }
            }

            // Error banner
            Rectangle {
              visible: root.errorMessage !== ""
              width: parent.width
              height: dashErrText.implicitHeight + Style.space(16)
              radius: Style.space(10)
              color: root.alpha(root.urgent, 0.2)

              Text {
                id: dashErrText
                anchors.fill: parent
                anchors.margins: Style.space(8)
                text: root.errorMessage
                color: root.foreground
                wrapMode: Text.WordWrap
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
              }
            }

            // Device picker if multiple saunas
            Row {
              visible: root.devices.length > 1
              width: parent.width
              spacing: Style.space(6)
              Repeater {
                model: root.devices
                delegate: Button {
                  required property var modelData
                  text: modelData.displayName
                  bordered: true
                  selected: modelData.id === (root.currentDevice ? root.currentDevice.id : "")
                  onClicked: root.selectedDeviceId = modelData.id
                }
              }
            }

            // Hero temperature card
            Rectangle {
              visible: root.currentDevice !== null
              width: parent.width
              height: heroCol.implicitHeight + Style.space(28)
              radius: Style.space(12)
              readonly property color cardAccent: {
                if (!root.currentDevice || !root.currentDevice.active) return root.dim
                return root.currentDevice.isTargetReached ? root.readyGreen : root.warmOrange
              }
              color: root.currentDevice && root.currentDevice.active
                ? root.alpha(cardAccent, 0.12)
                : root.alpha(root.foreground, 0.05)
              border.width: 1
              border.color: root.currentDevice && root.currentDevice.active
                ? root.alpha(cardAccent, 0.35)
                : root.alpha(root.foreground, 0.08)

              Column {
                id: heroCol
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.margins: Style.space(14)
                spacing: Style.space(10)

                RowLayout {
                  width: parent.width

                  Column {
                    spacing: Style.space(2)
                    Text {
                      text: "CURRENT"
                      color: root.dim
                      font.family: root.fontFamily
                      font.pixelSize: Style.space(10)
                      font.bold: true
                      font.letterSpacing: 1
                    }
                    Text {
                      text: root.currentDevice ? root.formatTemp(root.currentDevice.currentTempC) : "--"
                      color: root.currentDevice && root.currentDevice.active ? root.foreground : root.dim
                      font.family: root.fontFamily
                      font.pixelSize: Style.space(40)
                      font.bold: true
                    }
                  }

                  Item { Layout.fillWidth: true }

                  Column {
                    Layout.alignment: Qt.AlignTop
                    spacing: Style.space(6)

                    Rectangle {
                      anchors.right: parent.right
                      width: statusPillText.implicitWidth + Style.space(18)
                      height: statusPillText.implicitHeight + Style.space(8)
                      radius: height / 2
                      readonly property color pillColor: {
                        if (!root.currentDevice || !root.currentDevice.active) return root.dim
                        return root.currentDevice.isTargetReached ? root.readyGreen : root.warmOrange
                      }
                      color: root.alpha(pillColor, 0.2)

                      Text {
                        id: statusPillText
                        anchors.centerIn: parent
                        text: {
                          var d = root.currentDevice
                          if (!d) return "Off"
                          if (d.active) return d.isTargetReached ? "󰄬 Ready" : "󰈸 Heating"
                          if (d.doorOpen === true) return "󰠚 Door Open"
                          if (d.remoteStartAllowed === false) return "󰌾 Not Armed"
                          return "Off"
                        }
                        color: {
                          if (!root.currentDevice || !root.currentDevice.active) return root.foreground
                          return root.currentDevice.isTargetReached ? root.readyGreen : root.warmOrange
                        }
                        font.family: root.fontFamily
                        font.pixelSize: Style.font.caption
                        font.bold: true
                      }
                    }

                    Text {
                      anchors.right: parent.right
                      visible: root.currentDevice !== null && root.currentDevice.active && root.currentDevice.remainingTimeMinutes > 0
                      text: root.currentDevice ? ("󰔟 " + root.currentDevice.remainingTimeMinutes + " min left") : ""
                      color: (root.currentDevice && root.currentDevice.remainingTimeMinutes <= 10) ? root.warmOrange : root.dim
                      font.family: root.fontFamily
                      font.pixelSize: Style.font.caption
                    }
                  }
                }

                // Heat-up progress bar
                Rectangle {
                  visible: root.currentDevice !== null && root.currentDevice.active && root.currentDevice.currentTempC !== null
                  width: parent.width
                  height: Style.space(6)
                  radius: height / 2
                  color: root.alpha(root.foreground, 0.12)

                  Rectangle {
                    height: parent.height
                    radius: height / 2
                    color: (root.currentDevice && root.currentDevice.isTargetReached) ? root.readyGreen : root.warmOrange
                    width: {
                      var d = root.currentDevice
                      if (!d || d.currentTempC === null || d.currentTempC === undefined) return 0
                      var pct = Math.max(0, Math.min(1, (Number(d.currentTempC) - 20.0) / Math.max(1.0, Number(d.targetTempC || 80) - 20.0)))
                      return Math.max(Style.space(8), parent.width * pct)
                    }
                  }
                }

                // Estimated ready time based on measured heating rate
                RowLayout {
                  visible: root.currentDevice !== null && root.currentDevice.active && !root.currentDevice.isTargetReached
                  width: parent.width
                  spacing: Style.space(6)

                  Text {
                    text: {
                      var d = root.currentDevice
                      if (d && d.estimatedMinutesToReady && d.estimatedReadyAt) {
                        return "󰥔 Ready ~" + root.formatReadyTime(d.estimatedReadyAt) + " (~" + d.estimatedMinutesToReady + " min)"
                      }
                      return "󰥔 Estimating ready time…"
                    }
                    color: (root.currentDevice && root.currentDevice.estimatedMinutesToReady) ? root.foreground : root.dim
                    font.family: root.fontFamily
                    font.pixelSize: Style.font.caption
                    font.bold: !!(root.currentDevice && root.currentDevice.estimatedMinutesToReady)
                  }

                  Item { Layout.fillWidth: true }

                  Text {
                    visible: !!(root.currentDevice && root.currentDevice.heatingRateCPerMin)
                    text: root.currentDevice ? root.formatHeatingRate(root.currentDevice.heatingRateCPerMin) : ""
                    color: root.dim
                    font.family: root.fontFamily
                    font.pixelSize: Style.font.caption
                  }
                }
              }
            }

            // UL / door safety warning banner
            Rectangle {
              visible: root.currentDevice !== null && !root.currentDevice.active && !!root.currentDevice.startBlockReason
              width: parent.width
              height: safetyText.implicitHeight + Style.space(18)
              radius: Style.space(10)
              color: root.alpha(root.warmOrange, 0.14)

              Text {
                id: safetyText
                anchors.fill: parent
                anchors.margins: Style.space(9)
                text: (root.currentDevice && root.currentDevice.startBlockReason) ? root.currentDevice.startBlockReason : ""
                color: root.foreground
                wrapMode: Text.WordWrap
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
              }
            }

            // Primary Start / Stop button + Restart (+60m) when <= 15 min remain
            Column {
              visible: root.currentDevice !== null
              width: parent.width
              spacing: Style.space(8)

              Button {
                width: parent.width
                readonly property bool blocked: root.currentDevice !== null && !root.currentDevice.active && !!root.currentDevice.startBlockReason
                text: root.sendingCommand
                  ? "Sending…"
                  : ((root.currentDevice && root.currentDevice.active) ? "Turn Off Sauna" : "Start Heating")
                iconText: (root.currentDevice && root.currentDevice.active) ? "󰐥" : "󰈸"
                foreground: "#FFFFFF"
                background: (root.currentDevice && root.currentDevice.active) ? root.urgent : root.warmOrange
                accent: (root.currentDevice && root.currentDevice.active) ? root.urgent : root.warmOrange
                fontSize: Style.font.subtitle
                horizontalPadding: Style.space(16)
                verticalPadding: Style.space(12)
                enabled: !root.sendingCommand && !blocked
                opacity: enabled ? 1.0 : 0.45
                onClicked: root.togglePower()
              }

              Button {
                visible: root.currentDevice !== null && root.currentDevice.active && root.currentDevice.remainingTimeMinutes > 0 && root.currentDevice.remainingTimeMinutes <= 15
                width: parent.width
                bordered: true
                iconText: "󰑐"
                text: "Start Another Hour"
                foreground: root.warmOrange
                accent: root.warmOrange
                horizontalPadding: Style.space(14)
                verticalPadding: Style.space(9)
                enabled: !root.sendingCommand
                onClicked: root.restartCycle(root.currentDevice ? root.currentDevice.id : "")
              }
            }

            // Target temperature card
            Rectangle {
              visible: root.currentDevice !== null
              width: parent.width
              height: targetCol.implicitHeight + Style.space(28)
              radius: Style.space(12)
              color: root.alpha(root.foreground, 0.05)

              Column {
                id: targetCol
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.margins: Style.space(14)
                spacing: Style.space(12)

                RowLayout {
                  width: parent.width
                  Text {
                    text: "Target Temperature"
                    color: root.foreground
                    font.family: root.fontFamily
                    font.pixelSize: Style.font.body
                    font.bold: true
                  }
                  Item { Layout.fillWidth: true }
                  Button {
                    text: "−"
                    bordered: true
                    horizontalPadding: Style.space(10)
                    verticalPadding: Style.space(4)
                    onClicked: root.stepTargetTemp(-1)
                  }
                  Text {
                    text: root.currentDevice ? root.formatTemp(root.currentDevice.targetTempC) : "--"
                    color: root.foreground
                    font.family: root.fontFamily
                    font.pixelSize: Style.space(17)
                    font.bold: true
                    horizontalAlignment: Text.AlignHCenter
                    Layout.minimumWidth: Style.space(54)
                  }
                  Button {
                    text: "+"
                    bordered: true
                    horizontalPadding: Style.space(10)
                    verticalPadding: Style.space(4)
                    onClicked: root.stepTargetTemp(1)
                  }
                }

                PanelSlider {
                  width: parent.width
                  bar: root.bar
                  minimum: 40
                  maximum: 90
                  step: 1
                  integer: true
                  value: root.currentDevice ? Number(root.currentDevice.targetTempC || 80) : 80
                  fillColor: root.warmOrange
                  knobColor: root.warmOrange
                  onReleased: function(v) { root.setTargetTempC(v) }
                }

                RowLayout {
                  width: parent.width
                  spacing: Style.space(8)
                  Repeater {
                    model: [74, 82, 90]
                    delegate: Button {
                      required property int modelData
                      Layout.fillWidth: true
                      bordered: true
                      selected: root.currentDevice !== null && Math.abs(Number(root.currentDevice.targetTempC || 0) - modelData) <= 1
                      text: root.formatTemp(modelData)
                      verticalPadding: Style.space(7)
                      onClicked: root.setTargetTempC(modelData)
                    }
                  }
                }
              }
            }

            // Light / Fan row
            RowLayout {
              readonly property bool showLight: root.showLightControl
              readonly property bool showFan: root.showFanControl && root.currentDevice !== null && root.currentDevice.hasFan === true
              visible: root.currentDevice !== null && (showLight || showFan)
              width: parent.width
              spacing: Style.space(8)

              Button {
                visible: parent.showLight
                Layout.fillWidth: true
                bordered: true
                selected: root.currentDevice !== null && root.currentDevice.lightsOn === true
                iconText: (root.currentDevice && root.currentDevice.lightsOn) ? "󰌵" : "󰌶"
                text: "Light  •  " + ((root.currentDevice && root.currentDevice.lightsOn) ? "On" : "Off")
                verticalPadding: Style.space(10)
                onClicked: root.toggleLight()
              }

              Button {
                visible: parent.showFan
                Layout.fillWidth: true
                bordered: true
                selected: root.currentDevice !== null && root.currentDevice.fanOn === true
                iconText: "󰈐"
                text: "Fan  •  " + ((root.currentDevice && root.currentDevice.fanOn) ? "On" : "Off")
                verticalPadding: Style.space(10)
                onClicked: root.toggleFan()
              }
            }

            PanelSeparator { width: parent.width }

            // Footer
            RowLayout {
              width: parent.width
              Text {
                text: root.signedInEmail
                color: root.dim
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
                elide: Text.ElideRight
                Layout.fillWidth: true
              }
              Button {
                text: "°" + root.tempUnit
                bordered: true
                horizontalPadding: Style.space(10)
                verticalPadding: Style.space(4)
                tooltipText: "Switch °F / °C"
                onClicked: root.toggleUnit()
              }
            }
          }

          // =================================================================
          // SETTINGS VIEW
          // =================================================================
          Column {
            visible: root.signedIn && root.showingSettings
            width: parent.width
            spacing: Style.space(16)

            RowLayout {
              width: parent.width
              Button {
                iconText: "󰅁"
                text: "Back"
                foreground: root.warmOrange
                onClicked: root.showingSettings = false
              }
              Item { Layout.fillWidth: true }
              Text {
                text: "Settings"
                color: root.foreground
                font.family: root.fontFamily
                font.pixelSize: Style.space(16)
                font.bold: true
              }
              Item { Layout.fillWidth: true }
              Item { width: Style.space(56); height: 1 }
            }

            // Preferences card
            Column {
              width: parent.width
              spacing: Style.space(8)

              RowLayout {
                width: parent.width
                Text {
                  text: "Temperature unit"
                  color: root.foreground
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.subtitle
                }
                Item { Layout.fillWidth: true }
                Row {
                  spacing: Style.space(6)
                  Button {
                    text: "°F"
                    bordered: true
                    selected: root.tempUnit === "F"
                    horizontalPadding: Style.space(14)
                    verticalPadding: Style.space(6)
                    onClicked: root.tempUnitOverride = "F"
                  }
                  Button {
                    text: "°C"
                    bordered: true
                    selected: root.tempUnit === "C"
                    horizontalPadding: Style.space(14)
                    verticalPadding: Style.space(6)
                    onClicked: root.tempUnitOverride = "C"
                  }
                }
              }

              Toggle {
                width: parent.width
                label: "Notify when ready"
                description: "Alert when the sauna reaches target temperature"
                checked: root.notifyWhenReady
                onClicked: root.notifyWhenReady = !root.notifyWhenReady
              }

              Toggle {
                width: parent.width
                label: "10-minute warning"
                description: "Alert before the 1-hour auto-shutoff"
                checked: root.notifyTenMinutesLeft
                onClicked: root.notifyTenMinutesLeft = !root.notifyTenMinutesLeft
              }

              Toggle {
                width: parent.width
                label: "Show light control"
                description: "Display cabin light toggle on the dashboard"
                checked: root.showLightControl
                onClicked: root.showLightControl = !root.showLightControl
              }

              Toggle {
                width: parent.width
                label: "Show fan control"
                description: "Display ventilation fan toggle when available"
                checked: root.showFanControl
                onClicked: root.showFanControl = !root.showFanControl
              }
            }

            // Diagnostics
            Column {
              visible: root.currentDevice !== null
              width: parent.width
              spacing: Style.space(6)

              Text {
                text: "Sauna Diagnostics"
                color: root.dim
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
                font.bold: true
              }

              Rectangle {
                width: parent.width
                height: diagCol.implicitHeight + Style.space(20)
                radius: Style.space(10)
                color: root.alpha(root.foreground, 0.05)

                Column {
                  id: diagCol
                  anchors.left: parent.left
                  anchors.right: parent.right
                  anchors.top: parent.top
                  anchors.margins: Style.space(10)
                  spacing: Style.space(5)

                  Repeater {
                    model: {
                      var d = root.currentDevice
                      if (!d) return []
                      var rows = [{ k: "Device ID", v: d.id }]
                      if (d.firmwareVersion) rows.push({ k: "Firmware", v: String(d.firmwareVersion) })
                      if (d.wifiRSSI !== null && d.wifiRSSI !== undefined) rows.push({ k: "Wi-Fi Signal", v: d.wifiRSSI + " dBm" })
                      if (d.statusHex) rows.push({ k: "Status Bits", v: d.statusHex })
                      if (d.remoteStartAllowed !== null && d.remoteStartAllowed !== undefined) rows.push({ k: "Remote Armed", v: d.remoteStartAllowed ? "Yes" : "No" })
                      if (d.doorOpen !== null && d.doorOpen !== undefined) rows.push({ k: "Door Contact", v: d.doorOpen ? "Open" : "Closed" })
                      return rows
                    }
                    delegate: RowLayout {
                      required property var modelData
                      width: parent.width
                      Text {
                        text: modelData.k
                        color: root.dim
                        font.family: root.fontFamily
                        font.pixelSize: Style.font.caption
                      }
                      Item { Layout.fillWidth: true }
                      Text {
                        text: modelData.v
                        color: root.foreground
                        font.family: root.fontFamily
                        font.pixelSize: Style.font.caption
                      }
                    }
                  }
                }
              }
            }

            PanelSeparator { width: parent.width }

            // Account & Sign Out
            RowLayout {
              width: parent.width
              Column {
                Layout.fillWidth: true
                spacing: Style.space(2)
                Text {
                  text: "MyHarvia Account"
                  color: root.dim
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.caption
                }
                Text {
                  text: root.signedInEmail
                  color: root.foreground
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.body
                  elide: Text.ElideRight
                  width: parent.width
                }
              }
              Button {
                text: "Sign Out"
                bordered: true
                foreground: root.urgent
                onClicked: root.signOut()
              }
            }
          }
        }
      }
    }
  }
}
