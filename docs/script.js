(function () {
  'use strict';

  /* 1. Site Light / Dark Mode Toggle */
  const themeToggle = document.getElementById('theme-toggle');
  if (themeToggle) {
    themeToggle.addEventListener('click', () => {
      const isDark = document.documentElement.getAttribute('data-theme') === 'dark';
      const next = isDark ? 'light' : 'dark';
      if (next === 'dark') {
        document.documentElement.setAttribute('data-theme', 'dark');
      } else {
        document.documentElement.removeAttribute('data-theme');
      }
      localStorage.setItem('biseo-site-theme', next);
    });
  }

  /* 2. Mobile Navigation */
  const mobileMenuToggle = document.getElementById('mobile-menu-toggle');
  const mobileNav = document.getElementById('mobile-nav');
  if (mobileMenuToggle && mobileNav) {
    mobileMenuToggle.addEventListener('click', () => {
      const isOpen = !mobileNav.hidden;
      mobileNav.hidden = isOpen;
      mobileMenuToggle.setAttribute('aria-expanded', String(!isOpen));
    });

    mobileNav.querySelectorAll('a').forEach((link) => {
      link.addEventListener('click', () => {
        mobileNav.hidden = true;
        mobileMenuToggle.setAttribute('aria-expanded', 'false');
      });
    });
  }

  /* 3. Hero 4-Screenshot Showcase */
  const captions = [
    '<strong>Easy Mode</strong> &mdash; Distraction-free visual rich-text editor with inline images, tags, and outgoing/backlinks inspector, saved cleanly as plain <code>.md</code>.',
    '<strong>Pro Mode</strong> &mdash; Syntax-highlighted raw Markdown editing with formatting toolbar, attachment links, and optional side-by-side live preview.',
    '<strong>Cross-Document Tasks</strong> &mdash; Automatically gathered from Markdown checkboxes across your vault with <code>#tag</code> filtering and in-place toggling.',
    '<strong>Files Vault</strong> &mdash; Store documents, images, media, and archives inside your vault with drag-and-drop import, <code>#tags</code>, and native QuickLook.'
  ];

  const tabs = Array.from(document.querySelectorAll('.showcase-tab'));
  const slides = Array.from(document.querySelectorAll('.showcase-slide'));
  const thumbs = Array.from(document.querySelectorAll('.thumb-card'));
  const captionEl = document.getElementById('showcase-caption');
  const stepEl = document.getElementById('showcase-step');
  let activeIndex = 0;

  function setSlide(index) {
    activeIndex = (index + slides.length) % slides.length;

    tabs.forEach((tab, i) => {
      const active = i === activeIndex;
      tab.classList.toggle('is-active', active);
      tab.setAttribute('aria-selected', String(active));
    });

    slides.forEach((slide, i) => {
      const active = i === activeIndex;
      slide.classList.toggle('is-active', active);
      slide.hidden = !active;
    });

    thumbs.forEach((thumb, i) => {
      thumb.classList.toggle('is-active', i === activeIndex);
    });

    if (captionEl) captionEl.innerHTML = captions[activeIndex];
    if (stepEl) stepEl.textContent = String(activeIndex + 1);
  }

  tabs.forEach((tab) => {
    tab.addEventListener('click', () => setSlide(Number(tab.dataset.index)));
    tab.addEventListener('keydown', (e) => {
      if (e.key === 'ArrowRight') {
        e.preventDefault();
        setSlide(activeIndex + 1);
        tabs[activeIndex].focus();
      } else if (e.key === 'ArrowLeft') {
        e.preventDefault();
        setSlide(activeIndex - 1);
        tabs[activeIndex].focus();
      }
    });
  });

  thumbs.forEach((thumb) => {
    thumb.addEventListener('click', () => setSlide(Number(thumb.dataset.index)));
  });

  /* 4. Lightbox for Enlarged Screenshots */
  const lightbox = document.getElementById('lightbox');
  const lightboxImg = document.getElementById('lightbox-img');
  const lightboxCaption = document.getElementById('lightbox-caption');

  function closeLightbox() {
    if (!lightbox) return;
    lightbox.hidden = true;
    document.body.style.overflow = '';
  }

  document.querySelectorAll('.zoom-trigger').forEach((btn) => {
    btn.addEventListener('click', () => {
      if (!lightbox || !lightboxImg || !lightboxCaption) return;
      lightboxImg.src = btn.dataset.zoomSrc || '';
      lightboxImg.alt = btn.querySelector('img')?.alt || 'Biseo screenshot';
      lightboxCaption.textContent = btn.dataset.zoomCaption || '';
      lightbox.hidden = false;
      document.body.style.overflow = 'hidden';
    });
  });

  document.querySelectorAll('[data-lightbox-close]').forEach((el) => {
    el.addEventListener('click', closeLightbox);
  });

  document.addEventListener('keydown', (e) => {
    if (e.key === 'Escape' && lightbox && !lightbox.hidden) {
      closeLightbox();
    }
  });

  /* 5. Interactive Biseo CSS Theme Previewer */
  const biseoThemes = {
    hanji: {
      name: 'Biseo Hanji (Default Light)',
      bg: '#FAF8F4',
      bgSecondary: '#F2EEE6',
      surface: '#FFFFFF',
      border: '#E2DBD0',
      text: '#36332F',
      textMuted: '#8C857A',
      accent: '#A6865B',
      tagBg: '#EFE7D9',
      tagText: '#7D623F',
      link: '#8C6D46'
    },
    sumi: {
      name: 'Biseo Sumi (Dark)',
      bg: '#1E1D1B',
      bgSecondary: '#252320',
      surface: '#1A1917',
      border: '#34312C',
      text: '#EDE8DF',
      textMuted: '#9B9488',
      accent: '#C9AC86',
      tagBg: '#312C25',
      tagText: '#DEC4A1',
      link: '#D8BC96'
    },
    'catppuccin-mocha': {
      name: 'Catppuccin Mocha',
      bg: '#1E1E2E',
      bgSecondary: '#181825',
      surface: '#1E1E2E',
      border: '#313244',
      text: '#CDD6F4',
      textMuted: '#A6ADC8',
      accent: '#CBA6F7',
      tagBg: '#313244',
      tagText: '#CBA6F7',
      link: '#89B4FA'
    },
    'tokyo-night': {
      name: 'Tokyo Night',
      bg: '#1A1B26',
      bgSecondary: '#16161E',
      surface: '#1F2335',
      border: '#292E42',
      text: '#C0CAF5',
      textMuted: '#787C99',
      accent: '#7AA2F7',
      tagBg: '#292E42',
      tagText: '#7DCFFF',
      link: '#7AA2F7'
    },
    dracula: {
      name: 'Dracula',
      bg: '#282A36',
      bgSecondary: '#21222C',
      surface: '#282A36',
      border: '#44475A',
      text: '#F8F8F2',
      textMuted: '#6272A4',
      accent: '#BD93F9',
      tagBg: '#44475A',
      tagText: '#FF79C6',
      link: '#8BE9FD'
    },
    'ayu-mirage': {
      name: 'Ayu Mirage',
      bg: '#1F2430',
      bgSecondary: '#1A1E28',
      surface: '#232834',
      border: '#333B4C',
      text: '#CBCCC6',
      textMuted: '#707A8C',
      accent: '#FFCC66',
      tagBg: '#2E3545',
      tagText: '#FFCC66',
      link: '#73D0FF'
    },
    matcha: {
      name: 'Matcha',
      bg: '#1B221C',
      bgSecondary: '#151B16',
      surface: '#202821',
      border: '#2F3B30',
      text: '#E1ECE1',
      textMuted: '#8FA390',
      accent: '#84B57E',
      tagBg: '#2B382C',
      tagText: '#A8D5A2',
      link: '#96C990'
    },
    'github-light': {
      name: 'GitHub Light',
      bg: '#FFFFFF',
      bgSecondary: '#F6F8FA',
      surface: '#FFFFFF',
      border: '#D0D7DE',
      text: '#1F2328',
      textMuted: '#656D76',
      accent: '#0969DA',
      tagBg: '#DDF4FF',
      tagText: '#0969DA',
      link: '#0969DA'
    }
  };

  const previewWindow = document.getElementById('theme-preview-window');
  const themeNameEl = document.getElementById('tp-theme-name');
  const themePills = Array.from(document.querySelectorAll('.theme-pill'));

  function applyPreviewTheme(key) {
    const t = biseoThemes[key];
    if (!t || !previewWindow) return;

    previewWindow.style.setProperty('--tp-bg', t.bg);
    previewWindow.style.setProperty('--tp-bg-secondary', t.bgSecondary);
    previewWindow.style.setProperty('--tp-surface', t.surface);
    previewWindow.style.setProperty('--tp-border', t.border);
    previewWindow.style.setProperty('--tp-text', t.text);
    previewWindow.style.setProperty('--tp-text-muted', t.textMuted);
    previewWindow.style.setProperty('--tp-accent', t.accent);
    previewWindow.style.setProperty('--tp-tag-bg', t.tagBg);
    previewWindow.style.setProperty('--tp-tag-text', t.tagText);
    previewWindow.style.setProperty('--tp-link', t.link);

    if (themeNameEl) themeNameEl.textContent = t.name;

    themePills.forEach((pill) => {
      const active = pill.dataset.biseoTheme === key;
      pill.classList.toggle('is-active', active);
      pill.setAttribute('aria-checked', String(active));
    });
  }

  themePills.forEach((pill) => {
    pill.addEventListener('click', () => applyPreviewTheme(pill.dataset.biseoTheme));
  });

  /* 6. Copy Build Command */
  const copyBtn = document.getElementById('copy-build-cmd');
  const buildCmd = document.getElementById('build-cmd');
  if (copyBtn && buildCmd) {
    copyBtn.addEventListener('click', async () => {
      try {
        await navigator.clipboard.writeText(buildCmd.textContent.trim());
        copyBtn.textContent = 'Copied';
        setTimeout(() => {
          copyBtn.textContent = 'Copy';
        }, 1800);
      } catch {
        copyBtn.textContent = 'Press ⌘C';
      }
    });
  }
})();
