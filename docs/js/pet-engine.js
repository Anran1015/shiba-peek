(() => {
  'use strict';

  const ASSET_BASE = 'assets/pet';
  const COATS = ['black', 'golden', 'sesame', 'white'];
  const REDUCED_MOTION = window.matchMedia('(prefers-reduced-motion: reduce)');

  // Native metrics from PetArtworkScale.swift & ShibaArt.swift
  const METRICS = {
    headWidth: 44.8,
    dockSize: { w: 134, h: 139 },
    fullSize: { w: 330, h: 189 },
    walkTile: { w: 328, h: 314 },
    walkHeadPixels: 172,
    ledgeHeadPixels: (894 / 5) * 0.475,
    ledgeCorner: { x: 213, y: 181 },
    curiousNeck: { x: 76, y: 132 },
    curiousSeam: 181,
    wagCols: 12,
    wagFrames: 145,
    wagFps: 25,
    napCols: 4,
    napRows: 2,
    sleepMarksCols: 12,
    sleepMarksTile: 80,
    sleepMarksAnchor: { x: 176, y: 43 },
  };
  METRICS.walkPtPerPx = METRICS.headWidth / METRICS.walkHeadPixels;
  METRICS.ledgePtPerPx = METRICS.headWidth / METRICS.ledgeHeadPixels;
  METRICS.walkUnit = 3 * METRICS.walkPtPerPx;
  METRICS.ledgeUnit = 1.5 * METRICS.ledgePtPerPx;

  // Blink phases: 0 open -> 1..5 -> 0 (matches native HoverBlink)
  const BLINK_SEQUENCE = [
    { phase: 1, ms: 28 },
    { phase: 2, ms: 28 },
    { phase: 3, ms: 56 },
    { phase: 4, ms: 34 },
    { phase: 5, ms: 34 },
  ];
  const BLINK_TOTAL_MS = BLINK_SEQUENCE.reduce((a, b) => a + b.ms, 0);

  function blinkPhaseAt(elapsedMs) {
    if (elapsedMs < 0 || elapsedMs >= BLINK_TOTAL_MS) return 0;
    let acc = 0;
    for (const step of BLINK_SEQUENCE) {
      acc += step.ms;
      if (elapsedMs < acc) return step.phase;
    }
    return 0;
  }

  // Curious head tilt detector ported from CuriousHeadTilt.swift
  class CuriousTiltDetector {
    constructor() {
      this.lean = 480;
      this.hold = 2000;
      this.straighten = 350;
      this.duration = this.lean + this.hold + this.straighten;
      this.minStroke = 7;
      this.reversalCos = Math.cos((105 * Math.PI) / 180);
      this.reset();
    }
    reset() {
      this.origin = null;
      this.previous = null;
      this.axis = null;
      this.peak = null;
      this.peakAt = 0;
      this.lastMove = 0;
      this.started = null;
      this.latched = false;
    }
    leave() {
      this.origin = null;
      this.previous = null;
      this.axis = null;
      this.latched = false;
    }
    trigger(now) {
      this.started = now;
      this.latched = true;
      this.axis = null;
    }
    cancel() {
      this.started = null;
      this.leave();
    }
    sample(pt, now) {
      if (this.started !== null && now - this.started >= this.duration) {
        this.started = null;
      }
      if (!pt) {
        this.leave();
        return this.angle(now);
      }
      if (!this.previous) {
        this.previous = pt;
        this.origin = pt;
        this.lastMove = now;
        return this.angle(now);
      }
      const step = Math.hypot(pt.x - this.previous.x, pt.y - this.previous.y);
      if (step < 1) return this.angle(now);
      const pause = now - this.lastMove;
      if (pause > 700 || (this.latched && pause >= 350)) {
        this.origin = this.previous;
        this.axis = null;
        this.latched = false;
      }
      this.previous = pt;
      this.lastMove = now;
      if (this.started !== null || this.latched) {
        this.origin = pt;
        this.axis = null;
        return this.angle(now);
      }
      if (this.axis) {
        const rx = pt.x - this.peak.x, ry = pt.y - this.peak.y;
        const proj = rx * this.axis.x + ry * this.axis.y;
        if (proj > 0) {
          this.peak = pt;
          this.peakAt = now;
          return this.angle(now);
        }
        const dist = Math.hypot(rx, ry);
        if (dist < this.minStroke) return this.angle(now);
        if (now - this.peakAt <= 700 && proj <= this.reversalCos * dist) {
          this.started = now;
          this.latched = true;
          this.axis = null;
          return this.angle(now);
        }
        this.origin = this.peak;
        this.axis = null;
      }
      if (this.origin) {
        const dx = pt.x - this.origin.x, dy = pt.y - this.origin.y;
        const d = Math.hypot(dx, dy);
        if (d >= this.minStroke) {
          this.axis = { x: dx / d, y: dy / d };
          this.peak = pt;
          this.peakAt = now;
        }
      }
      return this.angle(now);
    }
    angle(now) {
      if (this.started === null) return 0;
      const elapsed = now - this.started;
      if (elapsed >= this.duration) {
        this.started = null;
        return 0;
      }
      const ease = (t) => (1 - Math.cos(Math.PI * Math.min(1, Math.max(0, t)))) / 2;
      if (elapsed < this.lean) return 14 * ease(elapsed / this.lean);
      const ret = elapsed - (this.lean + this.hold);
      if (ret <= 0) return 14;
      return 14 * (1 - ease(ret / this.straighten));
    }
  }

  class AssetStore {
    constructor() {
      this.images = new Map();
      this.json = new Map();
      this.patMeta = null;
    }
    loadImage(url) {
      if (this.images.has(url)) return this.images.get(url);
      const p = new Promise((resolve, reject) => {
        const img = new Image();
        img.decoding = 'async';
        img.onload = () => resolve(img);
        img.onerror = () => reject(new Error(`Failed to load ${url}`));
        img.src = url;
      });
      this.images.set(url, p);
      return p;
    }
    getSync(url) {
      const p = this.images.get(url);
      return p && p._img ? p._img : null;
    }
    prefetch(url) {
      if (!this.images.has(url)) {
        const p = this.loadImage(url);
        p.then((img) => { p._img = img; }).catch(() => {});
      }
      return this.images.get(url);
    }
    async getImage(url) {
      const p = this.prefetch(url);
      const img = await p;
      p._img = img;
      return img;
    }
    async getJson(url) {
      if (this.json.has(url)) return this.json.get(url);
      const p = fetch(url).then((r) => (r.ok ? r.json() : null)).catch(() => null);
      this.json.set(url, p);
      return p;
    }
    prefetchCoatCore(coat) {
      const keys = ['rest', 'rest-blink', 'hover', 'hover-blink', 'full', 'full-blink', 'full-gaze', 'curious-head', 'curious-underlay'];
      keys.forEach((k) => this.prefetch(`${ASSET_BASE}/${coat}-${k}.webp`));
    }
    prefetchCoatRestExtras(coat) {
      ['full-nap', 'full-nap-left', 'wag-atlas'].forEach((k) => this.prefetch(`${ASSET_BASE}/${coat}-${k}.webp`));
      this.prefetch(`${ASSET_BASE}/sleep-marks.webp`);
      this.prefetch(`${ASSET_BASE}/sleep-marks-left.webp`);
    }
    prefetchCoatWander(coat) {
      this.prefetch(`${ASSET_BASE}/${coat}-walk-atlas.webp`);
      this.prefetch(`${ASSET_BASE}/${coat}-walk-blink.webp`);
      for (let i = 0; i < 6; i++) this.prefetch(`${ASSET_BASE}/${coat}-ledge-${i}.webp`);
    }
    prefetchCoatPat(coat) {
      for (const part of ['expression', 'shake', 'tail']) this.prefetch(ASSET_BASE + '/pat/head-pat-' + coat + '-' + part + '.webp');
      this.prefetch(ASSET_BASE + '/pat/head-pat-mitten.png');
    }
  }

  class ShibaPetEngine {
    constructor(opts) {
      this.actor = opts.actor;
      this.canvas = opts.canvas;
      this.ctx = this.canvas.getContext('2d');
      this.bubbleEl = opts.bubbleEl;
      this.onChange = opts.onChange || (() => {});
      this.onRightClick = opts.onRightClick || (() => {});
      this.onBubbleClick = opts.onBubbleClick || (() => {});
      this.onDockHoverTasks = opts.onDockHoverTasks || (() => {});

      this.assets = new AssetStore();
      this.ledgeBounds = null;
      this.walkBlinkOffsets = null;
      this.patMeta = null;

      // Scratch canvas for gaze masking & pat head composition
      this.scratch = document.createElement('canvas');
      this.scratchCtx = this.scratch.getContext('2d');

      // State
      this.coat = 'black';
      this.scale = 1.5;
      this.portrait = opts.portrait || null;
      this.mode = this.portrait ? 'rest' : 'edge';
      this.edge = 'right';
      this.dockHover = false;
      this.dockY = Math.min(280, Math.max(140, window.innerHeight * 0.34));
      this.pos = { x: window.innerWidth - 150, y: Math.min(360, window.innerHeight * 0.48) };
      this.mirrored = false;
      this.inverted = false;
      this.hiddenForFetch = false;

      // Spontaneous & reactive animation clocks
      this.pointer = { x: window.innerWidth * 0.5, y: window.innerHeight * 0.5, insidePet: false, hoverable: true };
      this.gaze = { x: 0, y: 0 };
      this.blinkStart = -9999;
      this.nextAutoBlink = performance.now() + 2600;
      this.wagStart = -9999;
      this.nextWagAt = performance.now() + 5500;
      this.napLevel = 0;
      this.napRequested = false;
      this.sleepSince = null;
      this.curious = new CuriousTiltDetector();

      // Head pat animation
      this.pat = null;

      // Drag & click detection
      this.drag = null;
      this.lastTap = null;

      // Wandering state (ground floor + DOM card ledges + viewport wall/ceiling rim!)
      this.wander = {
        phase: 'walk', // walk | climb | rim_wall | rim_ceiling | rest_pause
        x: window.innerWidth * 0.6,
        y: window.innerHeight - 86,
        facingRight: true,
        walkPhase: 0,
        pauseUntil: 0,
        ledge: null, // { el, side, anchorX, anchorY, frame, dir, holdUntil }
        rim: null,   // { side: 'left'|'right', dirY: -1|1, y, ceiling: false, x, dirX }
        cooldownUntil: 0,
      };

      // Codex status bubble
      this.codexEnabled = false;
      this.codexMood = 'idle'; // idle | working | attention | complete
      this.codexCount = 0;

      this._lastTs = performance.now();
      this._raf = 0;
      this.ready = this._init(this.portrait);
    }

    async _init(home) {
      this.assets.prefetchCoatCore(this.coat);
      const [ledgeBounds, walkBlinkOffsets, siteData] = await Promise.all([
        this.assets.getJson(`${ASSET_BASE}/ledge-bounds.json`),
        this.assets.getJson(`${ASSET_BASE}/walk-blink-offsets.json`),
        this.assets.getJson('assets/site-data.json'),
        this.assets.getImage(ASSET_BASE + '/' + this.coat + '-full.webp'),
      ]);
      this.ledgeBounds = ledgeBounds;
      this.walkBlinkOffsets = walkBlinkOffsets;
      this.hasPat = Boolean(siteData?.pat);
      this.lastInteraction = performance.now();
      if (home) home.style.opacity = '0';
      this._bindEvents();
      this.onChange();
      this._loop(performance.now());
    }

    attachPortrait(image) {
      this.mode = 'rest';
      this.portrait = image;
      this.mirrored = false;
      this.inverted = false;
      this.dockHover = false;
      this.napRequested = false;
      this.napLevel = 0;
      this.lastInteraction = performance.now();
    }

    detachPortrait() {
      this.portrait = null;
    }

    _bindEvents() {
      window.addEventListener('pointermove', (e) => {
        if (e.target === this.canvas || this.drag) this.lastInteraction = performance.now();
        this.pointer.x = e.clientX;
        this.pointer.y = e.clientY;
        this.pointer.hoverable = e.pointerType !== 'touch';
        if (this.drag) {
          this._onDragMove(e);
          return;
        }
        if (this.mode === 'rest' && !this.pat && !this.hiddenForFetch) {
          const rect = this.actor.getBoundingClientRect();
          const inside = e.clientX >= rect.left && e.clientX <= rect.right && e.clientY >= rect.top && e.clientY <= rect.bottom;
          this.pointer.insidePet = inside;
          if (inside) {
            const lx = ((e.clientX - rect.left) / rect.width) * 330;
            const ly = ((e.clientY - rect.top) / rect.height) * 189;
            this.curious.sample({ x: this.mirrored ? 330 - lx : lx, y: ly }, performance.now());
          } else {
            this.curious.sample(null, performance.now());
          }
        }
      }, { passive: true });

      this.actor.addEventListener('keydown', e => {
        if (e.key === 'ContextMenu' || (e.shiftKey && e.key === 'F10')) {
          e.preventDefault();
          const box = this.actor.getBoundingClientRect();
          this.onRightClick(box.left, box.top);
        } else if (e.key === 'Enter' || e.key === ' ') {
          e.preventDefault();
          if (this.mode === 'rest') this.triggerPat();
          else if (this.mode === 'nap') this.wakeUp();
          else this.setMode('rest');
        }
      });
      this.bubbleEl.addEventListener('keydown', e => {
        if (e.key === 'Enter' || e.key === ' ') { e.preventDefault(); this.onBubbleClick(); }
      });
      this.actor.addEventListener('pointerenter', () => {
        if (this.mode === 'edge' && !this.drag) {
          this.dockHover = true;
          this.triggerBlink();
          if (this.codexEnabled && this.codexMood !== 'idle') {
            this.onDockHoverTasks(true);
          }
        }
      });

      this.actor.addEventListener('pointerleave', () => {
        if (this.mode === 'edge') {
          this.dockHover = false;
        }
        this.pointer.insidePet = false;
        this.curious.leave();
      });

      this.actor.addEventListener('pointerdown', (e) => {
        if (e.button === 2) {
          e.preventDefault();
          this.onRightClick(e.clientX, e.clientY);
          return;
        }
        if (e.button !== 0) return;
        e.preventDefault();
        this.actor.setPointerCapture(e.pointerId);
        const rect = this.actor.getBoundingClientRect();
        this.drag = {
          id: e.pointerId,
          startX: e.clientX,
          startY: e.clientY,
          offsetX: e.clientX - (rect.left + rect.width / 2),
          offsetY: e.clientY - (rect.top + rect.height / 2),
          moved: false,
        };
      });

      this.actor.addEventListener('pointerup', (e) => {
        if (!this.drag || this.drag.id !== e.pointerId) return;
        const wasMoved = this.drag.moved;
        this.drag = null;
        this.actor.classList.remove('dragging');
        if (wasMoved) {
          this._finishDrag(e.clientX, e.clientY);
        } else {
          this._onClick(e);
        }
      });

      this.actor.addEventListener('pointercancel', () => {
        this.drag = null;
        this.actor.classList.remove('dragging');
      });

      this.actor.addEventListener('contextmenu', (e) => {
        e.preventDefault();
        this.onRightClick(e.clientX, e.clientY);
      });

      if (this.bubbleEl) {
        this.bubbleEl.addEventListener('click', (e) => {
          e.stopPropagation();
          this.onBubbleClick();
        });
      }

      window.addEventListener('resize', () => {
        this.dockY = Math.min(Math.max(100, this.dockY), Math.max(120, window.innerHeight - 130));
        this.pos.x = Math.min(Math.max(60, this.pos.x), Math.max(80, window.innerWidth - 60));
        this.pos.y = Math.min(Math.max(90, this.pos.y), Math.max(110, window.innerHeight - 90));
      });
    }

    _onDragMove(e) {
      if (!this.drag) return;
      const dist = Math.hypot(e.clientX - this.drag.startX, e.clientY - this.drag.startY);
      if (!this.drag.moved && dist < 6) return;
      if (!this.drag.moved) {
        this.detachPortrait();
        this.drag.moved = true;
        this.actor.classList.add('dragging');
        this.curious.cancel();
        this.cancelPat();
        this.napRequested = false;
        this.napLevel = 0;
        if (this.mode === 'edge' || this.mode === 'wander' || this.mode === 'nap') {
          this.mode = 'rest';
          this.inverted = false;
          this.onChange();
        }
      }
      this.pos.x = Math.min(Math.max(40, e.clientX - this.drag.offsetX), window.innerWidth - 40);
      this.pos.y = Math.min(Math.max(76, e.clientY - this.drag.offsetY), window.innerHeight - 76);
    }

    _finishDrag(cx, cy) {
      if (cx <= 34) {
        this.dockToEdge('left', cy);
        return;
      }
      if (cx >= window.innerWidth - 34) {
        this.dockToEdge('right', cy);
        return;
      }
      this.mode = 'rest';
      this.onChange();
    }

    _hitsRestingHead(x, y) {
      const image = this.assets.getSync(ASSET_BASE + '/' + this.coat + '-curious-head.webp');
      if (!image) return false;
      if (this.maskImage !== image) {
        const canvas = document.createElement('canvas');
        canvas.width = image.width; canvas.height = image.height;
        const ctx = canvas.getContext('2d');
        ctx.drawImage(image, 0, 0);
        this.mask = ctx.getImageData(0, 0, image.width, image.height).data;
        this.maskImage = image;
      }
      const box = this.actor.getBoundingClientRect();
      const u = (x - box.left) / box.width, v = (y - box.top) / box.height;
      const ix = Math.floor((this.mirrored ? 1 - u : u) * image.width), iy = Math.floor(v * image.height);
      return ix >= 0 && ix < image.width && iy >= 0 && iy < image.height && this.mask[(iy * image.width + ix) * 4 + 3] > 32;
    }

    _onClick(e) {
      const now = performance.now();
      if (this.mode === 'edge') {
        this.leaveEdge();
        return;
      }
      if (this.mode === 'nap' || this.napLevel > 0.05) {
        this.wakeUp();
        return;
      }
      if (this.mode === 'wander') {
        this.setMode('rest');
        return;
      }
      if (this.mode === 'rest') {
        if (this.portrait) { this.triggerPat(); return; }
        // Double click on head triggers the new head-pat animation!
        const hit = this._hitsRestingHead(e.clientX, e.clientY);
        if (hit && this.lastTap && now - this.lastTap.t <= 360 && Math.hypot(e.clientX - this.lastTap.x, e.clientY - this.lastTap.y) <= 14) {
          this.lastTap = null;
          this.triggerPat(true);
          return;
        }
        this.lastTap = hit ? { t: now, x: e.clientX, y: e.clientY } : null;
        this.triggerBlink();
        if (this.codexEnabled && this.codexMood !== 'idle') {
          this.onBubbleClick();
        }
      }
    }

    // ---------- Public Controls ----------
    setCoat(coat) {
      if (!COATS.includes(coat) || this.coat === coat) return;
      this.coat = coat;
      this.assets.prefetchCoatCore(coat);
      this.assets.prefetchCoatRestExtras(coat);
      this.assets.prefetchCoatPat(coat);
      if (this.mode === 'wander') this.assets.prefetchCoatWander(coat);
      this.onChange();
    }

    setScale(scale) {
      this.detachPortrait();
      this.scale = Math.min(2.5, Math.max(1.25, Number(scale) || 1.5));
      this.onChange();
    }

    setCodexState({ enabled, mood, count }) {
      if (typeof enabled === 'boolean') this.codexEnabled = enabled;
      if (mood) this.codexMood = mood;
      if (typeof count === 'number') this.codexCount = count;
      this.onChange();
    }

    setHiddenForFetch(hidden) {
      if (hidden) this.cancelPat();
      this.hiddenForFetch = hidden;
      this.actor.style.visibility = hidden ? 'hidden' : 'visible';
      if (hidden && this.bubbleEl) this.bubbleEl.classList.remove('visible');
    }

    dockToEdge(side, y) {
      this.cancelPat();
      this.curious.cancel();
      this.napRequested = false;
      this.napLevel = 0;
      this.inverted = false;
      this.edge = side || (this.pos.x < window.innerWidth * 0.5 ? 'left' : 'right');
      if (typeof y === 'number') {
        this.dockY = Math.min(Math.max(104, y), window.innerHeight - 130);
      }
      this.dockHover = false;
      this.mode = 'edge';
      this.onChange();
    }

    leaveEdge() {
      this.detachPortrait();
      this.lastInteraction = performance.now();
      this.mode = 'rest';
      this.dockHover = false;
      this.mirrored = this.edge === 'left';
      this.pos.x = this.edge === 'right'
        ? Math.max(120, window.innerWidth - 150 * this.scale)
        : Math.min(window.innerWidth - 120, 150 * this.scale);
      this.pos.y = Math.min(Math.max(140, this.dockY + 12), window.innerHeight - 120);
      this.triggerBlink();
      this.onChange();
    }

    wakeUp() {
      this.lastInteraction = performance.now();
      this.napRequested = false;
      if (this.mode === 'nap') this.mode = 'rest';
      this.triggerBlink();
      this.onChange();
    }

    triggerBlink() {
      this.blinkStart = performance.now();
    }

    triggerCuriousTilt() {
      if (this.mode !== 'rest') {
        this.setMode('rest');
      }
      this.cancelPat();
      this.napRequested = false;
      this.napLevel = 0;
      this.curious.trigger(performance.now());
      this.onChange();
    }

    async triggerPat(withCursor = true) {
      await this.ready;
      if (!this.hasPat) return;
      this.patMeta ??= await this.assets.getJson(ASSET_BASE + '/pat/head-pat-motion.json');
      if (!this.patMeta) return;
      if (this.mode !== 'rest') {
        this.setMode('rest');
      }
      this.curious.cancel();
      this.napRequested = false;
      this.napLevel = 0;
      this.assets.prefetchCoatPat(this.coat);
      this.pat = {
        start: null,
        showGlove: withCursor,
      };
      this.onChange();
    }

    cancelPat() {
      this.pat = null;
      this.actor.classList.remove('pat-cursor');
    }

    setMode(nextMode) {
      if (nextMode !== 'rest' && nextMode !== 'nap') this.detachPortrait();
      this.lastInteraction = performance.now();
      if (nextMode === 'edge') {
        this.dockToEdge();
        return;
      }
      this.cancelPat();
      this.curious.cancel();
      this.inverted = false;

      if (nextMode === 'rest') {
        if (this.mode === 'edge') {
          this.leaveEdge();
          return;
        }
        this.napRequested = false;
        this.mode = 'rest';
        this.pos.x = Math.min(Math.max(100, this.pos.x), window.innerWidth - 100);
        this.pos.y = Math.min(Math.max(110, this.pos.y), window.innerHeight - 105);
        this.onChange();
        return;
      }

      if (nextMode === 'nap') {
        if (this.mode === 'edge') this.leaveEdge();
        this.assets.prefetchCoatRestExtras(this.coat);
        this.napRequested = true;
        this.mode = 'nap';
        this.onChange();
        return;
      }

      if (nextMode === 'wander') {
        if (this.mode === 'edge') this.leaveEdge();
        this.assets.prefetchCoatWander(this.coat);
        this.napRequested = false;
        this.napLevel = 0;
        this.mode = 'wander';
        this.wander.phase = 'walk';
        this.wander.x = Math.min(Math.max(90, this.pos.x), window.innerWidth - 90);
        this.wander.y = Math.min(window.innerHeight - 86, Math.max(160, this.pos.y));
        this.wander.facingRight = this.wander.x < window.innerWidth * 0.5;
        this.wander.ledge = null;
        this.wander.rim = null;
        this.wander.cooldownUntil = performance.now() + 900;
        this.onChange();
      }
    }

    getAnchorForFetch() {
      if (this.mode === 'edge') {
        return {
          x: this.edge === 'right' ? window.innerWidth - 180 : 180,
          y: Math.min(window.innerHeight - 130, Math.max(180, this.dockY + 50)),
          mirrored: this.edge === 'left',
        };
      }
      const r = this.actor.getBoundingClientRect();
      return {
        x: r.left + r.width * 0.5,
        y: r.bottom - 10,
        mirrored: this.mirrored,
      };
    }

    // ---------- Geometry & Ledge Discovery ----------
    _collectVisibleLedges() {
      const nodes = document.querySelectorAll('[data-ledge]');
      const out = [];
      const vh = window.innerHeight, vw = window.innerWidth;
      for (const el of nodes) {
        const r = el.getBoundingClientRect();
        if (r.width < 140 || r.height < 80) continue;
        if (r.top < 86 || r.top > vh - 120) continue;
        if (r.right < 80 || r.left > vw - 80) continue;
        out.push({ el, rect: r });
      }
      return out;
    }

    // ---------- Main Loop ----------
    _loop(now) {
      const dt = Math.min(0.05, Math.max(0.001, (now - this._lastTs) / 1000));
      this._lastTs = now;

      if (!this.hiddenForFetch) {
        this._update(now, dt);
        this._render(now);
        this._updateBubblePosition();
      }
      this._raf = requestAnimationFrame((ts) => this._loop(ts));
    }

    _update(now, dt) {
      // Automatic natural blink
      if (now >= this.nextAutoBlink && this.mode !== 'nap' && !this.pat) {
        this.blinkStart = now;
        this.nextAutoBlink = now + 3200 + Math.random() * 4400;
      }

      // Nap progression (8 frames over 0.79s to sleep, 0.30s to wake)
      if (this.mode === 'rest' && !this.drag && !this.pat && !this.codexEnabled && now - this.lastInteraction >= 180000) this.setMode('nap');
      const wantSleep = this.mode === 'nap' && this.napRequested;
      if (wantSleep) {
        this.napLevel = REDUCED_MOTION.matches ? 1 : Math.min(1, this.napLevel + dt / 0.79);
        if (this.napLevel >= 0.99 && this.sleepSince === null) this.sleepSince = now;
      } else {
        this.napLevel = REDUCED_MOTION.matches ? 0 : Math.max(0, this.napLevel - dt / 0.3);
        this.sleepSince = null;
      }

      // Spontaneous awake tail wag while resting
      if (this.mode === 'rest' && !this.pat && this.napLevel === 0 && !REDUCED_MOTION.matches) {
        if (now >= this.nextWagAt) {
          this.assets.prefetchCoatRestExtras(this.coat);
          this.wagStart = now;
          this.nextWagAt = now + 6800 + Math.random() * 7200;
        }
        // Smooth gaze tracking toward pointer (PetGaze.swift math)
        const rect = this.actor.getBoundingClientRect();
        if (rect.width > 0) {
          const eyeX = this.mirrored ? rect.right - rect.width * 0.21474 : rect.left + rect.width * 0.21474;
          const eyeY = rect.top + rect.height * 0.45695;
          const dx = (this.pointer.x - eyeX) * (this.mirrored ? -1 : 1);
          const dy = this.pointer.y - eyeY;
          const dist = Math.hypot(Math.hypot(dx, dy), rect.width * 0.17);
          const tx = dx / dist, ty = dy / dist;
          const alpha = 1 - Math.exp(-dt / 0.052);
          this.gaze.x += (tx - this.gaze.x) * alpha;
          this.gaze.y += (ty - this.gaze.y) * alpha;
        }
      }

      // Head-pat timeline completion
      if (this.pat && this.pat.start !== null && this.patMeta) {
        const total = REDUCED_MOTION.matches ? this.patMeta.reducedDuration : this.patMeta.duration;
        if (now - this.pat.start >= total * 1000) {
          this.cancelPat();
        }
      }

      // Wandering movement (ground + climbing DOM card ledges + wall/ceiling rim!)
      if (this.mode === 'wander') {
        this._updateWander(now, dt);
      }
    }

    _updateWander(now, dt) {
      const w = this.wander;
      const vw = window.innerWidth;
      const vh = window.innerHeight;
      const floorY = vh - 86;
      const speed = 78 * this.scale;

      if (w.phase === 'climb' && w.ledge) {
        const leg = w.ledge;
        const rect = leg.el.getBoundingClientRect();
        leg.anchorX = leg.side === 'left' ? rect.left : rect.right;
        leg.anchorY = rect.top;

        if (leg.holdUntil && now < leg.holdUntil) {
          // Perched comfortably on top of the card!
          this.pos.x = leg.anchorX + (leg.side === 'left' ? 56 * this.scale : -56 * this.scale);
          this.pos.y = leg.anchorY - 12 * this.scale;
          return;
        }
        if (leg.holdUntil && now >= leg.holdUntil) {
          // Hop off onto walking across the top of the card or back down
          leg.holdUntil = null;
          w.phase = 'walk';
          w.x = Math.min(Math.max(rect.left + 44, leg.anchorX + (leg.side === 'left' ? 48 : -48)), rect.right - 44);
          w.y = rect.top;
          w.facingRight = leg.side === 'left';
          w.ledge = null;
          w.cooldownUntil = now + 2600;
          return;
        }
        leg.frame += dt * 28;
        if (leg.frame >= 128) {
          leg.frame = 128;
          leg.holdUntil = now + 2200;
        }
        return;
      }

      if (w.phase === 'rim_wall' && w.rim) {
        const rim = w.rim;
        w.walkPhase = (w.walkPhase + dt * 13) % 24;
        rim.y += rim.dirY * speed * 0.72 * dt;
        if (rim.dirY < 0 && rim.y <= 76) {
          // Reached top of viewport -> walk upside down across ceiling!
          rim.y = 76;
          w.phase = 'rim_ceiling';
          w.x = rim.side === 'right' ? vw - 60 : 60;
          w.y = 66;
          w.facingRight = rim.side === 'left';
          this.inverted = true;
          return;
        }
        if (rim.dirY > 0 && rim.y >= floorY) {
          w.phase = 'walk';
          w.y = floorY;
          w.x = rim.side === 'right' ? vw - 70 : 70;
          w.facingRight = rim.side === 'left';
          w.rim = null;
          w.cooldownUntil = now + 2400;
          this.inverted = false;
          return;
        }
        return;
      }

      if (w.phase === 'rim_ceiling') {
        this.inverted = true;
        w.walkPhase = (w.walkPhase + dt * 15) % 24;
        w.x += (w.facingRight ? 1 : -1) * speed * dt;
        if (w.facingRight && w.x >= vw - 52) {
          this.inverted = false;
          w.phase = 'rim_wall';
          w.rim = { side: 'right', dirY: 1, y: 84 };
          return;
        }
        if (!w.facingRight && w.x <= 52) {
          this.inverted = false;
          w.phase = 'rim_wall';
          w.rim = { side: 'left', dirY: 1, y: 84 };
          return;
        }
        return;
      }

      // Ground / card-top walking
      this.inverted = false;
      w.walkPhase = (w.walkPhase + dt * 15) % 24;
      w.x += (w.facingRight ? 1 : -1) * speed * dt;

      // Gently descend toward floor if walked off a card top
      const ledges = this._collectVisibleLedges();
      const supporting = ledges.find((l) => w.x >= l.rect.left + 12 && w.x <= l.rect.right - 12 && Math.abs(w.y - l.rect.top) < 16);
      if (supporting) {
        w.y = supporting.rect.top;
      } else if (w.y < floorY) {
        w.y = Math.min(floorY, w.y + 220 * dt);
      } else {
        w.y = floorY;
      }

      // Check if we can climb a nearby card ledge!
      if (now >= w.cooldownUntil && this.ledgeBounds && Math.abs(w.y - floorY) < 40) {
        for (const l of ledges) {
          if (l.rect.top < 140 || l.rect.top > floorY - 30) continue;
          const nearLeft = w.facingRight && Math.abs(w.x - (l.rect.left - 18)) < 26 && Math.abs(l.rect.bottom - floorY) < 260;
          const nearRight = !w.facingRight && Math.abs(w.x - (l.rect.right + 18)) < 26 && Math.abs(l.rect.bottom - floorY) < 260;
          if ((nearLeft || nearRight) && Math.random() < 0.55) {
            w.phase = 'climb';
            w.ledge = {
              el: l.el,
              side: nearLeft ? 'left' : 'right',
              anchorX: nearLeft ? l.rect.left : l.rect.right,
              anchorY: l.rect.top,
              frame: 0,
              holdUntil: null,
            };
            this.mirrored = nearRight;
            return;
          }
        }
      }

      // Reached left or right browser edge -> climb wall or turn around!
      if (w.facingRight && w.x >= vw - 52) {
        if (now >= w.cooldownUntil && vw > 720 && Math.random() < 0.55) {
          w.phase = 'rim_wall';
          w.rim = { side: 'right', dirY: -1, y: w.y };
        } else {
          w.x = vw - 52;
          w.facingRight = false;
        }
      } else if (!w.facingRight && w.x <= 52) {
        if (now >= w.cooldownUntil && vw > 720 && Math.random() < 0.55) {
          w.phase = 'rim_wall';
          w.rim = { side: 'left', dirY: -1, y: w.y };
        } else {
          w.x = 52;
          w.facingRight = true;
        }
      }

      this.pos.x = w.x;
      this.pos.y = w.y;
      this.mirrored = !w.facingRight;
    }

    // ---------- Rendering ----------
    _setActorBox(left, top, width, height, canvasW, canvasH, flipX = false, flipY = false) {
      if (this.canvas.width !== canvasW || this.canvas.height !== canvasH) {
        this.canvas.width = canvasW;
        this.canvas.height = canvasH;
      }
      this.actor.style.left = `${left.toFixed(1)}px`;
      this.actor.style.top = `${top.toFixed(1)}px`;
      this.actor.style.width = `${width.toFixed(1)}px`;
      this.actor.style.height = `${height.toFixed(1)}px`;
      const sx = flipX ? -1 : 1;
      const sy = flipY ? -1 : 1;
      this.actor.style.transform = sx === 1 && sy === 1 ? 'none' : `scale(${sx}, ${sy})`;
    }

    _render(now) {
      if (this.portrait) {
        const rect = this.portrait.getBoundingClientRect();
        // Scrolling only docks Shiba until its spot on the desk is visible again.
        if (rect.bottom < 72 || rect.top >= innerHeight) {
          if (this.mode !== 'edge') this.dockToEdge('right');
        } else {
          if (this.mode === 'edge') {
            this.attachPortrait(this.portrait);
            this.onChange();
          }
          this.pos = {x: rect.left + rect.width / 2, y: rect.top + rect.height / 2};
        }
      }
      const ctx = this.ctx;
      const blinkPhase = blinkPhaseAt(now - this.blinkStart);

      // 1. Edge Peek (docked)
      if (this.mode === 'edge') {
        const pose = this.dockHover ? 'hover' : 'rest';
        const img = this.assets.getSync(`${ASSET_BASE}/${this.coat}-${pose}.webp`);
        const blinkImg = blinkPhase > 0 ? this.assets.getSync(`${ASSET_BASE}/${this.coat}-${pose}-blink.webp`) : null;
        const w = METRICS.headWidth * this.scale;
        const h = (w * METRICS.dockSize.h) / METRICS.dockSize.w;
        const exposed = (pose === 'hover' ? 34.4 : 24) * this.scale;
        const left = this.edge === 'right' ? window.innerWidth - exposed : exposed - w;
        this._setActorBox(left, this.dockY, w, h, METRICS.dockSize.w, METRICS.dockSize.h, this.edge === 'left', false);
        ctx.clearRect(0, 0, METRICS.dockSize.w, METRICS.dockSize.h);
        if (img) ctx.drawImage(img, 0, 0);
        if (blinkImg && blinkPhase > 0) {
          const fw = blinkImg.width / 5;
          ctx.drawImage(blinkImg, (blinkPhase - 1) * fw, 0, fw, blinkImg.height, 0, 0, METRICS.dockSize.w, METRICS.dockSize.h);
        }
        return;
      }

      // 2. Wandering (walk / ledge climb / rim wall / inverted ceiling)
      if (this.mode === 'wander') {
        this._renderWander(now, blinkPhase);
        return;
      }

      // 3. Head-Pat preview animation (active on resting Shiba)
      if (this.pat && this.patMeta) {
        this._renderPat(now);
        return;
      }

      // 4. Desktop Rest & Nap
      const displayScale = this.portrait ? this.portrait.clientWidth / 110 : this.scale;
      const fullW = (METRICS.fullSize.w / 3) * displayScale;
      const fullH = (METRICS.fullSize.h / 3) * displayScale;
      const left = this.pos.x - fullW / 2;
      const top = this.pos.y - fullH / 2;
      const napFrame = Math.round(this.napLevel * 8);

      if (napFrame > 0) {
        const sheetName = this.mirrored ? `${this.coat}-full-nap-left.webp` : `${this.coat}-full-nap.webp`;
        const napSheet = this.assets.getSync(`${ASSET_BASE}/${sheetName}`);
        this._setActorBox(left, top, fullW, fullH, 330, 189, false, false);
        ctx.clearRect(0, 0, 330, 189);
        if (napSheet) {
          const idx = Math.min(7, Math.max(0, napFrame - 1));
          const tw = napSheet.width / 4, th = napSheet.height / 2;
          ctx.drawImage(napSheet, (idx % 4) * tw, Math.floor(idx / 4) * th, tw, th, 0, 0, 330, 189);
        }
        if (napFrame === 8 && this.sleepSince !== null) {
          const zName = this.mirrored ? 'sleep-marks-left.webp' : 'sleep-marks.webp';
          const zSheet = this.assets.getSync(`${ASSET_BASE}/${zName}`);
          if (zSheet) {
            const zIdx = Math.floor(((now - this.sleepSince) / 1000) * 18) % 144;
            const zx = (zIdx % 12) * 80, zy = Math.floor(zIdx / 12) * 80;
            const dx = this.mirrored ? 330 - 176 - 40 : 176 - 40;
            ctx.drawImage(zSheet, zx, zy, 80, 80, dx, 43 - 40, 80, 80);
          }
        }
        return;
      }

      // Awake resting portrait: wag + curious head tilt + binocular gaze + eyelids
      this._setActorBox(left, top, fullW, fullH, 330, 189, this.mirrored, false);
      ctx.clearRect(0, 0, 330, 189);

      const wagElapsed = now - this.wagStart;
      const wagDuration = (METRICS.wagFrames / METRICS.wagFps) * 1000;
      let tailFrame = 0;
      if (wagElapsed >= 0 && wagElapsed < wagDuration) {
        tailFrame = Math.min(METRICS.wagFrames - 1, Math.floor((wagElapsed / 1000) * METRICS.wagFps));
      }

      const wagSheet = tailFrame > 0 ? this.assets.getSync(`${ASSET_BASE}/${this.coat}-wag-atlas.webp`) : null;
      const baseImg = this.assets.getSync(`${ASSET_BASE}/${this.coat}-full.webp`);
      const tiltAngle = this.curious.angle(now);

      const drawBase = (targetCtx) => {
        if (wagSheet && tailFrame > 0) {
          const col = tailFrame % METRICS.wagCols;
          const row = Math.floor(tailFrame / METRICS.wagCols);
          targetCtx.drawImage(wagSheet, col * 330, row * 189, 330, 189, 0, 0, 330, 189);
        } else if (baseImg) {
          targetCtx.drawImage(baseImg, 0, 0, 330, 189);
        }
      };

      const drawEyes = (targetCtx) => {
        const gazeSheet = this.assets.getSync(`${ASSET_BASE}/${this.coat}-full-gaze.webp`);
        const blinkSheet = this.assets.getSync(`${ASSET_BASE}/${this.coat}-full-blink.webp`);
        const radius = Math.hypot(this.gaze.x, this.gaze.y);
        if (gazeSheet && blinkPhase !== 3 && radius > 0.02) {
          const gw = gazeSheet.width / 6, gh = gazeSheet.height / 3;
          const gain = (s) => Math.tanh(radius * s) / (radius * s);
          const ox = this.gaze.x * gain(2.18);
          const oy = this.gaze.y * gain(3);
          const openness = [1, 0.64, 0.24, 0, 0.37, 0.75][blinkPhase] ?? 1;

          // Backing (row 0)
          targetCtx.drawImage(gazeSheet, blinkPhase * gw, 0, gw, gh, 0, 0, 330, 189);

          // Pupils (row 1) clipped by aperture (row 2) on scratch canvas
          if (this.scratch.width !== 330 || this.scratch.height !== 189) {
            this.scratch.width = 330;
            this.scratch.height = 189;
          }
          const sctx = this.scratchCtx;
          sctx.clearRect(0, 0, 330, 189);
          sctx.globalCompositeOperation = 'source-over';
          sctx.drawImage(gazeSheet, blinkPhase * gw, 2 * gh, gw, gh, 0, 0, 330, 189);
          sctx.globalCompositeOperation = 'source-in';
          sctx.drawImage(
            gazeSheet,
            blinkPhase * gw,
            gh,
            gw,
            gh,
            330 * 0.020026 * ox,
            189 * 0.021477 * oy * openness,
            330,
            189
          );
          sctx.globalCompositeOperation = 'source-over';
          targetCtx.drawImage(this.scratch, 0, 0);
        } else if (blinkSheet && blinkPhase > 0) {
          const fw = blinkSheet.width / 5;
          targetCtx.drawImage(blinkSheet, (blinkPhase - 1) * fw, 0, fw, blinkSheet.height, 0, 0, 330, 189);
        }
      };

      if (Math.abs(tiltAngle) > 0.05) {
        const underlay = this.assets.getSync(`${ASSET_BASE}/${this.coat}-curious-underlay.webp`);
        const head = this.assets.getSync(`${ASSET_BASE}/${this.coat}-curious-head.webp`);
        if (underlay && head) {
          // Underlay left of seam
          ctx.save();
          ctx.beginPath();
          ctx.rect(0, 0, tailFrame > 0 ? METRICS.curiousSeam : 330, 189);
          ctx.clip();
          ctx.drawImage(underlay, 0, 0, 330, 189);
          ctx.restore();
          // Wagging tail right of seam
          if (tailFrame > 0) {
            ctx.save();
            ctx.beginPath();
            ctx.rect(METRICS.curiousSeam, 0, 330 - METRICS.curiousSeam, 189);
            ctx.clip();
            drawBase(ctx);
            ctx.restore();
          }
          // Rotating head + eyes around neck pivot (76, 132)
          ctx.save();
          ctx.translate(METRICS.curiousNeck.x, METRICS.curiousNeck.y);
          ctx.rotate((tiltAngle * Math.PI) / 180);
          ctx.translate(-METRICS.curiousNeck.x, -METRICS.curiousNeck.y);
          ctx.drawImage(head, 0, 0, 330, 189);
          drawEyes(ctx);
          ctx.restore();
          return;
        }
      }

      drawBase(ctx);
      drawEyes(ctx);
    }

    _renderPat(now) {
      // Same clock, matrices, sprite sheet registration and gutters as HeadPatArtwork.swift.
      const clock = this.patMeta;
      const sheet = part => this.assets.getSync(ASSET_BASE + '/pat/head-pat-' + this.coat + '-' + part + '.webp');
      const body = this.assets.getSync(ASSET_BASE + '/' + this.coat + '-curious-underlay.webp');
      const glove = this.assets.getSync(ASSET_BASE + '/pat/head-pat-mitten.png');
      const expression = sheet('expression'), shake = sheet('shake'), tail = sheet('tail');
      if (!body || !glove || !expression || !shake || !tail) return;
      this.pat.start ??= now;
      const frame = Math.floor((now - this.pat.start) * clock.fps / 1000);
      const step = REDUCED_MOTION.matches ? clock.reduced : clock.steps[Math.min(frame, clock.steps.length - 1)];
      const unit = this.portrait ? this.portrait.clientWidth / 330 : this.scale / 3;
      this._setActorBox(this.pos.x - 189 * unit, this.pos.y - 158.5 * unit, 378 * unit, 253 * unit, 378, 253, this.mirrored);
      const ctx = this.ctx;
      ctx.clearRect(0, 0, 378, 253);
      ctx.save();
      ctx.translate(0, 64);
      const draw = (atlas, index, columns, x, y, width, height) => {
        ctx.drawImage(atlas, index % columns * width, Math.floor(index / columns) * height, width, height, x, y, width, height);
      };
      ctx.drawImage(body, 24, 0, 330, 189);
      if (step.tail > 0) {
        ctx.clearRect(212, 10, 118, 110);
        draw(tail, step.tail, 9, 212, 10, 118, 110);
      }
      if (step.shake >= 0) draw(shake, step.shake, 7, 10, 0, 170, 152);
      else {
        ctx.save(); ctx.transform(...step.head);
        draw(expression, step.expression, 6, 8, 0, 176, 154);
        ctx.restore();
      }
      if (step.opacity > 0 && this.pat.showGlove) {
        ctx.globalAlpha = step.opacity;
        ctx.transform(...step.hand);
        ctx.drawImage(glove, 0, 0, 80, 60);
      }
      ctx.restore();
      this.actor.classList.toggle('pat-cursor', step.opacity > 0 && this.pat.showGlove);
    }

    _renderWander(now, blinkPhase) {
      const ctx = this.ctx;
      const w = this.wander;

      // Climbing a card ledge or wall!
      if ((w.phase === 'climb' && w.ledge) || (w.phase === 'rim_wall' && w.rim)) {
        const frame = w.phase === 'climb'
          ? Math.min(128, Math.max(0, Math.floor(w.ledge.frame)))
          : 105 + (Math.floor(w.walkPhase) % 10);
        const pageIdx = Math.floor(frame / 24);
        const tile = frame % 24;
        const page = this.assets.getSync(`${ASSET_BASE}/${this.coat}-ledge-${pageIdx}.webp`);
        const crop = this.ledgeBounds ? this.ledgeBounds[frame] : null;
        if (page && crop) {
          const [cx, cy, cw, ch] = crop;
          const cellW = page.width / 6, cellH = page.height / 4;
          const sx = (tile % 6) * cellW + cx;
          const sy = Math.floor(tile / 6) * cellH + cy;
          const unit = METRICS.ledgePtPerPx * this.scale;
          const drawW = cw * unit;
          const drawH = ch * unit;
          let left, top, flipX;
          if (w.phase === 'climb') {
            flipX = w.ledge.side === 'right';
            const offX = flipX ? METRICS.ledgeCorner.x - (cx + cw) : cx - METRICS.ledgeCorner.x;
            left = w.ledge.anchorX + offX * unit;
            top = w.ledge.anchorY + (cy - METRICS.ledgeCorner.y) * unit;
          } else {
            flipX = w.rim.side === 'right';
            left = flipX ? window.innerWidth - drawW + 4 : -4;
            top = w.rim.y - drawH * 0.5;
          }
          this._setActorBox(left, top, drawW, drawH, cw, ch, flipX, false);
          ctx.clearRect(0, 0, cw, ch);
          ctx.drawImage(page, sx, sy, cw, ch, 0, 0, cw, ch);
          return;
        }
      }

      // Walking across floor, card top, or inverted ceiling
      const atlas = this.assets.getSync(`${ASSET_BASE}/${this.coat}-walk-atlas.webp`);
      const walkBlink = this.assets.getSync(`${ASSET_BASE}/${this.coat}-walk-blink.webp`);
      const walkW = METRICS.walkTile.w * METRICS.walkPtPerPx * this.scale;
      const walkH = METRICS.walkTile.h * METRICS.walkPtPerPx * this.scale;
      const left = w.x - walkW / 2;
      const top = this.inverted ? 56 : w.y - walkH + 8 * this.scale;
      // Native walk sprites face LEFT; flip horizontally when walking RIGHT.
      this._setActorBox(left, top, walkW, walkH, METRICS.walkTile.w, METRICS.walkTile.h, w.facingRight, this.inverted);
      ctx.clearRect(0, 0, METRICS.walkTile.w, METRICS.walkTile.h);
      if (atlas) {
        const idx = 1 + (Math.floor(w.walkPhase) % 24);
        const col = idx % 5, row = Math.floor(idx / 5);
        ctx.drawImage(atlas, col * 328, row * 314, 328, 314, 0, 0, 328, 314);
        if (walkBlink && blinkPhase > 0 && this.walkBlinkOffsets) {
          const bw = walkBlink.width / 5, bh = walkBlink.height / 25;
          const [bx, by] = this.walkBlinkOffsets[idx];
          ctx.drawImage(walkBlink, (blinkPhase - 1) * bw, idx * bh, bw, bh, bx, by, bw, bh);
        }
      }
    }

    _updateBubblePosition() {
      if (!this.bubbleEl) return;
      const show = this.codexEnabled && this.codexMood !== 'idle' && !this.hiddenForFetch;
      this.bubbleEl.classList.toggle('visible', show);
      if (!show) return;
      const changed = this.bubbleEl.dataset.mood !== this.codexMood || this.bubbleEl.dataset.count !== String(this.codexCount);
      this.bubbleEl.dataset.mood = this.codexMood;
      this.bubbleEl.dataset.count = String(this.codexCount);
      const body = this.bubbleEl.querySelector('.bubble-body');
      if (this.codexMood === 'attention') {
        body.textContent = String(Math.max(1, this.codexCount));
      } else if (this.codexMood === 'complete') {
        body.textContent = '✓';
      } else if (this.codexMood === 'working' && changed) {
        body.innerHTML = '<span class="working-dots"><i></i><i></i><i></i></span>';
      }
      const rect = this.actor.getBoundingClientRect();
      const bx = this.mode === 'edge'
        ? (this.edge === 'right' ? rect.left + 8 : rect.right - 34)
        : rect.left + (this.mirrored ? rect.width * 0.72 : rect.width * 0.28) - 14;
      const by = this.inverted ? rect.bottom + 4 : Math.max(62, rect.top - 22);
      this.bubbleEl.style.left = `${Math.min(Math.max(8, bx), window.innerWidth - 40).toFixed(1)}px`;
      this.bubbleEl.style.top = `${by.toFixed(1)}px`;
    }
  }

  window.ShibaPetEngine = ShibaPetEngine;
})();
