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

  @Test func curiousHoverUsesTheBodyAndAlwaysRollsRightOnScreen() async throws {
    _ = NSApplication.shared
    let model = PetModel(preferences:nil)
    model.reduceMotion=false;model.connected=true
    let pet = PetWindow(model:model)
    pet.orderFrontRegardless()
    defer { pet.close() }
    let menu=pet.makePetMenu(), item=try #require(menu.item(withTitle:PetMode.fetch.rawValue))
    menu.performActionForItem(at:menu.index(of:item))
    let game=try #require(pet.fetchGame)
    try await waitFor("painted desktop dog ready",game:game){game.ready && game.ball.isVisible}
    let measured = try await game.webView.callAsyncJavaScript("""
      return await (async()=>{
        if(reduce.matches)return 'reduced';
        function fires(events){
          const recognizer=makeCuriousGesture();
          return events.map(([x,y,t,hit=true,busy=false])=>recognizer.sample(x,y,t,330,busy,hit));
        }
        // Evaluate the geometric thresholds independent of screen zoom or desktop timer frequency.
        const deg=d=>d*Math.PI/180;
        function bend(d){return [[0,0,0],[6,0,50],[6+6*Math.cos(deg(d)),6*Math.sin(deg(d)),100]];}
        if(!fires(bend(106))[2] || fires(bend(104))[2])return 'wrong reversal angle';
        if(fires([[0,0,0],[4.8,0,50],[0,0,80]])[2])return 'subthreshold jitter';
        if(!fires([[0,0,0],[6,0,60],[15,0,480],[24,0,830],[18,0,1529]])[4] ||
            fires([[0,0,0],[20,0,50],[14,0,751]])[2])return 'wrong vertex time';
        const bridged=[[0,0,0],[6,0,30],[8,0,40,false],[16,0,120],[10,0,140]];
        if(!fires(bridged)[4] || fires(bridged.map((p,i)=>i===3?[16,0,141]:i===4?[10,0,151]:p))[4])return 'transparent gap duration';
        if(fires([[0,0,0],[6,0,30],[8,0,40,false],[29,0,81],[23,0,90]])[4])return 'far re-entry';
        if(fires([[0,0,0],[8,0,20,false],[-7,0,40,false],[0,0,60],[6,0,70]]).some(Boolean))return 'outside motion counted';
        if(!fires([[0,0,0],[6,0,20],[0,0,40],[6,0,390],[0,0,410]])[4])return '350ms rearm';
        if(!fires([[0,0,0],[6,0,20,true,true],[0,0,40,true,true],[6,0,60]])[3])return 'busy detection consumed eligibility';
        const w=$('world'), saved=w.style.transform;
        const snap=()=>{const m=$('head').getScreenCTM();return Math.atan2(-m.c,m.d)*180/Math.PI;};
        const inRect=(r,x,y)=>x>=r.left && x<=r.right && y>=r.top && y<=r.bottom;
        try {
          for(const mirror of [false,true]){
            w.style.transform=mirror?'scaleX(-1)':'none';lastWatchFrame=null;
            stopCuriosity();sample(0);
            const body=$('restArt').getBoundingClientRect(), head=$('head').getBoundingClientRect();
            const step=Math.abs(w.getScreenCTM().a)*(86/134)*5.5;
            let found=null;
            for(let retry=0;!found && retry<20;retry++){
              for(let y=body.top+4;!found && y<body.bottom-3;y+=4)for(let x=body.left+3;x+step<body.right-2;x+=4){
                if(!inRect(head,x,y) && !inRect(head,x+step,y) && paintedDogAt(x,y) && paintedDogAt(x+step,y)){ found={x,y};break; }
              }
              if(!found)await new Promise(r=>setTimeout(r,30));
            }
            if(!found)return 'missing body ink';
            const {x,y}=found, from=snap();
            shibaDesktop.leaveDog();shibaDesktop.hoverDog(x,y,false);shibaDesktop.hoverDog(x+step,y,false);
            if(curiousSince!==null)return 'single pass';
            shibaDesktop.leaveDog();
            // All three true body points can fall between two render frames.
            shibaDesktop.hoverDogSamples([[x,y,20,false],[x+step,y,10,false],[x,y,0,false]]);
            if(curiousSince===null)return 'body hover did not trigger on mirror='+mirror+' hidden='+document.hidden;
            const start=curiousSince;
            for(const [elapsed,degrees] of [[240,7],[480,14],[2480,14],[2655,7],[2830,0]]){
              drawWaitingHead(start+elapsed);
              if(Math.abs(snap()-from-degrees)>.05)return 'wrong screen roll '+elapsed+' '+(snap()-from);
            }
            for(let i=0;i<10;i++)shibaDesktop.hoverDog(i%2?x:x+step,y,false);
            if(curiousSince!==null)return 'repeated while continuously moving';
            shibaDesktop.leaveDog();shibaDesktop.hoverDog(x,y,false);shibaDesktop.hoverDog(x+step,y,false);shibaDesktop.hoverDog(x,y,false);
            if(curiousSince===null)return 'did not rearm on leave';
            shibaDesktop.interruptHover();
            shibaDesktop.hoverDog(x,y,true);shibaDesktop.hoverDog(x+step,y,true);shibaDesktop.hoverDog(x,y,true);
            if(curiousSince!==null)return 'pressed pointer triggered';
          }
          return 'ok';
        } finally {w.style.transform=saved;stopCuriosity();lastWatchFrame=null;sample(0);}
      })()
      """,arguments:[:],in:nil,contentWorld:.page) as? String
    if measured == "reduced" { #expect(NSWorkspace.shared.accessibilityDisplayShouldReduceMotion) }
    else { #expect(measured == "ok") }
  }

  @Test func grabRollingSoloBallAndThrowItInOneGesture() async throws {
    let model = PetModel(preferences: nil)
    model.reduceMotion = false
    let pet = PetWindow(model: model)
    defer { pet.close() }
    pet.orderFrontRegardless()
    let menu = pet.makePetMenu()
    let soloItem = try #require(menu.item(withTitle: PetMode.solo.rawValue))
    menu.performActionForItem(at: menu.index(of: soloItem))
    let game = try #require(pet.fetchGame)
    try await waitFor("manual solo ready", game: game) { game.ready && game.playing && game.ball.isVisible }
    #expect(pet.currentMode == .solo && game.scene.ignoresMouseEvents)
    let didLoop = try await game.webView.evaluateJavaScript("""
      (()=>{solo.roundsRemaining=2;playhead=timeline.duration();shibaDesktop.tick();
        return playing==='solo' && playhead===solo.loopStart && !solo.automatic;})()
      """) as? Bool
    #expect(didLoop == true)
    _ = try await game.webView.evaluateJavaScript("playhead=solo.rolls[0].at;lastStamp=0;sample(playhead);shibaDesktop.update()")
    let initialX = game.ball.frame.midX
    try await waitFor("native target follows the rolling ball", game: game) { abs(game.ball.frame.midX - initialX) > 4 }
    // Hold one composited frame so WebKit and WindowServer can be compared at the same instant.
    let coordinates = try await game.webView.evaluateJavaScript("""
      (()=>{reviewHeld=true;const b=ballPosition(playhead),p=shibaDesktop.toScreen(b);
        shibaDesktop.update();return [b.x,b.y,p.x,p.y];})()
      """) as? [Double]
    let b = try #require(coordinates)
    let start = CGPoint(x: game.display.minX + b[2], y: game.display.maxY - b[3])
    try await waitFor("WindowServer routes the visible ball to its input panel", game: game) {
      hypot(game.ball.frame.midX-start.x, game.ball.frame.midY-start.y) < 1.5 &&
        NSWindow.windowNumber(at: start, belowWindowWithWindowNumber: 0) == game.ball.windowNumber
    }
    let dest = CGPoint(x: game.display.midX, y: game.display.midY)
    let view = try #require(game.ball.contentView as? FetchInputView)
    func event(_ type: NSEvent.EventType, at p: CGPoint) throws -> NSEvent {
      try #require(NSEvent.mouseEvent(with: type, location: game.ball.convertPoint(fromScreen: p),
        modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: game.ball.windowNumber,
        context: nil, eventNumber: 1, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1))
    }
    view.mouseDown(with: try event(.leftMouseDown, at: start))
    view.mouseDragged(with: try event(.leftMouseDragged, at: dest))
    let aimedFrom = try await game.webView.evaluateJavaScript("!playing && aim && [ballRest.x,ballRest.y]") as? [Double]
    #expect(aimedFrom == Array(b.prefix(2)) && game.draggingBall)
    view.mouseUp(with: try event(.leftMouseUp, at: dest))
    try await waitFor("same gesture launched fetch", game: game) {
      pet.currentMode == .fetch && game.playing && !game.ball.isVisible
    }
    let thrownFrom = try await game.webView.evaluateJavaScript("[throwStart.x,throwStart.y]") as? [Double]
    #expect(thrownFrom == aimedFrom && pet.fetchGame === game)
    let checkmarks = game.makeMenu()?.items.filter { $0.representedObject is String && $0.state == .on }
    #expect(checkmarks?.map { $0.title } == [PetMode.fetch.rawValue])
  }

  @Test(arguments: [1, 2])
  func soloFinishesItsRoundCountAndReturnsToRest(_ rounds: Int) async throws {
    let model = PetModel(preferences: nil)
    model.reduceMotion = false
    let pet = PetWindow(model: model)
    defer { pet.close() }
    pet.orderFrontRegardless()
    let game: FetchGameWindow
    if rounds == 1 {
      let start = ProcessInfo.processInfo.systemUptime
      model.soloIdle = SoloIdleClock { 145 }
      pet.advanceSoloIdle(at: start); pet.advanceSoloIdle(at: start + 145)
      #expect(pet.fetchGame == nil && pet.currentMode == .edge)
      model.stayOnDesktop()
      game = try await startAutomaticPlay(pet)
    } else {
      let menu = pet.makePetMenu()
      let item = try #require(menu.item(withTitle: PetMode.solo.rawValue))
      menu.performActionForItem(at: menu.index(of: item))
      game = try #require(pet.fetchGame)
      try await waitFor("manual solo ready", game: game) { game.ready && game.playing }
    }
    let frame = pet.frame, origin = model.desktopLocalOrigin
    #expect(pet.currentMode == .solo && model.presentation == .desktop)
    let chosen = try await game.webView.evaluateJavaScript("solo.roundsRemaining") as? Int
    #expect(chosen == 1 || chosen == 2)
    _ = try await game.webView.evaluateJavaScript("""
      solo.roundsRemaining=\(rounds);window.tapCount=0;let previousPhase='';new MutationObserver(()=>{
        const phase=$('field').dataset.phase;
        if(phase==='tap' && phase!==previousPhase)window.tapCount++;
        previousPhase=phase;
      }).observe($('field'),{attributes:true,attributeFilter:['data-phase']});true
      """)
    try await waitFor("auto play finished naturally", game: game, timeout: .seconds(32)) { pet.fetchGame == nil }
    let taps = try await game.webView.evaluateJavaScript("window.tapCount") as? Int
    #expect(taps == rounds*2)
    #expect(pet.isVisible && pet.currentMode == .rest && pet.frame == frame && model.desktopLocalOrigin == origin)
    let returned = ProcessInfo.processInfo.systemUptime
    pet.advanceSoloIdle(at: returned)
    pet.advanceSoloIdle(at: returned + 165)
    model.advanceNap(at: returned + 181)
    pet.advanceSoloIdle(at: returned + 181)
    #expect(pet.fetchGame == nil && model.isNapping)
  }

  private func startAutomaticPlay(_ pet: PetWindow) async throws -> FetchGameWindow {
    pet.model.stayOnDesktop()
    let start = ProcessInfo.processInfo.systemUptime
    pet.model.soloIdle = SoloIdleClock { 145 }
    pet.advanceSoloIdle(at: start)
    pet.advanceSoloIdle(at: start + 145)
    let game = try #require(pet.fetchGame)
    try await waitFor("automatic solo ready", game: game) { game.ready && game.ball.isVisible }
    return game
  }

  @Test(arguments: [false, true])
  func automaticPlayYieldsToTasksAndReducedMotion(_ reducedMotion: Bool) async throws {
    let model = PetModel(preferences: nil, taskStatusEnabled: true)
    model.reduceMotion = false
    model.connected = true
    let pet = PetWindow(model: model)
    defer { pet.close() }
    pet.orderFrontRegardless()
    let game = try await startAutomaticPlay(pet)
    if reducedMotion { model.reduceMotion = true }
    else { model.threads = [TestFixtures.activity(id: "busy", status: .running, startedAt: nil)] }
    try await waitFor("background game yields", game: game) { pet.fetchGame == nil }
    #expect(pet.currentMode == .rest && pet.isVisible)
  }

  @Test func selectingAutomaticSoloMakesItManualAndClickingTheBallKeepsItAtRest() async throws {
    let model = PetModel(preferences: nil, taskStatusEnabled: true)
    model.connected = true
    model.reduceMotion = false
    let pet = PetWindow(model: model)
    defer { pet.close() }
    pet.orderFrontRegardless()
    let game = try await startAutomaticPlay(pet)
    let menu = try #require(game.makeMenu())
    let item = try #require(menu.item(withTitle: PetMode.solo.rawValue))
    let remaining = try await game.webView.evaluateJavaScript("solo.roundsRemaining") as? Int
    menu.performActionForItem(at: menu.index(of: item))
    let manual = try await game.webView.evaluateJavaScript("playing==='solo' && !solo.automatic") as? Bool
    #expect(pet.fetchGame === game && game.mode == .manualSolo && manual == true)
    let afterSelection = try await game.webView.evaluateJavaScript("solo.roundsRemaining") as? Int
    #expect(afterSelection == remaining)
    model.threads = [TestFixtures.activity(id: "approve", status: .awaitingApproval, startedAt: nil)]
    try await waitFor("manual session shows approval", game: game) { game.badge.isVisible }
    let paused = try await game.webView.evaluateJavaScript("reviewHeld") as? Bool
    #expect(paused == true)
    model.threads = []
    try await waitFor("manual session unpauses", game: game) { !game.badge.isVisible }
    let resumed = try await game.webView.evaluateJavaScript("playing==='solo' && !reviewHeld") as? Bool
    #expect(resumed == true)
    let p = CGPoint(x: game.ball.frame.midX, y: game.ball.frame.midY)
    game.beginDrag(at: p)
    let taken = try await game.webView.evaluateJavaScript("[ballRest.x,ballRest.y]") as? [Double]
    game.endDrag(at: p)
    try await waitFor("click leaves fetch waiting", game: game) { pet.currentMode == .fetch && !game.playing && game.ball.isVisible }
    let waiting = try await game.webView.evaluateJavaScript("!playing && !aim && [ballRest.x,ballRest.y]") as? [Double]
    #expect(taken != nil && waiting == taken && pet.fetchGame === game)
  }

  @Test(arguments: [PetMode.solo, .fetch], [PetModel.Edge.left, .right])
  func gameMenuChangesThePlayingDogInPlace(_ mode: PetMode, _ side: PetModel.Edge) async throws {
    let suite = "shiba-live-appearance-" + UUID().uuidString
    let prefs = try #require(UserDefaults(suiteName: suite))
    defer { prefs.removePersistentDomain(forName: suite) }
    let model = PetModel(preferences: prefs)
    model.reduceMotion = false
    model.edge = side
    let pet = PetWindow(model: model)
    defer { pet.close() }
    pet.orderFrontRegardless()
    let menu = pet.makePetMenu()
    let item = try #require(menu.item(withTitle: mode.rawValue))
    menu.performActionForItem(at: menu.index(of: item))
    let game = try #require(pet.fetchGame)
    try await waitFor("game ready", game: game) { game.ready }
    let controls = try #require(game.makeMenu())
    #expect(controls.item(withTitle: PetMode.solo.rawValue) != nil && controls.item(withTitle: PetMode.nap.rawValue) != nil)
    let coat = try #require(controls.items.compactMap { $0.view as? PetCoatControl }.first)
    let segments = try #require(coat.subviews.compactMap { $0 as? NSSegmentedControl }.first)
    let scale = try #require(controls.items.compactMap { $0.view as? PetScaleControl }.first)
    _ = try await game.webView.evaluateJavaScript("""
      if(!playing)launch({x:home.x+((home.x<world.viewBox.baseVal.width/2)?240:-240),y:home.y-20});
      reviewHeld=true;playhead=playing==='solo'?solo.rolls[0].at+.2:labels.bite+.1;sample(playhead);
      window.savedTimeline=timeline;window.savedTime=playhead;shibaDesktop.update();
      """)
    for (color, percent) in [(PetCoat.golden, 200.0), (.white, 100.0)] {
      segments.selectedSegment = try #require(PetCoat.allCases.firstIndex(of: color))
      #expect(segments.sendAction(segments.action, to: segments.target))
      scale.slider.doubleValue = percent
      #expect(scale.slider.sendAction(scale.slider.action, to: scale.slider.target))
      let geometry = try await game.webView.evaluateJavaScript("""
        (()=>{const b=shibaDesktop.toScreen(ballPosition(playhead)),m=$('sphere').getScreenCTM();
          return [Math.abs(world.getScreenCTM().a), b.x,b.y,Math.hypot(m.e-b.x,m.f-b.y),
            Number(timeline===savedTimeline && playhead===savedTime && $('pivotAtlas').getAttribute('href')===ART[selected].pivotImage)];})()
        """) as? [Double]
      let g = try #require(geometry)
      let selected = try await game.webView.evaluateJavaScript("selected") as? String
      #expect(selected == color.rawValue && PetModel(preferences: prefs).coat == color)
      #expect(abs(g[0]-game.artScale)<0.001 && g[3]<0.1 && g[4]==1 && pet.fetchGame === game)
      #expect(abs(model.scale-percent/100*PetModel.scaleRange.lowerBound)<0.001)
      if mode == .solo {
        try await waitFor("input panel matches the resized ball", game: game) {
          abs(game.ball.frame.midX-game.display.minX-g[1])<1.5 && abs(game.display.maxY-game.ball.frame.midY-g[2])<1.5 &&
            abs(game.ball.frame.width-20*game.artScale)<1.5
        }
      }
    }
    if mode == .solo {
      let p = CGPoint(x:game.ball.frame.midX,y:game.ball.frame.midY)
      game.beginDrag(at:p);game.endDrag(at:p)
      try await waitFor("resized ball stays where it was picked up", game:game) {
        pet.currentMode == .fetch && !game.playing && hypot(game.ball.frame.midX-p.x, game.ball.frame.midY-p.y)<2
      }
    }
  }

  @Test func releasePinFollowsTheBeretAndDoesNotInterruptFetch() async throws {
    _ = NSApplication.shared
    let suite = "shiba-fetch-star-" + UUID().uuidString
    let prefs = try #require(UserDefaults(suiteName: suite))
    defer { prefs.removePersistentDomain(forName: suite) }
    let reminders = ReleaseReminders(defaults: prefs, version: "0.7.12", fetch: { PetRelease(tag: "v0.7.13") })
    await reminders.setEnabled(true)?.value
    let pet = PetWindow(model: PetModel(preferences: nil), releaseReminders: reminders)
    defer { pet.close() }
    pet.orderBack(nil)
    let menu = pet.makePetMenu()
    menu.performActionForItem(at: menu.index(of: try #require(menu.item(withTitle: "接球"))))
    let game = try #require(pet.fetchGame)
    try await waitFor("beret pin visible", game: game) { game.releasePin.isVisible }
    let brim = try await game.webView.evaluateJavaScript("(()=>{const r=$('beret').getBoundingClientRect();return [r.left+r.width*.76,r.top+r.height*.57]})()") as? [Double]
    let anchor = try #require(brim)
    #expect(abs(game.releasePin.frame.midX - game.display.minX - anchor[0]) <= 2)
    #expect(abs(game.display.maxY - game.releasePin.frame.midY - anchor[1]) <= 2)
    let pos = CGPoint(x: game.releasePin.frame.width/2, y: game.releasePin.frame.height/2)
    for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
      let event = try #require(NSEvent.mouseEvent(with:type, location:pos, modifierFlags:[],
        timestamp:ProcessInfo.processInfo.systemUptime, windowNumber:game.releasePin.windowNumber,
        context:nil, eventNumber:1, clickCount:1, pressure:type == .leftMouseDown ? 1 : 0))
      game.releasePin.sendEvent(event)
    }
    try await waitFor("only the release pin dismissed", game:game) { !game.releasePin.isVisible }
    #expect(reminders.badge == nil && pet.fetchGame === game && !pet.model.showPanel && !game.playing)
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
    for (threads, mood) in [([finished], PetMood.complete), ([finished, busy], .complete), ([finished, busy, approval], .attention)] {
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
