/* iOS Build Assistant landing page interactions */
(() => {
  'use strict';

  const reduceMotion = window.matchMedia('(prefers-reduced-motion: reduce)').matches;
  const $ = (selector, root = document) => root.querySelector(selector);
  const $$ = (selector, root = document) => Array.from(root.querySelectorAll(selector));
  const clamp = (value, min, max) => Math.min(max, Math.max(min, value));

  /* ---------- Year ---------- */
  const yearEl = $('#year');
  if (yearEl) yearEl.textContent = String(new Date().getFullYear());

  /* ---------- Navigation, scroll progress & active link ---------- */
  const navWrap = $('#site-nav');
  const navToggle = $('#nav-toggle');
  const navLinks = $('#nav-links');
  const progressBar = $('#scroll-progress-bar');
  const navAnchors = $$('#nav-links a');
  const navSections = navAnchors
    .map((anchor) => ({ anchor, section: $(anchor.getAttribute('href')) }))
    .filter((entry) => entry.section);

  if (navToggle && navLinks) {
    navToggle.addEventListener('click', () => {
      const open = navToggle.getAttribute('aria-expanded') === 'true';
      navToggle.setAttribute('aria-expanded', String(!open));
      navLinks.classList.toggle('open', !open);
    });
    navLinks.addEventListener('click', (event) => {
      if (event.target.closest('a')) {
        navToggle.setAttribute('aria-expanded', 'false');
        navLinks.classList.remove('open');
      }
    });
    document.addEventListener('keydown', (event) => {
      if (event.key === 'Escape' && navLinks.classList.contains('open')) {
        navToggle.setAttribute('aria-expanded', 'false');
        navLinks.classList.remove('open');
        navToggle.focus();
      }
    });
  }

  let scrollTicking = false;
  const updateScrollUI = () => {
    scrollTicking = false;
    const scrollY = window.scrollY || window.pageYOffset;
    if (navWrap) navWrap.classList.toggle('scrolled', scrollY > 24);
    const max = Math.max(1, document.documentElement.scrollHeight - window.innerHeight);
    if (progressBar) progressBar.style.transform = `scaleX(${clamp(scrollY / max, 0, 1)})`;

    if (navSections.length) {
      let current = null;
      const probe = scrollY + window.innerHeight * 0.34;
      navSections.forEach((entry) => {
        const top = entry.section.getBoundingClientRect().top + scrollY;
        if (top <= probe) current = entry;
      });
      navAnchors.forEach((anchor) => anchor.classList.toggle('active', current !== null && anchor === current.anchor));
    }
  };
  const requestScrollUI = () => {
    if (scrollTicking) return;
    scrollTicking = true;
    requestAnimationFrame(updateScrollUI);
  };
  updateScrollUI();
  window.addEventListener('scroll', requestScrollUI, { passive: true });
  window.addEventListener('resize', requestScrollUI, { passive: true });

  /* ---------- Hero title intro ---------- */
  const hero = $('.hero');
  if (hero) {
    requestAnimationFrame(() => {
      requestAnimationFrame(() => hero.classList.add('hero-in'));
    });
  }

  /* ---------- Scroll reveal ---------- */
  const revealEls = $$('.reveal');
  if (reduceMotion || !('IntersectionObserver' in window)) {
    revealEls.forEach((el) => el.classList.add('in-view'));
  } else {
    const revealObserver = new IntersectionObserver((entries, observer) => {
      entries.forEach((entry) => {
        if (entry.isIntersecting) {
          entry.target.classList.add('in-view');
          observer.unobserve(entry.target);
        }
      });
    }, { threshold: 0.08, rootMargin: '0px 0px -36px 0px' });
    revealEls.forEach((el) => revealObserver.observe(el));

    // Safety net: ensure above-the-fold content is visible even if the observer is delayed.
    window.setTimeout(() => {
      revealEls.forEach((el) => {
        const rect = el.getBoundingClientRect();
        if (rect.top < window.innerHeight * 0.96 && rect.bottom > 0) el.classList.add('in-view');
      });
    }, 650);
  }

  /* ---------- Animated stats ---------- */
  const counters = $$('[data-count]');
  const animateCounter = (el) => {
    const target = Number(el.dataset.count || '0');
    if (!Number.isFinite(target) || reduceMotion) {
      el.textContent = String(target);
      return;
    }
    const duration = 1100;
    const start = performance.now();
    const tick = (now) => {
      const progress = Math.min(1, (now - start) / duration);
      const eased = 1 - Math.pow(1 - progress, 3);
      el.textContent = String(Math.round(target * eased));
      if (progress < 1) requestAnimationFrame(tick);
    };
    requestAnimationFrame(tick);
  };
  if ('IntersectionObserver' in window && !reduceMotion) {
    const counterObserver = new IntersectionObserver((entries, observer) => {
      entries.forEach((entry) => {
        if (entry.isIntersecting) {
          animateCounter(entry.target);
          observer.unobserve(entry.target);
        }
      });
    }, { threshold: 0.5 });
    counters.forEach((el) => counterObserver.observe(el));
  } else {
    counters.forEach(animateCounter);
  }

  /* ---------- Hero particle field (subtle Apple-blue) ---------- */
  const canvas = $('#particles');
  if (canvas) {
    const ctx = canvas.getContext('2d');
    if (ctx) {
      let width = 0;
      let height = 0;
      let dpr = 1;
      let points = [];
      let raf = null;
      let heroVisible = true;
      const pointer = { x: -1000, y: -1000 };
      const palette = ['#2997ff', '#64d2ff', '#bf5af2', '#ffffff'];

      const resize = () => {
        const rect = canvas.getBoundingClientRect();
        width = Math.max(1, rect.width);
        height = Math.max(1, rect.height);
        dpr = Math.min(window.devicePixelRatio || 1, 2);
        canvas.width = Math.round(width * dpr);
        canvas.height = Math.round(height * dpr);
        ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
        const count = Math.max(24, Math.min(62, Math.round((width * height) / 24000)));
        points = Array.from({ length: count }, () => ({
          x: Math.random() * width,
          y: Math.random() * height,
          r: Math.random() * 1.4 + 0.5,
          vx: (Math.random() - 0.5) * 0.2,
          vy: (Math.random() - 0.5) * 0.2,
          color: palette[Math.floor(Math.random() * palette.length)],
          phase: Math.random() * Math.PI * 2,
        }));
        draw(0);
      };

      const draw = (time) => {
        ctx.clearRect(0, 0, width, height);
        for (let i = 0; i < points.length; i++) {
          const p = points[i];
          if (!reduceMotion) {
            p.x += p.vx;
            p.y += p.vy;
            if (p.x < -20) p.x = width + 20;
            if (p.x > width + 20) p.x = -20;
            if (p.y < -20) p.y = height + 20;
            if (p.y > height + 20) p.y = -20;
            const dx = p.x - pointer.x;
            const dy = p.y - pointer.y;
            const dist = Math.hypot(dx, dy);
            if (dist < 110 && dist > 0.01) {
              const force = (110 - dist) / 110;
              p.x += (dx / dist) * force * 0.55;
              p.y += (dy / dist) * force * 0.55;
            }
          }
          const twinkle = reduceMotion ? 0.5 : 0.38 + Math.sin(time * 0.001 + p.phase) * 0.22;
          ctx.beginPath();
          ctx.arc(p.x, p.y, p.r, 0, Math.PI * 2);
          ctx.fillStyle = p.color;
          ctx.globalAlpha = Math.max(0.1, twinkle);
          ctx.fill();
        }

        ctx.globalAlpha = 1;
        const linkDist = 132;
        for (let i = 0; i < points.length; i++) {
          for (let j = i + 1; j < points.length; j++) {
            const a = points[i];
            const b = points[j];
            const dx = a.x - b.x;
            const dy = a.y - b.y;
            if (Math.abs(dx) > linkDist || Math.abs(dy) > linkDist) continue;
            const dist = Math.hypot(dx, dy);
            if (dist >= linkDist) continue;
            ctx.beginPath();
            ctx.moveTo(a.x, a.y);
            ctx.lineTo(b.x, b.y);
            ctx.strokeStyle = '#64d2ff';
            ctx.globalAlpha = (1 - dist / linkDist) * 0.095;
            ctx.lineWidth = 0.7;
            ctx.stroke();
          }
        }
        ctx.globalAlpha = 1;
      };

      const loop = (time) => {
        if (!heroVisible || reduceMotion) {
          raf = null;
          return;
        }
        draw(time);
        raf = requestAnimationFrame(loop);
      };
      const start = () => {
        if (reduceMotion || raf !== null) return;
        raf = requestAnimationFrame(loop);
      };

      resize();
      window.addEventListener('resize', resize, { passive: true });
      if (hero) {
        window.addEventListener('pointermove', (event) => {
          const rect = canvas.getBoundingClientRect();
          pointer.x = event.clientX - rect.left;
          pointer.y = event.clientY - rect.top;
        }, { passive: true });
        window.addEventListener('pointerleave', () => { pointer.x = -1000; pointer.y = -1000; });
        if ('IntersectionObserver' in window) {
          const heroObserver = new IntersectionObserver((entries) => {
            heroVisible = entries.some((entry) => entry.isIntersecting);
            if (heroVisible) start();
          }, { threshold: 0.02 });
          heroObserver.observe(hero);
        }
      }
      start();
    }
  }

  /* ---------- Typing terminal ---------- */
  const terminal = $('#typing-terminal');
  if (terminal) {
    const lines = [
      { cls: 'dim', text: 'provider · deepseek / deepseek-flash' },
      { cls: 'dim', text: 'plan ready — 5 files' },
      { cls: 'ok', text: '✓ swiftc -parse passed' },
      { cls: 'ok', text: '✓ project.yml generated' },
      { cls: '', text: '→ xcodebuild archive' },
      { cls: 'ok', text: '✓ Build succeeded · signed · installed' },
    ];

    const renderStatic = () => {
      terminal.innerHTML = '';
      lines.forEach((line) => {
        const div = document.createElement('div');
        div.className = `term-line ${line.cls}`.trim();
        div.textContent = line.text;
        terminal.appendChild(div);
      });
      const cursorLine = document.createElement('div');
      cursorLine.className = 'term-line';
      cursorLine.innerHTML = '<span class="term-cursor" aria-hidden="true"></span>';
      terminal.appendChild(cursorLine);
    };

    if (reduceMotion) {
      renderStatic();
    } else {
      let lineIndex = 0;
      let charIndex = 0;
      let activeLine = null;

      const newLine = () => {
        activeLine = document.createElement('div');
        activeLine.className = `term-line ${lines[lineIndex].cls}`.trim();
        terminal.appendChild(activeLine);
        const cursorLine = document.createElement('div');
        cursorLine.className = 'term-line';
        const cursorEl = document.createElement('span');
        cursorEl.className = 'term-cursor';
        cursorEl.setAttribute('aria-hidden', 'true');
        cursorLine.appendChild(cursorEl);
        terminal.appendChild(cursorLine);
        const all = terminal.querySelectorAll('.term-line');
        if (all.length > 7) all[0].remove();
        if (all.length > 8) all[1].remove();
      };

      const type = () => {
        if (!activeLine) newLine();
        const line = lines[lineIndex];
        charIndex += 1;
        activeLine.textContent = line.text.slice(0, charIndex);
        if (charIndex >= line.text.length) {
          lineIndex += 1;
          charIndex = 0;
          activeLine = null;
          if (lineIndex >= lines.length) {
            setTimeout(() => {
              terminal.innerHTML = '';
              lineIndex = 0;
              type();
            }, 2800);
            return;
          }
          setTimeout(type, 140);
        } else {
          setTimeout(type, line.cls === 'dim' ? 6 : 10);
        }
      };
      setTimeout(type, 360);
    }
  }

  /* ---------- Hero pointer + scroll parallax ---------- */
  const heroParallax = $('[data-parallax]');
  const heroVisual = $('.hero-visual');
  if (heroParallax && heroVisual && !reduceMotion) {
    const finePointer = window.matchMedia('(pointer: fine)').matches;
    let raf = null;
    let target = { x: 0, y: 0 };
    let scrollShift = 0;

    const apply = () => {
      raf = null;
      if (window.innerWidth <= 900 && !finePointer) {
        heroParallax.style.transform = `translate3d(0, ${scrollShift * 18}px, 0)`;
        return;
      }
      heroParallax.style.transform =
        `translate3d(${target.x * 10}px, ${target.y * 7 + scrollShift * 26}px, 0) ` +
        `rotateX(${-target.y * 3.2 + scrollShift * 1.6}deg) rotateY(${target.x * 4}deg) ` +
        `scale(${1 - scrollShift * 0.025})`;
    };
    const schedule = () => {
      if (raf === null) raf = requestAnimationFrame(apply);
    };

    if (finePointer) {
      heroVisual.addEventListener('pointermove', (event) => {
        const rect = heroVisual.getBoundingClientRect();
        target.x = ((event.clientX - rect.left) / rect.width - 0.5) * 2;
        target.y = ((event.clientY - rect.top) / rect.height - 0.5) * 2;
        schedule();
      }, { passive: true });
      heroVisual.addEventListener('pointerleave', () => {
        target = { x: 0, y: 0 };
        schedule();
      });
    }
    const updateHeroScroll = () => {
      if (!hero) return;
      const rect = hero.getBoundingClientRect();
      const progress = clamp(-rect.top / Math.max(1, rect.height), 0, 1);
      scrollShift = progress;
      schedule();
    };
    window.addEventListener('scroll', updateHeroScroll, { passive: true });
    updateHeroScroll();
  }

  /* ---------- Scroll-scrubbed Xcode → iOS Build Assistant transform ---------- */
  const transformSection = $('#transform');
  if (transformSection) {
    const ease = (t) => t * t * (3 - 2 * t);
    let transformTicking = false;
    const updateTransform = () => {
      transformTicking = false;
      const rect = transformSection.getBoundingClientRect();
      const scrollable = Math.max(1, transformSection.offsetHeight - window.innerHeight);
      const raw = reduceMotion ? 1 : clamp(-rect.top / scrollable, 0, 1);
      const smooth = ease(raw);
      const xcodeOut = ease(clamp(smooth / 0.48, 0, 1));
      const iosIn = ease(clamp((smooth - 0.16) / 0.5, 0, 1));
      const assistantIn = ease(clamp((smooth - 0.54) / 0.3, 0, 1));
      transformSection.style.setProperty('--p', raw.toFixed(4));
      transformSection.style.setProperty('--xcode-out', xcodeOut.toFixed(4));
      transformSection.style.setProperty('--ios-in', iosIn.toFixed(4));
      transformSection.style.setProperty('--assistant-in', assistantIn.toFixed(4));
    };
    const requestTransformUpdate = () => {
      if (transformTicking) return;
      transformTicking = true;
      requestAnimationFrame(updateTransform);
    };
    updateTransform();
    window.addEventListener('scroll', requestTransformUpdate, { passive: true });
    window.addEventListener('resize', requestTransformUpdate, { passive: true });
  }

  /* ---------- Feature card cursor glow ---------- */
  if (!reduceMotion && window.matchMedia('(pointer: fine)').matches) {
    $$('.feature-card').forEach((card) => {
      card.addEventListener('pointermove', (event) => {
        const rect = card.getBoundingClientRect();
        card.style.setProperty('--mx', `${event.clientX - rect.left}px`);
        card.style.setProperty('--my', `${event.clientY - rect.top}px`);
      }, { passive: true });
      card.addEventListener('pointerleave', () => {
        card.style.removeProperty('--mx');
        card.style.removeProperty('--my');
      });
    });
  }

  /* ---------- Copy buttons ---------- */
  const copyText = async (text) => {
    if (navigator.clipboard && window.isSecureContext) {
      await navigator.clipboard.writeText(text);
      return;
    }
    const ta = document.createElement('textarea');
    ta.value = text;
    ta.setAttribute('readonly', '');
    ta.style.position = 'fixed';
    ta.style.opacity = '0';
    document.body.appendChild(ta);
    ta.select();
    try { document.execCommand('copy'); } finally { ta.remove(); }
  };
  $$('[data-copy]').forEach((button) => {
    button.addEventListener('click', async () => {
      const target = $(button.dataset.copy);
      if (!target) return;
      const original = button.textContent;
      try {
        await copyText(target.textContent.trim());
        button.textContent = 'Copied ✓';
        button.classList.add('copied');
      } catch {
        button.textContent = 'Press ⌘C';
      }
      window.setTimeout(() => {
        button.textContent = original;
        button.classList.remove('copied');
      }, 1700);
    });
  });

  /* ---------- Screenshot gallery + lightbox ---------- */
  const galleryItems = $$('[data-gallery-item]');
  const mainImage = $('#gallery-main');
  const galleryTitle = $('#gallery-title');
  const galleryDesc = $('#gallery-desc');
  const galleryIndex = $('#gallery-index');
  const galleryTotal = $('#gallery-total');
  const lightbox = $('#lightbox');
  const lightboxImg = $('#lightbox-img');
  const lightboxTitle = $('#lightbox-title');
  const lightboxDesc = $('#lightbox-desc');
  const openLightboxBtn = $('[data-lightbox-open]');
  const closeLightboxBtn = $('[data-lightbox-close]');
  let currentSlide = 0;

  if (galleryItems.length && mainImage) {
    if (galleryTotal) galleryTotal.textContent = String(galleryItems.length).padStart(2, '0');

    const slideData = (index) => {
      const item = galleryItems[index];
      return {
        src: item.dataset.src,
        title: item.dataset.title || '',
        desc: item.dataset.desc || '',
        alt: item.dataset.alt || item.dataset.title || '',
      };
    };

    const updateLightbox = (index) => {
      const data = slideData(index);
      if (lightboxImg) {
        lightboxImg.src = data.src;
        lightboxImg.alt = data.alt;
      }
      if (lightboxTitle) lightboxTitle.textContent = data.title;
      if (lightboxDesc) lightboxDesc.textContent = data.desc;
    };

    const showSlide = (index, immediate = false) => {
      currentSlide = (index + galleryItems.length) % galleryItems.length;
      const data = slideData(currentSlide);
      galleryItems.forEach((item, i) => {
        const active = i === currentSlide;
        item.classList.toggle('active', active);
        item.setAttribute('aria-selected', String(active));
        item.tabIndex = active ? 0 : -1;
      });
      if (galleryIndex) galleryIndex.textContent = String(currentSlide + 1).padStart(2, '0');
      const update = () => {
        mainImage.src = data.src;
        mainImage.alt = data.alt;
        if (galleryTitle) galleryTitle.textContent = data.title;
        if (galleryDesc) galleryDesc.textContent = data.desc;
        mainImage.classList.remove('switching');
      };
      if (immediate || reduceMotion) {
        update();
      } else {
        mainImage.classList.add('switching');
        window.setTimeout(update, 180);
      }
      if (lightbox && !lightbox.hidden) updateLightbox(currentSlide);
    };

    let lastFocused = null;
    const openLightbox = () => {
      if (!lightbox) return;
      lastFocused = document.activeElement;
      updateLightbox(currentSlide);
      lightbox.hidden = false;
      document.body.style.overflow = 'hidden';
      requestAnimationFrame(() => lightbox.classList.add('open'));
      if (closeLightboxBtn) closeLightboxBtn.focus();
    };
    const closeLightbox = () => {
      if (!lightbox || lightbox.hidden) return;
      lightbox.classList.remove('open');
      window.setTimeout(() => {
        lightbox.hidden = true;
        document.body.style.overflow = '';
        if (lastFocused && typeof lastFocused.focus === 'function') lastFocused.focus();
      }, reduceMotion ? 0 : 240);
    };

    galleryItems.forEach((item, index) => {
      item.addEventListener('click', () => {
        showSlide(index);
        if (lightbox && !lightbox.hidden) updateLightbox(currentSlide);
      });
      item.addEventListener('keydown', (event) => {
        if (event.key === 'Enter' || event.key === ' ') {
          event.preventDefault();
          item.click();
        }
      });
    });

    if (openLightboxBtn) openLightboxBtn.addEventListener('click', openLightbox);
    if (closeLightboxBtn) closeLightboxBtn.addEventListener('click', closeLightbox);
    if (lightbox) {
      lightbox.addEventListener('click', (event) => {
        if (event.target === lightbox) closeLightbox();
      });
      const prevBtn = $('[data-lightbox-prev]');
      const nextBtn = $('[data-lightbox-next]');
      const step = (direction) => {
        showSlide(currentSlide + direction, true);
        updateLightbox(currentSlide);
      };
      if (prevBtn) prevBtn.addEventListener('click', (event) => { event.stopPropagation(); step(-1); });
      if (nextBtn) nextBtn.addEventListener('click', (event) => { event.stopPropagation(); step(1); });
      document.addEventListener('keydown', (event) => {
        if (lightbox.hidden) return;
        if (event.key === 'Escape') closeLightbox();
        if (event.key === 'ArrowLeft') step(-1);
        if (event.key === 'ArrowRight') step(1);
      });
    }
  }

  /* ---------- Latest release (version, DMG, release notes) ---------- */
  const downloadLinks = $$('[data-download]');
  const versionLabels = $$('[data-release-version]');
  const releaseLink = $('[data-release-link]');
  const releaseTitle = $('#latest-release-title');
  const releaseDate = $('#latest-release-date');
  const releaseList = $('#latest-release-highlights');
  const repoApi = 'https://api.github.com/repos/jphermans/ios-build-assistant/releases/latest';

  const fillFormattedText = (element, text) => {
    element.textContent = '';
    const parts = text.split(/(\*\*[^*]+\*\*|`[^`]+`)/g);
    parts.forEach((part) => {
      if (!part) return;
      if (part.startsWith('**') && part.endsWith('**')) {
        const strong = document.createElement('strong');
        strong.textContent = part.slice(2, -2);
        element.appendChild(strong);
      } else if (part.startsWith('`') && part.endsWith('`')) {
        const code = document.createElement('code');
        code.textContent = part.slice(1, -1);
        element.appendChild(code);
      } else {
        element.appendChild(document.createTextNode(part));
      }
    });
  };

  const upgradeRelease = async () => {
    try {
      const response = await fetch(repoApi, { headers: { Accept: 'application/vnd.github+json' } });
      if (!response.ok) throw new Error(`HTTP ${response.status}`);
      const release = await response.json();

      const tag = typeof release.tag_name === 'string' ? release.tag_name.trim() : '';
      const label = tag ? (tag.startsWith('v') ? tag : `v${tag}`) : '';
      const assets = Array.isArray(release.assets) ? release.assets : [];
      const dmg = assets.find((asset) => typeof asset.name === 'string' && asset.name.toLowerCase().endsWith('.dmg') && asset.browser_download_url);

      if (dmg && dmg.browser_download_url) {
        downloadLinks.forEach((link) => {
          link.href = dmg.browser_download_url;
          link.setAttribute('title', `Download ${dmg.name}`);
        });
      }
      if (label) {
        versionLabels.forEach((el) => { el.textContent = label; });
      }
      if (release.html_url && releaseLink) releaseLink.href = release.html_url;

      if (releaseTitle && typeof release.name === 'string' && release.name.trim()) {
        releaseTitle.textContent = release.name
          .replace(/^iOS Build Assistant\s+[0-9.]+\s*[—–-]\s*/i, '')
          .trim() || release.name.trim();
      }
      if (releaseDate && release.published_at) {
        const date = new Date(release.published_at);
        if (!Number.isNaN(date.getTime())) {
          const monthYear = new Intl.DateTimeFormat('en-US', { month: 'long', year: 'numeric' }).format(date);
          releaseDate.textContent = `${monthYear} · Latest GitHub release${label ? ` · ${label}` : ''}`;
        }
      }
      if (releaseList && typeof release.body === 'string') {
        const bullets = release.body
          .split(/\r?\n/)
          .map((line) => line.trim())
          .filter((line) => /^[-*]\s+/.test(line))
          .map((line) => line.replace(/^[-*]\s+/, '').replace(/\[([^\]]+)\]\([^)]+\)/g, '$1').trim())
          .filter((line) => line.length > 4)
          .slice(0, 5);
        if (bullets.length) {
          releaseList.textContent = '';
          bullets.forEach((bullet) => {
            const li = document.createElement('li');
            fillFormattedText(li, bullet);
            releaseList.appendChild(li);
          });
        }
      }
    } catch {
      /* Offline or rate-limited: keep the fallback links and notes. */
    }
  };
  upgradeRelease();
})();
