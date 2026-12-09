(() => {
  'use strict';

  const $ = (sel, root = document) => root.querySelector(sel);
  const $$ = (sel, root = document) => Array.from(root.querySelectorAll(sel));

  const languageKey = 'shiba-peek-language';
  function supportedLanguage(value) {
    return value === 'en' || value === 'zh' ? value : null;
  }

  function browserLanguage() {
    const preferences = navigator.languages?.length ? navigator.languages : [navigator.language];
    for (const tag of preferences) {
      const language = supportedLanguage(tag.toLowerCase().split('-')[0]);
      if (language) return language;
    }
    return 'en';
  }

  let preferredLanguage = supportedLanguage(new URLSearchParams(location.search).get('lang'));
  if (!preferredLanguage) {
    try { preferredLanguage = supportedLanguage(localStorage.getItem(languageKey)); }
    catch { /* Storage may be disabled in a private or embedded preview. */ }
  }
  let lang = preferredLanguage || browserLanguage();
  
  let toastTimer = 0;

  // Interactive Codex simulator state
  const codexSim = {
    scenario: 'off', // off | working | attention | complete
    cardOpen: false,
    unreadComplete: false,
    tasks: [],
  };

  function t(key) {
    const dict = window.SHIBA_I18N[lang] || window.SHIBA_I18N.en;
    return dict[key] !== undefined ? dict[key] : (window.SHIBA_I18N.en[key] || key);
  }

  function showToast(msg) {
    const el = $('#site-toast');
    if (!el) return;
    el.textContent = msg;
    el.classList.add('show');
    clearTimeout(toastTimer);
    toastTimer = setTimeout(() => el.classList.remove('show'), 2800);
  }

  // ---------- Live Floating Pet ----------
  const pet = new window.ShibaPetEngine({
    actor: $('#pet-actor'),
    portrait: $('[data-portrait-coat]'),
    canvas: $('#pet-canvas'),
    bubbleEl: $('#pet-bubble'),
    onChange: () => syncUI(),
    onRightClick: (x, y) => openPetMenu(x, y),
    onBubbleClick: () => toggleTaskCard(),
    onDockHoverTasks: () => openTaskCard(),
  });

  // Hide the initial floating edge hint once user interacts with the Shiba
  function dismissEdgeHint() {
    const hint = $('#edge-hint-tag');
    if (hint) hint.classList.add('hidden');
  }
  $('#edge-hint-close')?.addEventListener('click', dismissEdgeHint);
  $('#pet-actor')?.addEventListener('pointerenter', dismissEdgeHint, { once: true });

  const ball = createBallHost({ pet, menu: openPetMenu, changed: syncUI, translate: t, report: showToast });
  $('#fetch-overlay-exit').addEventListener('click', () => ball.end());
  window.addEventListener('keydown', (e) => {
    if (e.key === 'Escape') {
      closePetMenu();
      closeTaskCard();
      if (ball.surface === 'page') ball.end();
    }
  });

  // ---------- Native-Style Right-Click Menu ----------
  const menuEl = $('#pet-menu');

  function openPetMenu(x, y) {
    closeTaskCard();
    menuEl.classList.add('open');
    const {width: mw, height: mh} = menuEl.getBoundingClientRect();
    const left = Math.min(Math.max(10, x), window.innerWidth - mw - 10);
    const top = Math.min(Math.max(10, y), window.innerHeight - mh - 10);
    menuEl.style.left = `${left}px`;
    menuEl.style.top = `${top}px`;
    menuEl.querySelector('button').focus({preventScroll:true});
    syncUI();
  }

  function closePetMenu() {
    menuEl?.classList.remove('open');
  }

  document.addEventListener('pointerdown', (e) => {
    if (menuEl?.classList.contains('open') && !menuEl.contains(e.target)) {
      closePetMenu();
    }
    const card = $('#task-card');
    if (card?.classList.contains('open') && !card.contains(e.target) && !$('#pet-bubble').contains(e.target) && !$('#pet-actor').contains(e.target)) {
      closeTaskCard();
    }
  });

  // ---------- Codex Status Simulator & Native Task Card ----------
  function applyCodexScenario(scenario) {
    if (ball.surface) ball.end();
    closeTaskCard();
    codexSim.scenario = scenario;
    if (scenario === 'off') {
      codexSim.tasks = [];
      codexSim.unreadComplete = false;
      closeTaskCard();
      pet.setCodexState({ enabled: false, mood: 'idle', count: 0 });
    } else if (scenario === 'working') {
      codexSim.unreadComplete = false;
      codexSim.tasks = [
        { id: 't4', titleKey: 'tcTask4', status: 'running' },
      ];
      pet.setCodexState({ enabled: true, mood: 'working', count: 0 });
    } else if (scenario === 'attention') {
      codexSim.unreadComplete = false;
      codexSim.tasks = [
        { id: 't2', titleKey: 'tcTask2', status: 'feedback' },
        { id: 't4', titleKey: 'tcTask4', status: 'running' },
        { id: 't3', titleKey: 'tcTask3', status: 'complete' },
      ];
      pet.setCodexState({ enabled: true, mood: 'attention', count: 1 });
    } else if (scenario === 'complete') {
      codexSim.unreadComplete = true;
      codexSim.tasks = [
        { id: 't3', titleKey: 'tcTask3', status: 'complete' },
        { id: 't4', titleKey: 'tcTask4', status: 'running' },
      ];
      pet.setCodexState({ enabled: true, mood: 'complete', count: 0 });
    }
    renderTaskCard();
    syncUI();
  }

  function renderTaskCard() {
    const rowsEl = $('#tc-rows');
    const footRight = $('#tc-running');
    if (!rowsEl) return;
    if (!codexSim.tasks.length) {
      rowsEl.innerHTML = `
        <div style="text-align:center;padding:18px 8px;color:#6c645b">
          <div style="font-size:24px;margin-bottom:6px">🐾</div>
          <div style="font-size:13px;font-weight:600;color:#27211c">${t('tcEmptyTitle')}</div>
          <div style="font-size:11.5px;margin-top:3px">${t('tcEmptySub')}</div>
        </div>
      `;
      if (footRight) footRight.textContent = '';
      return;
    }

    const iconFor = { approval: '✋', feedback: '💬', complete: '✓', running: '⋯' };
    const statusTextFor = {
      approval: t('tcApproval'),
      feedback: t('tcFeedback'),
      complete: t('tcComplete'),
      running: t('tcRunning'),
    };
    const clsFor = { approval: 'attention', feedback: 'attention', complete: 'complete', running: 'running' };

    rowsEl.innerHTML = codexSim.tasks.map((task) => `
      <button class="tc-row" type="button" data-task-id="${task.id}">
        <span class="tc-row-icon ${clsFor[task.status]}" aria-hidden="true">${iconFor[task.status]}</span>
        <span style="flex:1;min-width:0">
          <div class="tc-row-title">${t(task.titleKey)}</div>
          <div class="tc-row-status ${clsFor[task.status]}">${statusTextFor[task.status]}</div>
        </span>
        <span style="font-size:11px;color:#a0968c;padding-top:2px">↗</span>
      </button>
    `).join('');

    $$('.tc-row', rowsEl).forEach((btn) => {
      btn.addEventListener('click', () => {
        showToast(t('toastTaskOpened'));
        closeTaskCard();
      });
    });

    const runningCount = codexSim.tasks.filter((x) => x.status === 'running').length;
    if (footRight) {
      footRight.textContent = runningCount > 0 ? `${runningCount} ${t('tcRunningSuffix')}` : '';
    }
  }

  function openTaskCard() {
    if (codexSim.scenario === 'off') applyCodexScenario('attention');
    // Match native v0.7.12 behavior: viewing the card clears the unread completion badge.
    if (codexSim.unreadComplete) {
      codexSim.unreadComplete = false;
      const hasRunning = codexSim.tasks.some((x) => x.status === 'running');
      pet.setCodexState({ enabled: true, mood: hasRunning ? 'working' : 'idle', count: 0 });
    }
    renderTaskCard();
    const card = $('#task-card');
    const rect = $('#pet-actor').getBoundingClientRect();
    const cw = 288, ch = 260;
    let left = rect.left > window.innerWidth * 0.5 ? rect.left - cw - 14 : rect.right + 14;
    left = Math.min(Math.max(12, left), window.innerWidth - cw - 12);
    let top = Math.min(Math.max(76, rect.top - 24), window.innerHeight - ch - 84);
    card.style.left = `${left}px`;
    card.style.top = `${top}px`;
    card.classList.add('open');
    codexSim.cardOpen = true;
  }

  function closeTaskCard() {
    $('#task-card')?.classList.remove('open');
    codexSim.cardOpen = false;
  }

  function toggleTaskCard() {
    if (codexSim.cardOpen) closeTaskCard();
    else openTaskCard();
  }

  $('#sample-source').addEventListener('change', event => {
    $('#tc-source').textContent = event.currentTarget.value;
  });

  $('#tc-close')?.addEventListener('click', closeTaskCard);

  // ---------- Unified Mode & Coat Commands ----------
  function setCoatAll(coat) {
    pet.setCoat(coat);
    const portrait = document.querySelector('[data-portrait-coat]');
    if (portrait) portrait.src = 'assets/pet/' + coat + '-full.webp';
    $('#status-shiba-art').src = 'assets/pet/' + coat + '-full.webp';
    ball.appearance();
    syncUI();
  }

  function setScaleAll(val) {
    pet.setScale(val);
    ball.appearance();
    syncUI();
  }

  function runMode(mode) {
    closePetMenu();
    dismissEdgeHint();
    if (mode === 'fetch' || mode === 'solo') {
      closeTaskCard();
      ball.start('page', mode);
      return;
    }
    if (ball.surface) ball.end();

    if (mode === 'pat') {
      pet.triggerPat(true);
      showToast(t('toastPat'));
    } else if (mode === 'tilt') {
      pet.triggerCuriousTilt();
      showToast(t('toastTilt'));
    } else if (mode === 'edge') {
      pet.setMode('edge');
      showToast(t('toastDocked'));
    } else if (mode === 'wander') {
      pet.setMode('wander');
      showToast(t('toastWander'));
    } else if (mode === 'nap') {
      pet.setMode('nap');
      showToast(t('toastNap'));
    } else {
      pet.setMode('rest');
      showToast(t('toastRest'));
    }
    syncUI();
  }

  // ---------- Wire Controls ----------
  $$('[data-set-coat]').forEach((btn) => {
    btn.addEventListener('click', () => setCoatAll(btn.dataset.setCoat));
  });

  $$('[data-scale-input]').forEach((input) => {
    input.addEventListener('input', (e) => setScaleAll(parseFloat(e.target.value)));
  });

  $$('[data-run-mode]').forEach((btn) => {
    btn.addEventListener('click', () => {
      const portrait = btn.querySelector('[data-portrait-coat]');
      if (portrait) { if (ball.surface) ball.end(); pet.attachPortrait(portrait); }
      runMode(btn.dataset.runMode);
    });
  });

  $$('[data-sim-scenario]').forEach(btn => {
    btn.addEventListener('click', () => applyCodexScenario(btn.dataset.simScenario));
  });

  $('#dock-codex')?.addEventListener('click', () => {
    if (codexSim.scenario === 'off') {
      applyCodexScenario('attention');
      openTaskCard();
    } else {
      toggleTaskCard();
    }
  });

  $('#pm-toggle-codex')?.addEventListener('click', () => {
    closePetMenu();
    if (codexSim.scenario === 'off') {
      applyCodexScenario('attention');
      openTaskCard();
    } else {
      applyCodexScenario('off');
    }
  });

  // Arena controls
  $('#arena-throw')?.addEventListener('click', () => ball.start('stage', 'fetch', 'demo'));
  $('#arena-solo')?.addEventListener('click', () => ball.start('stage', 'fetch', 'solo'));
  $('#arena-nap')?.addEventListener('click', () => ball.start('stage', 'fetch', 'nap'));
  $('#arena-reset')?.addEventListener('click', () => ball.start('stage', 'fetch', 'reset'));
  $('#arena-whole-page')?.addEventListener('click', () => runMode('fetch'));

  function applyI18n() {
    document.documentElement.lang = lang === 'zh' ? 'zh-CN' : 'en';
    document.title = t('pageTitle');
    $$('[data-i18n]').forEach((el) => {
      el.textContent = t(el.dataset.i18n);
    });
    $$('[data-i18n-html]').forEach((el) => {
      el.innerHTML = t(el.dataset.i18nHtml);
    });
    $$('[data-i18n-aria]').forEach(el => el.setAttribute('aria-label', t(el.dataset.i18nAria)));
    const langBtn = $('#lang-toggle');
    if (langBtn) langBtn.textContent = lang === 'en' ? '中文' : 'EN';
    ball.labels();
    $('#apple-opening-guide').href = lang === 'zh' ? 'https://support.apple.com/zh-cn/102445' : 'https://support.apple.com/en-us/102445';
    renderTaskCard();
  }

  $('#lang-toggle')?.addEventListener('click', () => {
    lang = lang === 'en' ? 'zh' : 'en';
    preferredLanguage = lang;
    try { localStorage.setItem(languageKey, lang); }
    catch { /* The choice still applies to the current page. */ }
    const url = new URL(location.href);
    if (url.searchParams.has('lang')) {
      url.searchParams.set('lang', lang);
      history.replaceState(history.state, '', url);
    }
    applyI18n();
    syncUI();
  });

  window.addEventListener('languagechange', () => {
    if (preferredLanguage) return;
    lang = browserLanguage();
    applyI18n();
    syncUI();
  });

  function syncUI() {
    const activeMode = ball.surface === 'page' ? ball.game : pet.mode;
    const pct = `${Math.round(pet.scale / 1.25 * 100)}%`;

    $$('[data-set-coat]').forEach((el) => {
      const active = el.dataset.setCoat === pet.coat;
      el.classList.toggle('selected', active);
      el.classList.toggle('is-active', active);
      el.setAttribute('aria-pressed', String(active));
    });

    $$('[data-scale-input]').forEach((input) => {
      if (Math.abs(parseFloat(input.value) - pet.scale) > 0.005) {
        input.value = String(pet.scale);
      }
    });
    $$('[data-scale-readout]').forEach((el) => { el.textContent = pct; });

    $$('[data-dock-mode]').forEach((el) => {
      el.classList.toggle('is-active', el.dataset.dockMode === activeMode);
    });

    $$('[data-menu-check]').forEach((el) => {
      el.textContent = el.dataset.menuCheck === activeMode ? '✓' : '';
    });

    const codexCheck = $('#pm-codex-check');
    if (codexCheck) codexCheck.textContent = codexSim.scenario !== 'off' ? '✓' : '';

    if (pet.portrait) dismissEdgeHint();
    const label = $('.portrait-label');
    if (label) label.textContent = t(pet.portrait ? 'heroPatBtn' : 'heroRecall');
    $('#dock-codex')?.classList.toggle('is-active', codexSim.scenario !== 'off');

    const sampleMood = pet.codexEnabled ? pet.codexMood : 'attention';
    const badge = $('.illustrated-badge');
    badge.dataset.mood = sampleMood;
    badge.textContent = { attention: '1', working: '···', complete: '✓' }[sampleMood] || '';
    $$('[data-sim-scenario]').forEach(btn => {
      btn.setAttribute('aria-pressed', String(btn.dataset.simScenario === codexSim.scenario));
    });
  }

  // Hydrate dynamic release metadata from site-data.json (auto-synced from README/git)
  fetch('assets/site-data.json')
    .then((r) => (r.ok ? r.json() : null))
    .then((data) => {
      if (!data || !data.release) return;

      const rel = data.release;
      $('#copilot-release-note').hidden = rel.tag !== 'v0.7.12';
      $$('[data-version-tag]').forEach((el) => { el.textContent = rel.tag; });
      $$('[data-mac-ver]').forEach((el) => { el.textContent = `v${rel.macVersion}`; });
      $$('[data-win-ver]').forEach((el) => { el.textContent = `v${rel.windowsVersion}`; });
      $$('[data-mac-dl]').forEach((el) => { el.href = rel.macDownloadUrl; });
      $$('[data-win-dl]').forEach((el) => { el.href = rel.windowsDownloadUrl; });
      $$('[data-release-notes]').forEach((el) => { el.href = rel.releaseNotesUrl; });
    })
    .catch(() => {});

  applyI18n();
  syncUI();
})();
