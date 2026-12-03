import AppKit
import SwiftUI
import Testing
import WebKit

@testable import ShibaPeek

@MainActor
private final class UnderlyingTarget: NSView {
  var clicks = 0
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
  override func mouseDown(with event: NSEvent) { clicks += 1 }
}

@MainActor
struct FetchGameTests {
  private func waitFor(
    _ phase: String, game: FetchGameWindow, timeout: Duration = .seconds(12),
    details: () -> String = { "" }, _ predicate: () -> Bool
  ) async throws {
    let end = ContinuousClock.now.advanced(by: timeout)
    while !predicate() && ContinuousClock.now < end { try await Task.sleep(for: .milliseconds(25)) }
    if !predicate() {
      let js =
        (try? await game.webView.evaluateJavaScript(
          """
          JSON.stringify({document:document.readyState, phase:document.querySelector('#field')?.dataset.phase,
            adapter:typeof window.shibaDesktop, engine:typeof launch, rest:typeof window.shibaRest, time:typeof playhead === 'number' ? playhead : null,
            error:window.shibaDesktopError, visibility:document.visibilityState, width:innerWidth, height:innerHeight})
          """)) as? String ?? "no JS response"
      try #require(
        predicate(),
        "\(phase): \(game.loadState), ready=\(game.ready), scene=\(game.scene.isVisible), sceneAlpha=\(game.scene.alphaValue), ball=\(game.ball.isVisible) \(game.ball.frame), last=\(game.lastMessage), \(js), \(details())"
      )
    }
  }

  @Test func desktopThrowUsesTheScreenAndReturnsToTheSamePet() async throws {
    _ = NSApplication.shared
    let model = PetModel(preferences: nil)
    model.selectCoat(.golden)
    model.resize(to: 1.75)
    #expect(!model.taskStatusEnabled)
    let pet = PetWindow(model: model)
    pet.orderBack(nil)
    defer {
      pet.fetchGame?.close()
      pet.close()
    }
    let menu = pet.makePetMenu()
    let item = try #require(menu.item(withTitle: "接球"))
    menu.performActionForItem(at: menu.index(of: item))
    let game = try #require(pet.fetchGame)
    try await waitFor("initial artwork and ball", game: game) { game.ready && game.ball.isVisible }
    #expect(!pet.isVisible && game.scene.isVisible)
    #expect(
      game.scene.styleMask.contains(.nonactivatingPanel) && !game.scene.styleMask.contains(.titled))
    #expect(
      !game.scene.canBecomeKey && !game.scene.isKeyWindow && game.scene.ignoresMouseEvents
        && !game.scene.isOpaque)
    let gameMenu = try #require(game.makeMenu())
    let selected = try #require(gameMenu.item(withTitle: "接球"))
    #expect(selected.state == .on)
    gameMenu.performActionForItem(at: gameMenu.index(of: selected))
    #expect(pet.fetchGame === game && game.ready)
    let coat = try await game.webView.evaluateJavaScript("selected") as? String
    #expect(coat == "golden")
    #expect(abs(game.artScale * 86 - HeadPose.headWidth * model.scale) < 0.001)
    let renderedHeadWidths =
      try await game.webView.evaluateJavaScript(
        """
        (()=>{
          const active=document.querySelector('#activeArt'), rest=document.querySelector('#restArt');
          const waiting=getComputedStyle(rest).display!=='none' && getComputedStyle(active).display==='none';
          const portrait=134*Math.abs(rest.getScreenCTM().a);
          // Waiting now paints only the portrait. Render the real neutral standing pose for its size check.
          try {
            active.setAttribute('display','inline');
            drawDog(neutral(),still,0);
            const line=document.querySelector('#contourLine');
            const stand=(line.getBBox().width+Number(line.getAttribute('stroke-width')))*Math.abs(line.getScreenCTM().a);
            return [stand,portrait,Number(waiting)];
          } finally { sample(playhead); }
        })()
        """) as? [Double]
    let widths = try #require(renderedHeadWidths)
    #expect(widths.count == 3 && widths.last == 1)
    #expect(widths.prefix(2).allSatisfy { abs($0 - 44.8 * model.scale) < 1 }, "Measured head widths: \(widths)")
    let p = game.display
    let start = CGPoint(x: game.ball.frame.midX, y: game.ball.frame.midY)
    let throwLength = model.petSize(for: .full).width * 1.8
    let dest = CGPoint(
      x: start.x + (start.x < p.midX ? throwLength : -throwLength), y: start.y + 35)
    let originalFoot = game.foot
    #expect(!game.ball.frame.contains(dest))
    #expect(hypot(start.x - dest.x, start.y - dest.y) > model.petSize(for: .full).width)
    let blank = CGPoint(x: p.minX + p.width * 0.28, y: p.minY + p.height * 0.68)
    game.trackDog(at: blank)
    #expect(!game.dog.isVisible && !game.ball.frame.contains(blank) && !game.badge.isVisible)
    let target = UnderlyingTarget()
    let underneath = FetchDesktopPanel(
      rect: CGRect(x: blank.x - 4, y: blank.y - 4, width: 18, height: 18))
    underneath.backgroundColor = .white
    underneath.isOpaque = true
    underneath.ignoresMouseEvents = false
    underneath.contentView = target
    underneath.order(.below, relativeTo: game.scene.windowNumber)
    defer { underneath.close() }
    // Ask WindowServer which window a fresh mouseDown would actually hit, including other processes.
    try await waitFor(
      "native desktop passes the click to the lower app", game: game,
      details: {
        "hit=\(NSWindow.windowNumber(at:blank,belowWindowWithWindowNumber:0)) expected=\(underneath.windowNumber) scene=\(game.scene.windowNumber) visible=\(underneath.isVisible) testPoint=\(blank) lowerRect=\(underneath.frame)"
      }
    ) {
      NSWindow.windowNumber(at: blank, belowWindowWithWindowNumber: 0) == underneath.windowNumber
    }
    let recipient = try #require(
      NSApp.window(
        withWindowNumber: NSWindow.windowNumber(at: blank, belowWindowWithWindowNumber: 0)))
    let blankClick = try #require(
      NSEvent.mouseEvent(
        with: .leftMouseDown, location: recipient.convertPoint(fromScreen: blank),
        modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
        windowNumber: recipient.windowNumber, context: nil, eventNumber: 1, clickCount: 1,
        pressure: 1))
    let hit = try #require(recipient.contentView?.hitTest(blankClick.locationInWindow))
    hit.mouseDown(with: blankClick)
    #expect(target.clicks == 1)
    // WebKit's actual composited pixels must allow the desktop to show through at every corner.
    let image = try await game.webView.takeSnapshot(configuration: nil)
    var imageRect = CGRect(origin: .zero, size: image.size)
    let bitmap = NSBitmapImageRep(
      cgImage: try #require(image.cgImage(forProposedRect: &imageRect, context: nil, hints: nil)))
    for x in [3, bitmap.pixelsWide - 4] {
      for y in [3, bitmap.pixelsHigh - 4] {
        #expect((bitmap.colorAt(x: x, y: y)?.alphaComponent ?? 1) < 0.01)
      }
    }
    let hasInk = stride(from: 0, to: bitmap.pixelsHigh, by: 8).contains { y in
      stride(from: 0, to: bitmap.pixelsWide, by: 8).contains { x in
        (bitmap.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.8
      }
    }
    #expect(hasInk)
    // The ball view retains its original window for the entire AppKit down/drag/up sequence,
    // including points well outside the window. No global input monitor participates.
    let ballView = try #require(game.ball.contentView as? FetchInputView)
    func event(_ type: NSEvent.EventType, _ screen: CGPoint, in panel: FetchDesktopPanel? = nil)
      throws -> NSEvent
    {
      let receiver = panel ?? game.ball
      return
        try #require(
          NSEvent.mouseEvent(
            with: type, location: receiver.convertPoint(fromScreen: screen), modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: receiver.windowNumber,
            context: nil, eventNumber: 1, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1))
    }
    func js(_ source: String) async throws -> Any? {
      try await game.webView.evaluateJavaScript(source)
    }
    func waitPhase(_ stage: String) async throws {
      let end = ContinuousClock.now.advanced(by: .seconds(20))
      while ContinuousClock.now < end {
        if try await js("document.querySelector('#field').dataset.phase") as? String == stage {
          return
        }
        try await Task.sleep(for: .milliseconds(25))
      }
      try #require(false, "Never reached \(stage)")
    }
    func dragDog(_ stage: String) async throws {
      let skin = try #require(game.dog.contentView as? FetchInputView)
      let start = game.foot
      let clockwise = start.x < p.midX ? 1.0 : -1.0
      let point = CGPoint(x: start.x, y: start.y + 40)
      let movedPoint = CGPoint(x: point.x + clockwise * 45, y: point.y + 18)
      let previousHome = try await js("[home.x,home.y]") as? [Double]
      let previousTarget = try await js("landing&&[landing.x,landing.y]") as? [Double]
      skin.mouseDown(with: try event(.leftMouseDown, point, in: game.dog))
      #expect(game.holdingDog && pet.fetchGame === game)
      let t = try await js("playhead") as? Double
      try await Task.sleep(for: .milliseconds(100))
      let t2 = try await js("playhead") as? Double
      #expect(t == t2)
      skin.mouseDragged(with: try event(.leftMouseDragged, movedPoint, in: game.dog))
      let dragged = try await js("[root.x,root.y]") as? [Double]
      if stage == "carry" {
        let drift =
          try await js("len(ballPosition(playhead),mouthAt(root,shownPose,movement,playhead))")
          as? Double
        #expect((drift ?? 100) < 0.1)
      }
      skin.mouseUp(with: try event(.leftMouseUp, movedPoint, in: game.dog))
      #expect(!game.holdingDog && pet.fetchGame === game)
      if stage == "idle" {
        let newHome = try await js("[home.x,home.y]") as? [Double]
        #expect(newHome == dragged && newHome != previousHome)
        try await waitFor("idle drag saved the new throwing origin", game: game) {
          game.movedHome != nil
        }
      } else {
        let from = try await js("[routes[0].from.x,routes[0].from.y]") as? [Double]
        let newHome = try await js("[home.x,home.y]") as? [Double]
        let target = try await js("[landing.x,landing.y]") as? [Double]
        #expect(
          dragged == from && newHome == previousHome && target == previousTarget && game.playing)
      }
    }
    _ = try await game.webView.evaluateJavaScript(
      """
      window.fetchTestPhases=[];
      new MutationObserver(()=>{
        const phase=document.querySelector('#field').dataset.phase;
        if(window.fetchTestPhases.at(-1)!==phase)window.fetchTestPhases.push(phase);
      }).observe(document.querySelector('#field'),{attributes:true,attributeFilter:['data-phase']});true
      """)
    ballView.mouseDown(with: try event(.leftMouseDown, start))
    ballView.mouseDragged(with: try event(.leftMouseDragged, dest))
    let aim =
      try await game.webView.evaluateJavaScript(
        "document.getElementById('guide').getAttribute('visibility')") as? String
    #expect(aim == "visible" && game.draggingBall && game.scene.ignoresMouseEvents)
    ballView.mouseUp(with: try event(.leftMouseUp, dest))
    try await waitFor("mouse-up began the external throw", game: game) {
      game.playing && !game.ball.isVisible
    }
    // A nonactivating, click-through WKWebView can throttle rAF. Verify native time moves the
    // real dog, then observe each bite and release phase without seeking the timeline.
    try await waitFor("native clock moves the dog toward the ball", game: game) {
      hypot(game.foot.x - originalFoot.x, game.foot.y - originalFoot.y) > 10
    }
    let playback = try await game.webView.evaluateJavaScript("playhead") as? Double
    #expect((playback ?? 0) > 0.1)
    try await dragDog("chase")
    try await waitPhase("carry")
    try await dragDog("carry")
    try await waitFor("the ball and dog naturally returned home", game: game, timeout: .seconds(35))
    {
      !game.playing && game.ball.isVisible
    }
    let phases = try await game.webView.evaluateJavaScript("window.fetchTestPhases") as? [String]
    #expect(phases == ["throw", "chase", "plant", "bite", "carry", "arrive", "release", "idle"])
    #expect(abs(game.foot.x - originalFoot.x) < 1 && abs(game.foot.y - originalFoot.y) < 1)
    #expect(abs(game.ball.frame.midX - start.x) < 1 && abs(game.ball.frame.midY - start.y) < 1)
    try await dragDog("idle")
    model.setTaskStatusEnabled(true)
    model.connected = true
    let finished = TestFixtures.activity(id: "done", status: .awaitingReview, startedAt: nil)
    let busy = TestFixtures.activity(id: "busy", status: .running, startedAt: nil)
    let approval = TestFixtures.activity(id: "approve", status: .awaitingApproval, startedAt: nil)
    for (threads, mood) in [([finished], PetMood.complete), ([finished, busy], .working), ([finished, busy, approval], .attention)] {
      model.threads = threads
      try await waitFor("one native badge shows " + mood.rawValue, game: game) {
        let hosts = game.badge.contentView?.subviews.compactMap { $0 as? NSHostingView<StatusBubble> } ?? []
        return game.badge.isVisible && hosts.count == 1 && hosts.first?.rootView.mood == mood
      }
    }
    game.openTasks()
    #expect(pet.fetchGame == nil && pet.isVisible && model.showPanel)
  }
}
