import Cocoa
import Carbon
import ServiceManagement

// A background menu bar app otherwise gets success even while the arrow stays visible.
func enableBackgroundCursor() -> Bool {
  let handle = dlopen(nil, 0)
  guard let get = dlsym(handle, "CGSMainConnectionID"),
    let set = dlsym(handle, "CGSSetConnectionProperty")
  else { return false }
  let id = unsafeBitCast(get, to: (@convention(c) () -> Int32).self)()
  let property = unsafeBitCast(
    set, to: (@convention(c) (Int32, Int32, CFString, CFTypeRef) -> Int32).self)
  return property(id, id, "SetsCursorInBackground" as CFString, kCFBooleanTrue) == 0
}

// Inspect only the sender of mouse input. A running remote application by
// itself is not evidence that a person is controlling this Mac.
struct RemoteInput {
  private var lastPID: pid_t = -1
  private var lastName = ""
  private var remoteSender = false
  private(set) var awaitingInput = true
  private var lastRemote = -Double.infinity
  private var uuOverlay = false
  private(set) var active = false

  static func isRemote(_ name: String) -> Bool {
    let source = name.lowercased()
    let names = [
      "uuremoteserver", "uuremoteservice", "uuremote", "sunlogin", "rustdesk",
      "todesk", "teamviewer", "anydesk", "screensharingd", "screensharingagent",
      "ardagent", "remoting_host", "parsecd", "splashtop", "srserver", "jumpdesktopconnect",
    ]
    return names.contains { source.hasPrefix($0) }
  }

  mutating func inspect(_ event: NSEvent) {
    guard let cg = event.cgEvent else { return }
    let pid = pid_t(truncatingIfNeeded: cg.getIntegerValueField(.eventSourceUnixProcessID))
    if lastPID != pid {
      lastPID = pid
      lastName = ""
      if pid > 0 {
        var buffer = [CChar](repeating: 0, count: 1024)
        let count = proc_name(pid, &buffer, UInt32(buffer.count))
        if count > 0 {
          lastName = String(cString: buffer)
        } else {
          lastName =
            NSRunningApplication(processIdentifier: pid)?.executableURL?.lastPathComponent ?? ""
        }
      }
      remoteSender = pid > 0 && Self.isRemote(lastName)
    }
    let hardware =
      !remoteSender && (active || awaitingInput)
      && (pid == 0 || lastName == "WindowServer"
        || CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: .mouseMoved) < 0.1)
      && (event.type == .mouseMoved || event.type == .leftMouseDragged)
      && (event.deltaX != 0 || event.deltaY != 0)
    input(remote: remoteSender, local: hardware, now: event.timestamp)
  }

  mutating func input(remote: Bool, local: Bool, now: TimeInterval) {
    if remote || local { awaitingInput = false }
    if remote {
      active = true
      lastRemote = now
    } else if local && now - lastRemote > 0.5 {
      active = false
    }
  }

  // UU's host overlay appears on connection, even before the first mouse event.
  // Only react to its rising edge so a physical mouse can take over again.
  mutating func checkUU() {
    guard
      let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], 0)
        as? [[String: Any]]
    else { return }
    let present = windows.contains { w in
      guard w[kCGWindowOwnerName as String] as? String == "UURemoteServer",
        let level = w[kCGWindowLayer as String] as? Int,
        level >= Int(CGWindowLevelForKey(.cursorWindow)),
        let bounds = w[kCGWindowBounds as String] as? [String: CGFloat],
        let width = bounds["Width"], let height = bounds["Height"]
      else { return false }
      return NSScreen.screens.contains {
        width >= $0.frame.width - 1 && height >= $0.frame.height - 1
      }
    }
    if present && !uuOverlay { active = true }
    uuOverlay = present
  }
}

func overlay(_ rect: NSRect, level: Int) -> NSPanel {
  let panel = NSPanel(
    contentRect: rect, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered,
    defer: false)
  panel.backgroundColor = .clear
  panel.isOpaque = false
  panel.hasShadow = false
  panel.hidesOnDeactivate = false
  panel.ignoresMouseEvents = true
  panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
  panel.level = .init(rawValue: Int(CGWindowLevelForKey(.cursorWindow)) + level)
  panel.animationBehavior = .none
  return panel
}

final class ClickMarker: NSView {
  var style: Pointer = .ring { didSet { needsDisplay = true } }
  override func draw(_ dirtyRect: NSRect) {
    if style == .ring {
      let outer = bounds.insetBy(dx: 4, dy: 4)
      NSColor.white.setFill()
      NSBezierPath(ovalIn: outer).fill()
      NSColor(srgbRed: 5 / 255, green: 5 / 255, blue: 5 / 255, alpha: 1).setFill()
      NSBezierPath(ovalIn: outer.insetBy(dx: 3, dy: 3)).fill()
      return
    }
    let red = NSColor(srgbRed: 1, green: 0.045, blue: 0.08, alpha: 1)
    NSGradient(starting: red.withAlphaComponent(0.8), ending: red.withAlphaComponent(0))!
      .draw(in: NSBezierPath(ovalIn: bounds), relativeCenterPosition: .zero)
    NSColor.white.setFill()
    NSBezierPath(ovalIn: bounds.insetBy(dx: 7, dy: 7)).fill()
    red.setFill()
    NSBezierPath(ovalIn: bounds.insetBy(dx: 8.5, dy: 8.5)).fill()
    NSColor.white.withAlphaComponent(0.85).setFill()
    NSBezierPath(ovalIn: bounds.insetBy(dx: 11, dy: 11)).fill()
  }
}

enum Pointer: String, CaseIterable {
  case ring = "黑色圆点（白边）"
  case laser = "激光红点"
  case system = "系统指针"
  case both = "系统指针和红点"

  var title: String {
    switch self {
    case .ring: localized(rawValue, "Black Dot (White Outline)")
    case .laser: localized(rawValue, "Laser Dot")
    case .system: localized(rawValue, "System Pointer")
    case .both: localized(rawValue, "System Pointer and Laser Dot")
    }
  }
}

final class App: NSObject, NSApplicationDelegate {
  let defaults = UserDefaults.standard
  let status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
  let dot = overlay(NSRect(x: 0, y: 0, width: 24, height: 24), level: 0)
  var overlays = [DisplayOverlay]()
  var activeDisplay = 0
  var panel: NSPanel { overlays[activeDisplay].panel }
  let motion = Motion()
  let volume = OutputVolume()
  let sounds = PetSounds()
  var remote = RemoteInput()
  lazy var supported = enableBackgroundCursor()
  let visible = dlsym(dlopen(nil, 0), "CGCursorIsVisible").map {
    unsafeBitCast($0, to: (@convention(c) () -> Bool).self)
  }
  var hidden = false, paused = false, sleeping = false, turning = false
  var fullscreenIdleHidden = false
  var fullscreenFadeTimer: Timer?
  var fullscreenFadeStarted = 0.0, fullscreenFade = 1.0
  let fullscreenFadeDuration = 0.45
  var dragging = false, blocked = false
  var pressOrigin: NSPoint?
  var desktopFrame: NSRect?
  var monitors = [Any]()
  var clock: CADisplayLink?
  var sleepTimer: Timer?, sessionTimer: Timer?, updateTimer: Timer?
  var checkingUpdate = false
  var shortcutRef: EventHotKeyRef?
  var shortcutHandler: EventHandlerRef?
  var shortcutAttempted = false
  var settings: NSWindow?
  var lastFrame = 0.0, statsStart = 0.0, worst = 0.0
  var frames = 0
  var lastPosition: NSPoint?
  var activeUntil = 0.0
  var lastMouseActivity = 0.0
  func mouseActivity() {
    activeUntil = now + 0.5
    lastMouseActivity = now
    cancelFullscreenFade()
    if fullscreenIdleHidden {
      fullscreenIdleHidden = false
      clock?.isPaused = false
      wake()
      drawFrame()
    }
    wake()
  }
  var pet: Pet { Pet.all.first { $0.key == defaults.string(forKey: "coat") } ?? Pet.all[0] }
  var pointer: Pointer { Pointer(rawValue: defaults.string(forKey: "pointer") ?? "") ?? .laser }
  var frameCap: Int {
    if args.contains("--save-power") { return 30 }
    if args.contains("--low-power") { return 60 }
    let saved = defaults.integer(forKey: "frameCap")
    return [30, 60, 120].contains(saved) ? saved : 120
  }
  var keepPointer: Bool {
    pointer == .system || pointer == .both || remote.active || remote.awaitingInput || blocked
  }
  var soundEnabled: Bool { defaults.bool(forKey: "sounds") && !testing }
  let args = CommandLine.arguments
  var testing: Bool {
    args.contains("--self-test") || args.contains("--benchmark-drag")
      || args.contains("--benchmark")
  }
  var now: Double { ProcessInfo.processInfo.systemUptime }

  func applicationDidFinishLaunching(_ note: Notification) {
    if defaults.object(forKey: "frameCap") == nil {
      defaults.set(defaults.bool(forKey: "lowPower") ? 60 : 120, forKey: "frameCap")
    }
    defaults.register(defaults: [
      "coat": "black", "scale": 0.78, "sounds": true, "opacity": 1.0,
      "showIcon": true, "hideInFullscreen": true,
      "pointer": defaults.bool(forKey: "keepPointer")
        ? Pointer.both.rawValue : Pointer.ring.rawValue,
    ])
    updateLanguage()
    lastMouseActivity = now
    dot.contentView = ClickMarker(frame: dot.contentView!.bounds)
    remote.checkUU()
    NotificationCenter.default.addObserver(
      self, selector: #selector(visibilityChanged),
      name: NSWindow.didChangeOcclusionStateNotification, object: dot)
    // A separate guard runs even when the display link is asleep or suppressed.
    sessionTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
      self?.guardSession()
    }
    let mask: NSEvent.EventTypeMask = [
      .mouseMoved, .leftMouseDown, .leftMouseDragged, .leftMouseUp,
      .rightMouseDown, .otherMouseDown, .scrollWheel, .rightMouseDragged, .otherMouseDragged,
    ]
    if let global = NSEvent.addGlobalMonitorForEvents(
      matching: mask, handler: { [weak self] e in self?.event(e) })
    {
      monitors.append(global)
    }
    if let local = NSEvent.addLocalMonitorForEvents(
      matching: mask,
      handler: { [weak self] e in
        self?.event(e)
        return e
      })
    {
      monitors.append(local)
    }
    volume.silence = { [weak self] in self?.sounds.stop() }
    volume.changed = { [weak self] up in
      guard let self, !self.paused, !self.dragging, !self.testing else { return }
      self.wake()
      self.drawFrame(up ? "up" : "down")
    }
    volume.start()
    if args.contains("--benchmark-drag") { activeUntil = now + 5 }
    apply()
    if !testing {
      registerPauseShortcut()
      scheduleUpdates()
    }
    if !status.isVisible && !testing && !openedAtLogin { openSettings() }
    if args.contains("--self-test") {
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { self.selfTest() }
    }
  }

  var openedAtLogin: Bool {
    let event = NSAppleEventManager.shared().currentAppleEvent
    return event?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue
      == keyAELaunchedAsLogInItem
  }

  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool
  {
    openSettings()
    return true
  }

  func applicationDidChangeScreenParameters(_ notification: Notification) {
    cancelFullscreenFade()
    clearDisplays()
    fullscreenIdleHidden = false
    if !paused {
      wake()
      drawFrame()
    }
  }

  func applicationWillTerminate(_ note: Notification) {
    paused = true
    if let shortcutRef { UnregisterEventHotKey(shortcutRef) }
    if let shortcutHandler { RemoveEventHandler(shortcutHandler) }
    NotificationCenter.default.removeObserver(self)
    sessionTimer?.invalidate()
    updateTimer?.invalidate()
    clock?.invalidate()
    volume.stop()
    monitors.forEach(NSEvent.removeMonitor)
    restore()
  }

  var nextUU = 0.0
  var nextFullscreenCheck = 0.0
  func cancelFullscreenFade() {
    fullscreenFadeTimer?.invalidate()
    fullscreenFadeTimer = nil
    if fullscreenFade != 1 {
      fullscreenFade = 1
      applyOpacity()
    }
  }
  func beginFullscreenIdleFade() {
    guard fullscreenFadeTimer == nil, !fullscreenIdleHidden else { return }
    fullscreenFadeStarted = now
    let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
      self?.updateFullscreenFade()
    }
    fullscreenFadeTimer = timer
    RunLoop.main.add(timer, forMode: .common)
  }
  func updateFullscreenFade(at time: Double? = nil) {
    guard fullscreenFadeTimer != nil else { return }
    let progress = min(1, max(0, ((time ?? now) - fullscreenFadeStarted) / fullscreenFadeDuration))
    if progress >= 1 {
      hideForFullscreenIdle()
    } else {
      fullscreenFade = max(0.02, 1 - progress)
      applyOpacity()
    }
  }
  func fullscreenContentVisible() -> Bool {
    guard settings?.isVisible != true,
      let front = NSWorkspace.shared.frontmostApplication,
      front.processIdentifier != getpid(),
      let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], 0)
        as? [[String: Any]]
    else { return false }
    return windows.contains { window in
      guard (window[kCGWindowOwnerPID as String] as? Int) == Int(front.processIdentifier),
        (window[kCGWindowLayer as String] as? Int) == 0,
        let bounds = window[kCGWindowBounds as String] as? [String: CGFloat],
        let width = bounds["Width"], let height = bounds["Height"]
      else { return false }
      return NSScreen.screens.contains {
        width >= $0.frame.width - 2 && height >= $0.frame.height - 2
      }
    }
  }
  func hideForFullscreenIdle() {
    fullscreenFadeTimer?.invalidate()
    fullscreenFadeTimer = nil
    fullscreenIdleHidden = true
    clock?.isPaused = true
    sleepTimer?.invalidate()
    sleepTimer = nil
    overlays.forEach { $0.hide() }
    dot.orderOut(nil)
    fullscreenFade = 1
    applyOpacity()
    visibilityChanged()
  }
  func guardSession() {
    guard !paused else { return }
    if now >= nextUU {
      nextUU = now + 2
      let before = remote.active
      if !NSRunningApplication.runningApplications(withBundleIdentifier: "com.netease.uuremote")
        .isEmpty
      {
        remote.checkUU()
      }
      if before != remote.active { menu() }
    }
    if !testing && (sleeping || fullscreenIdleHidden || fullscreenFadeTimer != nil)
      && NSEvent.mouseLocation != lastPosition
    {
      mouseActivity()
    }
    if fullscreenIdleHidden {
      if now >= nextFullscreenCheck {
        nextFullscreenCheck = now + 1
        if !fullscreenContentVisible() { mouseActivity() }
      }
    } else if fullscreenFadeTimer != nil {
      if !defaults.bool(forKey: "hideInFullscreen") || dragging || remote.active
        || remote.awaitingInput || !fullscreenContentVisible()
      {
        mouseActivity()
      }
    } else if !testing && defaults.bool(forKey: "hideInFullscreen") && !dragging
      && !remote.active && !remote.awaitingInput && now - lastMouseActivity >= 2
      && now >= nextFullscreenCheck
    {
      nextFullscreenCheck = now + 1
      if fullscreenContentVisible() { beginFullscreenIdleFade() }
    }
    visibilityChanged()
  }

  // Hide the real arrow only while the replacement itself is visible.
  // During a drag the animal is the replacement. Never wait for a new frame
  // to give the pointer back when WindowServer suppresses our windows.
  @objc func visibilityChanged() {
    guard !paused, !overlays.isEmpty else {
      releaseCursor()
      return
    }
    if fullscreenIdleHidden {
      if pointer == .system || pointer == .both || remote.active || remote.awaitingInput
        || testing || !supported {
        releaseCursor()
      } else {
        if hidden && visible?() == true { releaseCursor() }
        if !hidden { hidden = CGDisplayHideCursor(0) == .success }
      }
      return
    }
    let replacement = dragging ? panel : dot
    blocked =
      !panel.isVisible || !replacement.isVisible || !replacement.occlusionState.contains(.visible)
      || !panel.occlusionState.contains(.visible)
    if keepPointer || testing {
      releaseCursor()
      return
    }
    guard supported else { return }
    if hidden && visible?() == true { releaseCursor() }
    if !hidden { hidden = CGDisplayHideCursor(0) == .success }
  }
  func releaseCursor() {
    if hidden {
      CGDisplayShowCursor(0)
      hidden = false
    }
  }

  func configureRate() {
    let cap = Float(frameCap)
    // Display links on some screens do not deliver callbacks with a 30 FPS range.
    // Request 60 FPS and skip alternate callbacks for the 30 FPS mode.
    let displayCap = max(cap, 60)
    clock?.preferredFrameRateRange = CAFrameRateRange(
      minimum: 60, maximum: displayCap, preferred: displayCap)
    clock?.isPaused = paused || sleeping
    statsStart = 0
    frames = 0
    worst = 0
  }
  func sleep() {
    guard !sleeping, !paused else { return }
    sleeping = true
    configureRate()
    let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in self?.drawFrame() }
    sleepTimer = timer
    RunLoop.main.add(timer, forMode: .common)
  }
  func wake() {
    guard sleeping else { return }
    sleepTimer?.invalidate()
    sleepTimer = nil
    sleeping = false
    configureRate()
  }

  func apply() {
    if (fullscreenIdleHidden || fullscreenFadeTimer != nil)
      && !defaults.bool(forKey: "hideInFullscreen") { mouseActivity() }
    status.isVisible = defaults.bool(forKey: "showIcon")
    (dot.contentView as? ClickMarker)?.style = pointer
    applyOpacity()
    if !soundEnabled { sounds.stop() }
    configureRate()
    if !paused {
      wake()
      drawFrame()
    }
    menu()
  }

  @objc func toggle() {
    paused.toggle()
    if paused {
      restore()
    } else {
      remote.checkUU()
      apply()
    }
    menu()
    refreshSettings()
  }

  func registerPauseShortcut() {
    shortcutAttempted = true
    var event = EventTypeSpec(eventClass: OSType(kEventClassKeyboard),
      eventKind: UInt32(kEventHotKeyPressed))
    let callback: EventHandlerUPP = { _, _, userData in
      guard let userData else { return OSStatus(eventNotHandledErr) }
      Unmanaged<App>.fromOpaque(userData).takeUnretainedValue().toggle()
      return noErr
    }
    let handlerStatus = InstallEventHandler(GetApplicationEventTarget(), callback, 1, &event,
      Unmanaged.passUnretained(self).toOpaque(), &shortcutHandler)
    guard handlerStatus == noErr else {
      NSLog("CatCursor shortcut handler failed: %d", handlerStatus)
      menu()
      return
    }
    let id = EventHotKeyID(signature: 0x43415443, id: 1)
    let status = RegisterEventHotKey(UInt32(kVK_ANSI_C), UInt32(controlKey | shiftKey), id,
      GetApplicationEventTarget(), UInt32(kEventHotKeyExclusive), &shortcutRef)
    if status != noErr {
      NSLog("CatCursor shortcut registration failed: %d", status)
      if let shortcutHandler { RemoveEventHandler(shortcutHandler) }
      shortcutHandler = nil
    }
    menu()
  }

  func restore() {
    cancelFullscreenFade()
    fullscreenIdleHidden = false
    releaseCursor()
    wake()
    clock?.isPaused = true
    sounds.stop()
    turning = false
    dragging = false
    pressOrigin = nil
    overlays.forEach { $0.hide() }
    dot.orderOut(nil)
    motion.reset()
  }

  @objc func quit() { NSApp.terminate(nil) }

  func event(_ e: NSEvent) {
    guard !paused, !testing else { return }
    let before = remote.active
    remote.inspect(e)
    if before != remote.active { menu() }
    if keepPointer { releaseCursor() }
    mouseActivity()
    switch e.type {
    case .scrollWheel: drawFrame("scroll", e.scrollingDeltaX, -e.scrollingDeltaY)
    case .leftMouseDown: drawFrame(e.modifierFlags.contains(.control) ? "right" : "left")
    case .rightMouseDown: drawFrame("right")
    case .otherMouseDown: drawFrame("both")
    case .leftMouseUp: drawFrame()
    default:
      if !dragging && pointer != .system { moveDot(NSEvent.mouseLocation) }
    }
  }

  @objc func refresh(_ link: CADisplayLink) {
    guard !paused, !sleeping else { return }
    if frameCap < 120 && now - lastFrame < 1.0 / Double(frameCap) - 0.002 { return }
    if args.contains("--benchmark-drag") {
      let t = link.timestamp
      drawFrame(
        testPoint: NSPoint(x: 650 + 220 * sin(t * 3), y: 480 + 100 * cos(t * 2)), testLeft: true)
    } else {
      drawFrame()
    }
  }

  func moveDot(_ p: NSPoint) {
    dot.setFrameOrigin(NSPoint(x: p.x - 12, y: p.y - 12))
  }
  func applyOpacity() {
    let opacity = min(1, max(0.1, defaults.double(forKey: "opacity")))
    for layer in overlays {
      layer.panel.alphaValue = opacity * fullscreenFade
      layer.ball.alphaValue = opacity * fullscreenFade
    }
    dot.alphaValue = fullscreenFade
  }

  func clearDisplays() {
    clock?.invalidate()
    clock = nil
    desktopFrame = nil
    for layer in overlays {
      NotificationCenter.default.removeObserver(
        self, name: NSWindow.didChangeOcclusionStateNotification, object: layer.panel)
      layer.hide()
    }
    overlays.removeAll()
    activeDisplay = 0
    releaseCursor()
  }

  func configureDisplays() {
    for display in NSScreen.screens where !overlays.contains(where: { $0.frame == display.frame }) {
      let layer = DisplayOverlay(frame: display.frame, display: display)
      overlays.append(layer)
      NotificationCenter.default.addObserver(
        self, selector: #selector(visibilityChanged),
        name: NSWindow.didChangeOcclusionStateNotification, object: layer.panel)
    }
    guard !overlays.isEmpty else { return }
    desktopFrame = Self.desktopBounds(overlays.map { $0.frame })
    applyOpacity()
    motion.reset()
    sounds.stop()
    turning = false
  }

  func selectDisplay(at point: NSPoint) {
    let index = overlays.firstIndex { $0.frame.contains(point) } ?? activeDisplay
    guard clock == nil || index != activeDisplay else { return }
    let previous = overlays[activeDisplay]
    activeDisplay = index
    if clock != nil,
      previous.display.maximumFramesPerSecond == overlays[index].display.maximumFramesPerSecond
    {
      return
    }
    clock?.invalidate()
    // A window-based link stops when its slice is ordered out during a crossing.
    if overlays.count == 1 && !testing {
      clock = panel.displayLink(target: self, selector: #selector(refresh(_:)))
    } else {
      clock = overlays[index].display.displayLink(
        target: self, selector: #selector(refresh(_:)))
    }
    configureRate()
    clock?.add(to: .main, forMode: .common)
  }

  static func desktopBounds(_ displays: [NSRect]) -> NSRect {
    displays.reduce(.null) { $0.union($1) }
  }

  func drawFrame(
    _ action: String = "", _ dx: CGFloat = 0, _ dy: CGFloat = 0,
    testPoint: NSPoint? = nil, testLeft: Bool? = nil
  ) {
    guard !paused, !fullscreenIdleHidden else { return }
    let p = testPoint ?? (testing ? NSPoint(x: 450, y: 400) : NSEvent.mouseLocation)
    // Keep one coordinate space across seams, including displays left of or above the primary.
    if desktopFrame == nil { configureDisplays() }
    guard let frame = desktopFrame else { return }
    selectDisplay(at: p)
    let t = now
    let dt = min(sleeping ? 0.15 : 0.05, max(0.001, t - lastFrame))
    lastFrame = t
    lastPosition = p
    let wasDragging = dragging
    if testLeft ?? (!testing && NSEvent.pressedMouseButtons & 1 != 0) {
      if let start = pressOrigin {
        if hypot(p.x - start.x, p.y - start.y) >= 3 { dragging = true }
      } else {
        pressOrigin = p
      }
    } else {
      dragging = false
      pressOrigin = nil
    }
    if dragging || pointer == .system {
      if dot.isVisible { dot.orderOut(nil) }
    } else {
      moveDot(p)
      if !dot.isVisible { dot.orderFrontRegardless() }
    }
    let command = dragging ? "drag" : (wasDragging ? "drop" : action)
    let animal = pet
    do {
      let (a, b) = try motion.next([
        t * 1000, dt, p.x - frame.minX, frame.maxY - p.y, frame.width, frame.height,
        animal.key, defaults.double(forKey: "scale"), command, dx, dy,
        defaults.bool(forKey: "chaseMode"),
      ])
      for layer in overlays {
        layer.show(a, in: layer.body, on: layer.panel, desktop: frame)
        layer.show(b, in: layer.wool, on: layer.ball, desktop: frame)
      }
      visibilityChanged()
      if turning != (a[4] == 1) {
        turning = a[4] == 1
        if turning && soundEnabled && volume.audible {
          sounds.turn(animal)
        } else {
          sounds.endTurn()
        }
      }
      if soundEnabled && volume.audible && (command == "up" || command == "down") {
        sounds.call(animal, up: command == "up")
      }
      if a[3] == 1 && t >= activeUntil { sleep() } else { wake() }
      stats(t)
    } catch {
      paused = true
      restore()
      menu()
      status.button?.toolTip = error.localizedDescription
      if testing {
        print(error.localizedDescription)
        exit(1)
      }
    }
  }

  func stats(_ t: Double) {
    if statsStart == 0 {
      statsStart = t
      previousTick = t
      return
    }
    frames += 1
    worst = max(worst, t - previousTick)
    previousTick = t
    if t - statsStart >= 3 {
      let report = String(
        format: localized("%.1f FPS · 最长帧间隔 %.1f ms", "%.1f FPS · Longest frame %.1f ms"),
        Double(frames) / (t - statsStart), worst * 1000)
      status.button?.toolTip = report
      if args.contains("--benchmark-drag") || args.contains("--benchmark") {
        print(report)
        quit()
      }
      statsStart = t
      frames = 0
      worst = 0
    }
  }
  var previousTick = 0.0
}
let app = NSApplication.shared
let delegate = App()
app.delegate = delegate
app.run()
