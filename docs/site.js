/* iOS Build Assistant landing page interactions */
(() => {
  'use strict';

  const reduceMotion = window.matchMedia('(prefers-reduced-motion: reduce)').matches;
  const $ = (selector, root = document) => root.querySelector(selector);
  const $$ = (selector, root = document) => Array.from(root.querySelectorAll(selector));

  /* ---------- Year ---------- */
  const yearEl = $('#year');
  if (yearEl) yearEl.textContent = String(new Date().getFullYear());

  /* ---------- Navigation ---------- */
  const navWrap = $('#site-nav');
  const navToggle = $('#nav-toggle');
  const navLinks = $('#nav-links');

  const syncNav = () => {
    if (navWrap) navWrap.classList.toggle('scrolled', window.scrollY > 24);
  };
  syncNav();
  window.addEventListener('scroll', syncNav, { passive: true });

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
    }, { threshold: 0.12, rootMargin: '0px 0px -40px 0px' });
    revealEls.forEach((el) => revealObserver.observe(el));
  }

  /* ---------- Animated stats ---------- */
  const counters = $$('[data-count]');
  const animateCounter = (el) => {
    const target = Number(el.dataset.count || '0');
    if (!Number.isFinite(target) || reduceMotion) {
      el.textContent = String(target);
      return;
    }
    const duration = 900;
    const start = performance.now();
    const tick = (now) => {
      const progress = Math.min(1, (now - start) / duration);
      const eased = 1 - Math.pow(1 - progress, 3);
      el.textContent = String(Math.round(target * eased));
      if (progress < 1) requestAnimationFrame(tick);
    };
    requestAnimationFrame(tick);
  };
  if ('IntersectionObserver' in window) {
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

  /* ---------- Hero particle field ---------- */
  const canvas = $('#particles');
  if (canvas) {
    const ctx = canvas.getContext('2d');
    if (ctx) {
      const hero = $('.hero');
      let width = 0;
      let height = 0;
      let dpr = 1;
      let points = [];
      let raf = null;
      let heroVisible = true;
      const pointer = { x: -1000, y: -1000 };

      const palette = ['#5b9dff', '#24d3ee', '#b18cff', '#8cc8ff'];

      const resize = () => {
        const rect = canvas.getBoundingClientRect();
        width = Math.max(1, rect.width);
        height = Math.max(1, rect.height);
        dpr = Math.min(window.devicePixelRatio || 1, 2);
        canvas.width = Math.round(width * dpr);
        canvas.height = Math.round(height * dpr);
        ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
        const count = Math.max(26, Math.min(76, Math.round((width * height) / 21000)));
        points = Array.from({ length: count }, () => ({
          x: Math.random() * width,
          y: Math.random() * height,
          r: Math.random() * 1.5 + 0.6,
          vx: (Math.random() - 0.5) * 0.22,
          vy: (Math.random() - 0.5) * 0.22,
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
              p.x += (dx / dist) * force * 0.6;
              p.y += (dy / dist) * force * 0.6;
            }
          }

          const twinkle = reduceMotion ? 0.55 : 0.46 + Math.sin(time * 0.001 + p.phase) * 0.24;
          ctx.beginPath();
          ctx.arc(p.x, p.y, p.r, 0, Math.PI * 2);
          ctx.fillStyle = p.color;
          ctx.globalAlpha = Math.max(0.12, twinkle);
          ctx.fill();
        }

        ctx.globalAlpha = 1;
        const linkDist = 128;
        for (let i = 0; i < points.length; i++) {
          for (let j = i + 1; j < points.length; j++) {
            const a = points[i];
            const b = points[j];
            const dx = a.x - b.x;
            const dy = a.y - b.y;
            if (Math.abs(dx) > linkDist || Math.abs(dy) > linkDist) continue;
            const dist = Math.hypot(dx, dy);
            if (dist >= linkDist) continue;
            const alpha = (1 - dist / linkDist) * 0.13;
            ctx.beginPath();
            ctx.moveTo(a.x, a.y);
            ctx.lineTo(b.x, b.y);
            ctx.strokeStyle = '#8cc8ff';
            ctx.globalAlpha = alpha;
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
      let cursorEl = null;

      const newLine = () => {
        activeLine = document.createElement('div');
        activeLine.className = `term-line ${lines[lineIndex].cls}`.trim();
        terminal.appendChild(activeLine);
        const cursorLine = document.createElement('div');
        cursorLine.className = 'term-line';
        cursorEl = document.createElement('span');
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

  /* ---------- Hero pointer parallax ---------- */
  const heroParallax = $('[data-parallax]');
  const heroVisual = $('.hero-visual');
  if (heroParallax && heroVisual && !reduceMotion && window.matchMedia('(pointer: fine)').matches) {
    let raf = null;
    let target = { x: 0, y: 0 };
    const apply = () => {
      raf = null;
      heroParallax.style.transform =
        `translate3d(${target.x * 10}px, ${target.y * 7}px, 0) rotateX(${-target.y * 3.2}deg) rotateY(${target.x * 4}deg)`;
    };
    heroVisual.addEventListener('pointermove', (event) => {
      const rect = heroVisual.getBoundingClientRect();
      target.x = ((event.clientX - rect.left) / rect.width - 0.5) * 2;
      target.y = ((event.clientY - rect.top) / rect.height - 0.5) * 2;
      if (raf === null) raf = requestAnimationFrame(apply);
    }, { passive: true });
    heroVisual.addEventListener('pointerleave', () => {
      target = { x: 0, y: 0 };
      if (raf === null) raf = requestAnimationFrame(apply);
    });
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

    const updateLightbox = (index) => {
      const data = slideData(index);
      if (lightboxImg) {
        lightboxImg.src = data.src;
        lightboxImg.alt = data.alt;
      }
      if (lightboxTitle) lightboxTitle.textContent = data.title;
      if (lightboxDesc) lightboxDesc.textContent = data.desc;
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
      }, reduceMotion ? 0 : 230);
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

  /* ---------- Latest release (progressive enhancement) ---------- */
  const downloadLinks = $$('[data-download]');
  const versionLabels = $$('[data-release-version]');
  const repoApi = 'https://api.github.com/repos/jphermans/ios-build-assistant/releases/latest';

  const upgradeRelease = async () => {
    try {
      const response = await fetch(repoApi, { headers: { Accept: 'application/vnd.github+json' } });
      if (!response.ok) throw new Error(`HTTP ${response.status}`);
      const release = await response.json();
      const tag = typeof release.tag_name === 'string' ? release.tag_name.trim() : '';
      const assets = Array.isArray(release.assets) ? release.assets : [];
      const dmg = assets.find((asset) => typeof asset.name === 'string' && asset.name.toLowerCase().endsWith('.dmg') && asset.browser_download_url);
      if (dmg && dmg.browser_download_url) {
        downloadLinks.forEach((link) => {
          link.href = dmg.browser_download_url;
        });
      }
      if (tag) {
        const label = tag.startsWith('v') ? tag : `v${tag}`;
        versionLabels.forEach((el) => { el.textContent = label; });
      }
      if (release.html_url) {
        const asset = dmg && dmg.browser_download_url ? dmg.browser_download_url : null;
        if (asset) downloadLinks.forEach((link) => link.setAttribute('title', `Download ${dmg.name}`));
      }
    } catch {
      /* Offline or rate-limited: keep the fallback links to the latest release. */
    }
  };
  upgradeRelease();
})();
