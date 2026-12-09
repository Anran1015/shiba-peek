import AppKit
import Combine
import SwiftUI
import WebKit

enum FetchSessionMode: String { case fetch, manualSolo, automaticSolo }

/// The display-sized panel passes input through. Only the ball, dog hotspot and visible badges accept input.
@MainActor
final class FetchDesktopPanel: NSPanel {
  init(rect: NSRect = .zero) {
    super.init(
      contentRect: rect, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered,
      defer: false)
    isOpaque = false
    backgroundColor = .clear
    hasShadow = false
    isReleasedWhenClosed = false
    hidesOnDeactivate = false
    level = .floating
    collectionBehavior = [.stationary, .ignoresCycle, .fullScreenAuxiliary]
    ignoresMouseEvents = true
  }
  override var canBecomeKey: Bool { false }
  override var canBecomeMain: Bool { false }
}

@MainActor
final class FetchInputView: NSView {
  enum Part { case ball, dog, badge }
  let part: Part
  weak var game: FetchGameWindow?
  init(_ part: Part) {
    self.part = part
    super.init(frame: .zero)
  }
  required init?(coder: NSCoder) { fatalError() }
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
  override func hitTest(_ point: NSPoint) -> NSView? { self }
  override func draw(_ dirtyRect: NSRect) {
    // Above the real artwork, an almost clear pixel makes this small area hittable by WindowServer.
    guard part != .badge else { return }
    NSColor.black.withAlphaComponent(0.012).setFill()
    NSBezierPath(ovalIn: bounds).fill()
  }
  private func screenPoint(_ event: NSEvent) -> CGPoint {
    window?.convertPoint(toScreen: event.locationInWindow) ?? NSEvent.mouseLocation
  }
  override func mouseDown(with event: NSEvent) {
    if event.modifierFlags.contains(.control) {
      rightMouseDown(with: event)
      return
    }
    if part == .ball {
      game?.beginDrag(at: screenPoint(event))
    } else if part == .badge {
      game?.openTasks()
    } else {
      game?.pressDog(at: screenPoint(event))
    }
  }
  override func mouseDragged(with event: NSEvent) {
    if part == .ball {
      game?.drag(at: screenPoint(event))
    } else if part == .dog {
      game?.moveDog(at: screenPoint(event))
    }
  }
  override func mouseUp(with event: NSEvent) {
    if part == .ball {
      game?.endDrag(at: screenPoint(event))
    } else if part == .dog {
      game?.releaseDog(at: screenPoint(event))
    }
  }
  override func rightMouseDown(with event: NSEvent) { game?.showMenu(with: event, in: self) }
}

@MainActor
final class FetchGameWindow: NSWindowController, WKNavigationDelegate, WKScriptMessageHandler {
  let webView: WKWebView
  let scene: FetchDesktopPanel
  let ball = FetchDesktopPanel(), dog = FetchDesktopPanel(), badge = FetchDesktopPanel()
  let releasePin = FetchDesktopPanel()
  private var pinSubscription: AnyCancellable?
  let display: CGRect
  private(set) var artScale: CGFloat
  private var renderedCoat: PetCoat
  private let model: PetModel
  private let url: URL
  private let adapterSetup: String
  private(set) var loadState = "loading"
  private(set) var lastMessage = "none"
  private let tasksAction: () -> Void
  private var onReady: (() -> Void)?
  private var onClose: (() -> Void)?
  private var tracker: Timer?
  private var observers: [NSObjectProtocol] = []
  private var subscription: AnyCancellable?
  private var checkingDog = false
  private var samplingDogHover = false
  private var hoverSamples: [(point: CGPoint, time: TimeInterval, pressed: Bool)] = []
  private var nextGameFrame: TimeInterval = 0
  private var tickInFlight = false
  private(set) var ready = false
  private(set) var playing = false
  private(set) var mode: FetchSessionMode
  private(set) var draggingBall = false
  private(set) var holdingDog = false
  private(set) var movedHome: CGPoint?
  private(set) var foot: CGPoint = .zero
  private var wantsPresentation = false
  private var trackingMenu = false
  private var closed = false
  private var badgeMood: PetMood = .idle
  private var badgeNumber = -1
  private var lastHitRequest = 0

  init?(
    model: PetModel, screen: NSScreen, petRect: CGRect, mode: FetchSessionMode, onReady: @escaping () -> Void,
    openTasks: @escaping () -> Void, onClose: @escaping () -> Void
  ) {
    let bundle = Bundle.main.bundleURL.pathExtension == "app" ? Bundle.main : Bundle.module
    guard
      let url = bundle.url(
        forResource: "shiba-fetch", withExtension: "html", subdirectory: "Games"),
      let adapter = bundle.url(
        forResource: "desktop-fetch", withExtension: "js", subdirectory: "Games"),
      let script = try? String(contentsOf: adapter, encoding: .utf8)
    else { return nil }
    self.model = model
    renderedCoat = model.coat
    self.mode = mode
    self.url = url
    self.onReady = onReady
    tasksAction = openTasks
    self.onClose = onClose
    display = screen.visibleFrame
    // Standing vector face: 86 world units. The resting PNG contains 134 pixels of painted
    // head and is registered at 86/134. Neither measure depends on a walk/ledge sprite's crop.
    artScale = HeadPose.headWidth * model.scale / 86
    let mirrored = !model.walkMirrored  // The game faces right before mirroring; native artwork faces left.
    let anchorX: CGFloat
    let anchorY: CGFloat
    if model.roaming {
      anchorX = petRect.midX
      anchorY = petRect.minY
    } else {
      let faceInset = 72.0 / 3 * model.scale
      let faceCenter = model.walkMirrored ? petRect.maxX - faceInset : petRect.minX + faceInset
      anchorX = faceCenter + (mirrored ? 38 : -38) * artScale
      anchorY = petRect.minY + 14.0 / 3 * model.scale
    }
    let options: [String: Any] = [
      "width": display.width, "height": display.height, "scale": artScale,
      "anchorX": anchorX - display.minX, "anchorY": display.maxY - anchorY, "mirrored": mirrored,
      "coat": model.coat.rawValue, "mode": mode.rawValue,
    ]
    guard let data = try? JSONSerialization.data(withJSONObject: options),
      let json = String(data: data, encoding: .utf8)
    else { return nil }
    adapterSetup = "window.shibaDesktopConfig=" + json + ";\n" + script
    let configuration = WKWebViewConfiguration()
    configuration.websiteDataStore = .nonPersistent()
    configuration.preferences.inactiveSchedulingPolicy = .none
    configuration.userContentController.addUserScript(
      WKUserScript(
        source: """
          window.addEventListener('error',e=>{window.shibaDesktopError=e.message+' at '+e.lineno+':'+e.colno});
          // The original animate() recurs via rAF. Its desktop driver is the native panel's timer.
          const browserFrame = window.requestAnimationFrame.bind(window);
          window.requestAnimationFrame = callback => callback === window.animate ? 0 : browserFrame(callback);
          """,
        injectionTime: .atDocumentStart, forMainFrameOnly: true))
    webView = WKWebView(
      frame: CGRect(origin: .zero, size: display.size), configuration: configuration)
    webView.underPageBackgroundColor = .clear
    webView.setValue(false, forKey: "drawsBackground")
    scene = FetchDesktopPanel(rect: display)
    scene.alphaValue = 0
    scene.contentView = webView
    super.init(window: scene)
    for (panel, part) in [(ball, FetchInputView.Part.ball), (dog, .dog), (badge, .badge)] {
      let input = FetchInputView(part)
      input.game = self
      panel.contentView = input
      panel.ignoresMouseEvents = false
    }
    if let reminders = model.window?.releaseReminders {
      releasePin.ignoresMouseEvents = false
      releasePin.contentView = NSHostingView(rootView: BeretReleasePin(reminders: reminders) { $0 })
      pinSubscription = reminders.$badge.receive(on: DispatchQueue.main).sink { [weak self] _ in
        self?.syncReleasePin()
      }
    }
    webView.configuration.userContentController.add(self, name: "desktopFetch")
    webView.navigationDelegate = self
    subscription = model.objectWillChange.receive(on: DispatchQueue.main).sink { [weak self] _ in
      self?.updateStatus()
    }
    observers.append(
      NotificationCenter.default.addObserver(
        forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
      ) { [weak self] _ in MainActor.assumeIsolated { self?.close() } })
    observers.append(
      NSWorkspace.shared.notificationCenter.addObserver(
        forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main
      ) { [weak self] _ in MainActor.assumeIsolated { self?.close() } })
    observers.append(NotificationCenter.default.addObserver(forName:NSMenu.didBeginTrackingNotification,object:nil,queue:.main) { [weak self] _ in
      MainActor.assumeIsolated {
        guard let self else { return }
        self.trackingMenu=true
        self.samplingDogHover=false
        self.hoverSamples.removeAll(keepingCapacity:true)
        self.webView.evaluateJavaScript("window.shibaDesktop?.interruptHover()",completionHandler:nil)
      }
    })
    observers.append(NotificationCenter.default.addObserver(forName:NSMenu.didEndTrackingNotification,object:nil,queue:.main) { [weak self] _ in
      MainActor.assumeIsolated { self?.trackingMenu=false }
    })
    webView.loadFileURL(url, allowingReadAccessTo: url)
  }
  @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

  func present() {
    wantsPresentation = true
    guard !closed else { return }
    if !scene.isVisible { scene.orderFrontRegardless() }
    if ready { updateControls() }
  }
  private func show(_ panel: FetchDesktopPanel) {
    if wantsPresentation && ready && !panel.isVisible { panel.orderFrontRegardless() }
  }
  private func screenPoint(x: Double, y: Double) -> CGPoint {
    CGPoint(x: display.minX + x, y: display.maxY - y)
  }
  private func position(_ panel: FetchDesktopPanel, center: CGPoint, size: CGSize) {
    let r = CGRect(
      x: center.x - size.width / 2, y: center.y - size.height / 2, width: size.width,
      height: size.height)
    if panel.frame != r { panel.setFrame(r, display: false) }
  }
  func userContentController(
    _ controller: WKUserContentController, didReceive message: WKScriptMessage
  ) {
    guard !closed, message.frameInfo.isMainFrame else { return }
    if let event = message.body as? String {
      switch event {
      case "soloTaken" where mode != .fetch: mode = .fetch
      case "soloEnded" where mode != .fetch: close()
      default: break
      }
      return
    }
    if let object = message.body as? [String: [Double]], let pin = object["releasePin"],
       pin.count == 2, pin.allSatisfy({ $0.isFinite }) {
      if ready && model.window?.releaseReminders.badge != nil {
        let p = screenPoint(x: pin[0], y: pin[1]), r = ReleaseStar.target / 2
        let center = CGPoint(x: min(max(display.minX + r, p.x), display.maxX - r),
                             y: min(max(display.minY + r, p.y), display.maxY - r))
        position(releasePin, center: center, size: CGSize(width: 2*r, height: 2*r))
        show(releasePin)
      }
      return
    }
    if let object = message.body as? [String: [Double]],
      let position = object["home"], position.count == 2, position.allSatisfy({ $0.isFinite })
    {
      movedHome = screenPoint(x: position[0], y: position[1])
      return
    }
    lastMessage = String(describing: message.body).prefix(220).description
    guard let row = message.body as? [NSNumber],
      row.count == 5,
      row.allSatisfy({ $0.doubleValue.isFinite })
    else { return }
    let center = screenPoint(x: row[0].doubleValue, y: row[1].doubleValue)
    foot = screenPoint(x: row[2].doubleValue, y: row[3].doubleValue)
    playing = row[4].boolValue
    if !draggingBall {
      position(ball, center: center, size: CGSize(width: 20 * artScale, height: 20 * artScale))
    }
    if !ready {
      ready = true
      syncReleasePin()
      updateAppearance()
      if mode == .manualSolo { keepPlayingSolo() }
      onReady?()
      onReady = nil
      scene.alphaValue = 1
      if wantsPresentation { scene.orderFrontRegardless() }
      let timer = Timer(timeInterval: 1.0 / 90, repeats: true) { [weak self] _ in
        MainActor.assumeIsolated { self?.tickDesktop() }
      }
      tracker = timer
      RunLoop.main.add(timer, forMode: .common)
      updateStatus()
    }
    updateControls()
  }
  private func tickDesktop() {
    guard ready, wantsPresentation, !closed, !trackingMenu, scene.isVisible, !NSApp.isHidden else { return }
    let now=ProcessInfo.processInfo.systemUptime
    let frameDue=now>=nextGameFrame
    if frameDue || !playing || mode != .fetch { trackDog(at:NSEvent.mouseLocation,flush:frameDue) }
    guard frameDue else { return }
    nextGameFrame=(now-nextGameFrame > 1.0/30 ? now : nextGameFrame)+1.0/30
    guard !tickInFlight else { return }
    tickInFlight = true
    webView.evaluateJavaScript("window.shibaDesktop.tick()") { [weak self] _, _ in
      self?.tickInFlight = false
    }
  }

  private func syncReleasePin() {
    guard ready, !closed else { return }
    let visible = model.window?.releaseReminders.badge != nil
    if !visible { releasePin.orderOut(nil) }
    webView.evaluateJavaScript("window.shibaDesktop.setReleasePin(" + (visible ? "true" : "false") + ")", completionHandler: nil)
  }
  private func updateControls() {
    guard ready, wantsPresentation, !closed else { return }
    if mode != .fetch || !playing || draggingBall { show(ball) } else { ball.orderOut(nil) }
    if badgeMood != .idle {
      let w: CGFloat =
        badgeMood == .complete ? 34 : (badgeMood == .attention && badgeNumber >= 10 ? 32 : 23)
      let h: CGFloat = badgeMood == .complete ? 31 : 20
      let x = min(max(foot.x, display.minX + w / 2 + 2), display.maxX - w / 2 - 2)
      let y = min(
        max(foot.y + 131 * artScale + h / 2, display.minY + h / 2 + 2), display.maxY - h / 2 - 2)
      position(badge, center: CGPoint(x: x, y: y), size: CGSize(width: w, height: h))
      show(badge)
    } else {
      badge.orderOut(nil)
    }
  }
  private func updateStatus() {
    guard !closed else { return }
    if mode == .automaticSolo && !model.allowsAutomaticPlay { close(); return }
    guard ready else { return }
    let mood = model.mood
    let number = model.badgeNumber
    guard badgeNumber != number || badgeMood != mood else { return }
    badgeMood = mood
    badgeNumber = number
    if let input = badge.contentView {
      input.subviews.forEach { $0.removeFromSuperview() }
      let view = NSHostingView(rootView: StatusBubble(mood: mood, number: number))
      view.frame = input.bounds
      view.autoresizingMask = [.width, .height]
      input.addSubview(view)
    }
    let attention = mood == .attention
    webView.evaluateJavaScript(
      "window.shibaDesktop.setAttention(\(attention))",
      completionHandler: nil)
    updateControls()
  }
  // Keeping a mouse-sized target over painted artwork also protects clicks if the cursor jumps
  // before the next tracking tick. The full-screen rendering surface never enables input.
  func trackDog(at p: CGPoint, flush: Bool = true) {
    // AppKit continues sending drag/up to the original view, even across other apps.
    // Keep that recipient in place until the press ends.
    if holdingDog { hoverSamples.removeAll(keepingCapacity:true); return }
    let near = CGRect(
      x: foot.x - 130 * artScale, y: foot.y - 24 * artScale, width: 260 * artScale,
      height: 180 * artScale)
    guard ready, !closed, !draggingBall, near.contains(p),
      !(releasePin.isVisible && releasePin.frame.contains(p)),
      !(ball.isVisible && ball.frame.contains(p)), !(badge.isVisible && badge.frame.contains(p))
    else {
      lastHitRequest += 1
      hoverSamples.removeAll(keepingCapacity:true)
      if samplingDogHover {
        samplingDogHover=false
        webView.evaluateJavaScript("window.shibaDesktop.leaveDog()",completionHandler:nil)
      }
      if dog.isVisible { dog.orderOut(nil) }
      return
    }
    let now=ProcessInfo.processInfo.systemUptime, pressed=NSEvent.pressedMouseButtons != 0
    if hoverSamples.last?.point != p || hoverSamples.last?.pressed != pressed {
      if hoverSamples.count==12 { hoverSamples.removeFirst() }
      hoverSamples.append((p,now,pressed))
    }
    guard flush, !checkingDog else { return }
    checkingDog = true
    lastHitRequest += 1
    let request = lastHitRequest
    let batch=hoverSamples.map { sample in
      "[\(sample.point.x-display.minX),\(display.maxY-sample.point.y),\((now-sample.time)*1000),\(sample.pressed)]"
    }.joined(separator:",")
    hoverSamples.removeAll(keepingCapacity:true)
    samplingDogHover=true
    webView.evaluateJavaScript("window.shibaDesktop.hoverDogSamples([\(batch)])") { [weak self] value, _ in
      guard let self else { return }
      self.checkingDog = false
      guard request == self.lastHitRequest, !self.closed else { return }
      if (value as? Bool) == true {
        self.position(self.dog, center: p, size: CGSize(width: 6, height: 6))
        self.show(self.dog)
      } else {
        self.dog.orderOut(nil)
      }
    }
  }
  private func sendPoint(_ method: String, _ p: CGPoint) {
    webView.evaluateJavaScript(
      "window.shibaDesktop.\(method)(\(p.x-display.minX),\(display.maxY-p.y))",
      completionHandler: nil)
  }
  func beginDrag(at p: CGPoint) {
    guard ready, !closed, !holdingDog, !playing || mode != .fetch else { return }
    draggingBall = true
    dog.orderOut(nil)
    sendPoint("beginBall", p)
  }
  func keepPlayingSolo() {
    guard mode != .fetch else { return }
    mode = .manualSolo
    if ready { webView.evaluateJavaScript("window.shibaDesktop.keepPlayingSolo()", completionHandler: nil) }
  }
  func drag(at p: CGPoint) { if draggingBall { sendPoint("aim", p) } }
  func endDrag(at p: CGPoint) {
    guard draggingBall else { return }
    draggingBall = false
    sendPoint("toss", p)
  }
  func pressDog(at p: CGPoint) {
    guard ready, !closed, !draggingBall else { return }
    holdingDog = true
    lastHitRequest += 1
    sendPoint("grabDog", p)
  }
  func moveDog(at p: CGPoint) { if holdingDog { sendPoint("moveDog", p) } }
  func releaseDog(at p: CGPoint) {
    guard holdingDog else { return }
    sendPoint("dropDog", p)
    holdingDog = false
  }
  func wake() { webView.evaluateJavaScript("wakeDog()", completionHandler: nil) }
  @objc func openTasks() { if model.taskStatusEnabled { tasksAction() } }
  func updateAppearance() {
    guard ready, !closed else { return }
    let scale = HeadPose.headWidth * model.scale / 86
    guard renderedCoat != model.coat || artScale != scale else { return }
    renderedCoat = model.coat
    artScale = scale
    webView.callAsyncJavaScript("window.shibaDesktop.setAppearance(coat, scale)",
      arguments: ["coat": renderedCoat.rawValue, "scale": Double(scale)], in: nil, in: .page, completionHandler: nil)
  }
  func makeMenu() -> NSMenu? { model.window?.makePetMenu() }

  func showMenu(with event: NSEvent, in view: NSView) {
    guard let menu = makeMenu() else { return }
    trackingMenu = true
    defer { trackingMenu = false }
    NSMenu.popUpContextMenu(menu, with: event, for: view)
  }
  func webView(
    _ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
    decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
  ) {
    decisionHandler(
      action.targetFrame?.isMainFrame == true
        && action.request.url?.standardizedFileURL == url.standardizedFileURL ? .allow : .cancel)
  }
  func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
    guard !closed else { return }
    loadState = "document loaded"
    // Run after the HTML's inline GSAP/art scripts and its first reset have installed their globals.
    webView.evaluateJavaScript(adapterSetup) { [weak self] _, error in
      guard let self, !self.closed else { return }
      if let error {
        let info = error as NSError
        self.loadState =
          "adapter error: \(info.userInfo["WKJavaScriptExceptionMessage"] ?? error.localizedDescription)"
      } else {
        self.loadState = "adapter installed"
      }
    }
  }
  func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { close() }
  func webView(
    _ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!,
    withError error: Error
  ) { close() }
  override func close() {
    guard !closed else { return }
    closed = true
    draggingBall = false
    holdingDog = false
    tracker?.invalidate()
    pinSubscription?.cancel()
    subscription?.cancel()
    if let first = observers.first { NotificationCenter.default.removeObserver(first) }
    if observers.count > 1 { NSWorkspace.shared.notificationCenter.removeObserver(observers[1]) }
    for observer in observers.dropFirst(2) { NotificationCenter.default.removeObserver(observer) }
    observers = []
    webView.configuration.userContentController.removeScriptMessageHandler(forName: "desktopFetch")
    webView.stopLoading()
    webView.navigationDelegate = nil
    for panel in [dog, ball, badge, releasePin, scene] {
      panel.orderOut(nil)
      panel.close()
    }
    scene.contentView = nil
    onReady = nil
    let restore = onClose
    onClose = nil
    restore?()
  }
}
