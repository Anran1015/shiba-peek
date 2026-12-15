// A single native game session owns the dog. Switching surfaces starts a fresh
// session because the desktop adapter registers its viewport when it loads.
function createBallHost({ pet, menu, changed, translate, report }) {
  const stage = document.querySelector('.arena-stage-wrap');
  const page = document.querySelector('#desktop-fetch-layer');
  const pill = document.querySelector('#fetch-overlay-pill');
  const invite = document.querySelector('#arena-invite');
  let frame = null, surface = null, game = 'fetch', pending = null;
  let stageReady = false;
  let previousFocus = null, resizeTimer;
  const artScale = () => 44.8 * pet.scale / 86;

  function labels() {
    invite.textContent = translate('arenaInvite');
    document.querySelector('#fetch-overlay-text').textContent = translate(game === 'solo' ? 'overlaySoloHint' : 'overlayFetchHint');
    if (!frame?.contentDocument?.querySelector('#world')) return;
    const doc = frame.contentDocument;
    doc.documentElement.lang = document.documentElement.lang;
    doc.querySelector('#world').setAttribute('aria-label', translate('navFetch'));
    doc.querySelector('#dog').setAttribute('aria-label', translate('dockRest'));
    doc.querySelector('#handle').setAttribute('aria-label', translate('arenaThrowBtn'));
  }
  function appearance() {
    const win = frame?.contentWindow;
    if (surface === 'page') win?.shibaDesktop?.setAppearance(pet.coat, artScale());
    else if (win) {
      const picker = win.document.querySelector('#coat');
      if (picker && picker.value !== pet.coat) {
        picker.value = pet.coat;
        picker.dispatchEvent(new win.Event('change'));
      }
    }
  }
  function end() {
    clearTimeout(resizeTimer);
    frame?.remove();
    frame = null;
    stageReady = false;
    surface = pending = null;
    stage.classList.remove('in-play');
    page.classList.remove('active');
    pill.classList.remove('active');
    pet.setHiddenForFetch(false);
    if (previousFocus?.isConnected) previousFocus.focus({preventScroll: true});
    previousFocus = null;
    changed();
  }
  function wirePage(win) {
    const doc = win.document;
    const world = doc.querySelector('#world');
    const adapter = win.shibaDesktop;
    let pointer = null, part;
    // Capture before the arena's own listeners. All coordinates here are browser pixels.
    doc.addEventListener('pointerdown', e => {
      if (!e.isPrimary || e.button !== 0 || pointer !== null) return;
      e.stopImmediatePropagation(); e.preventDefault();
      pointer = e.pointerId;
      world.setPointerCapture(pointer);
      part = adapter.hitsDog(e.clientX, e.clientY) ? 'pet' : 'ball';
      if (part === 'pet') adapter.grabDog(e.clientX, e.clientY);
      else adapter.beginBall(e.clientX, e.clientY);
    }, true);
    doc.addEventListener('pointermove', e => {
      if (pointer === null) adapter.hoverDog(e.clientX, e.clientY, false);
      else if (pointer === e.pointerId) {
        if (part === 'pet') adapter.moveDog(e.clientX, e.clientY);
        else adapter.aim(e.clientX, e.clientY);
      }
    }, true);
    doc.addEventListener('pointerup', e => {
      if (pointer !== e.pointerId) return;
      pointer = null;
      if (part === 'pet') adapter.dropDog(e.clientX, e.clientY);
      else adapter.toss(e.clientX, e.clientY);
    }, true);
    doc.addEventListener('pointercancel', () => { pointer = null; adapter.cancel(); });
    doc.addEventListener('contextmenu', e => { e.preventDefault(); menu(e.clientX,e.clientY); });
    doc.addEventListener('keydown', e => {
      if (e.key === 'Escape') end();
      if (e.key === 'Enter' || e.key === ' ') {
        e.preventDefault();
        adapter.toss(innerWidth * .38, innerHeight * .65);
      }
    });
  }
  function start(next, mode = 'fetch', action = null) {
    if (next === 'stage' && surface === next) {
      // The buttons arrive before the game script has attached their handlers.
      if (!stageReady) pending = action;
      else if (action) frame.contentDocument.getElementById(action)?.click();
      return;
    }
    const anchor = pet.getAnchorForFetch();
    end();
    surface = next; game = mode; pending = action;
    if (next === 'page') previousFocus = document.activeElement;
    pet.setHiddenForFetch(true);
    page.classList.toggle('active', next === 'page');
    pill.classList.toggle('active', next === 'page');
    stage.classList.toggle('in-play', next === 'stage');
    const player = document.createElement('iframe');
    const fail = () => {
      if (frame !== player) return;
      end(); report(translate('arenaRetry'));
    };
    frame = player;
    player.className = 'arena-iframe';
    player.id = next === 'page' ? 'desktop-fetch-frame' : 'arena-iframe';
    player.title = 'Shiba Peek · ' + translate('navFetch');
    player.onerror = fail;
    player.onload = () => {
      if (frame !== player) return;
      const win = player.contentWindow, doc = win.document;
      if (!doc.querySelector('#handle')) return fail();
      labels();
      if (next === 'stage') {
        const style = doc.createElement('style');
        style.textContent = 'html,body,main,.field{margin:0;padding:0;width:100%;height:100%;max-width:none;border:0;border-radius:0;background:#fcfbf6;overflow:hidden} header,footer{display:none}.world{width:100%;height:100%;min-height:0}';
        doc.head.append(style);
        appearance();
        stageReady = true;
        if (pending) doc.getElementById(pending)?.click();
        pending = null;
        return;
      }
      win.shibaDesktopConfig = {width: innerWidth, height: innerHeight, scale: artScale(), anchorX: anchor.x, anchorY: anchor.y, mirrored: !anchor.mirrored, coat: pet.coat, mode: mode === 'solo' ? 'manualSolo' : 'fetch'};
      win.webkit ??= {};
      win.webkit.messageHandlers ??= {};
      win.webkit.messageHandlers.desktopFetch = {postMessage(message) {
        if (message?.home) [pet.pos.x, pet.pos.y] = message.home;
        if (message === 'soloTaken' || message === 'soloEnded') { game = 'fetch'; labels(); changed(); }
      }};
      const adapter = doc.createElement('script');
      adapter.src = 'desktop-fetch.js';
      adapter.onerror = fail;
      adapter.onload = () => {
        if (frame !== player) return;
        if (!win.shibaDesktop) return fail();
        wirePage(win);
        appearance();
        document.querySelector('#fetch-overlay-exit').focus({preventScroll:true});
      };
      doc.body.append(adapter);
    };
    player.src = 'games/fetch.html';
    (next === 'page' ? page : stage).append(player);
    labels(); changed();
  }
  invite.addEventListener('click', () => start('stage'));
  new IntersectionObserver(([entry]) => {
    if (surface === 'page') return;
    if (entry.isIntersecting && !surface) start('stage');
    else if (!entry.isIntersecting && surface === 'stage') end();
  }, {threshold: 0.02}).observe(stage);
  window.addEventListener('resize', () => {
    if (surface !== 'page') return;
    clearTimeout(resizeTimer);
    resizeTimer = setTimeout(() => start('page', game), 180);
  });
  return {start, end, appearance, labels, get surface() {return surface;}, get game() {return game;}};
}
