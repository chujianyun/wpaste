(function () {
  // Sticky nav border on scroll & mobile menu
  const nav = document.getElementById("nav");
  const navMenuBtn = document.getElementById("nav-menu-btn");
  const navLinks = document.getElementById("nav-links");

  function updateNavScroll() {
    if (!nav) return;
    nav.classList.toggle("scrolled", window.scrollY > 8);
  }

  window.addEventListener("scroll", updateNavScroll, { passive: true });
  updateNavScroll();

  if (navMenuBtn && nav) {
    navMenuBtn.addEventListener("click", () => {
      const open = nav.classList.toggle("open");
      navMenuBtn.setAttribute("aria-expanded", String(open));
    });
  }

  if (navLinks && nav && navMenuBtn) {
    navLinks.querySelectorAll("a").forEach((a) => {
      a.addEventListener("click", () => {
        nav.classList.remove("open");
        navMenuBtn.setAttribute("aria-expanded", "false");
      });
    });
  }

  // Theme switcher (system -> light -> dark -> system)
  const themeToggle = document.getElementById("theme-toggle");
  const themeOrder = ["system", "light", "dark"];
  if (themeToggle) {
    themeToggle.addEventListener("click", () => {
      const current = window.getThemeMode ? window.getThemeMode() : "system";
      const next = themeOrder[(themeOrder.indexOf(current) + 1) % themeOrder.length];
      if (window.setThemeMode) window.setThemeMode(next);
    });
    if (window.getThemeMode) {
      themeToggle.dataset.mode = window.getThemeMode();
    }
  }

  // Interactive clipboard history demo
  const searchInput = document.getElementById("demo-clip-search");
  const filterBtns = document.querySelectorAll(".clip-filter-btn");
  const clipCards = [...document.querySelectorAll("#demo-clip-cards .clip-card")];
  const emptyEl = document.getElementById("demo-clip-empty");
  const toastEl = document.getElementById("demo-clip-toast");
  let activeFilter = "all";
  let toastTimer = null;

  function filterDemoCards() {
    if (clipCards.length === 0) return;
    const q = (searchInput ? searchInput.value : "").trim().toLowerCase();
    let visibleCount = 0;

    clipCards.forEach((card) => {
      const type = card.dataset.type || "";
      const keywords = ((card.dataset.keywords || "") + " " + card.textContent).toLowerCase();
      const matchType = activeFilter === "all" || type === activeFilter;
      const matchQuery = !q || keywords.includes(q);
      const show = matchType && matchQuery;
      card.hidden = !show;
      if (show) visibleCount += 1;
    });

    if (emptyEl) emptyEl.hidden = visibleCount > 0;
  }

  filterBtns.forEach((btn) => {
    btn.addEventListener("click", () => {
      activeFilter = btn.dataset.filter || "all";
      filterBtns.forEach((b) => {
        const active = b === btn;
        b.classList.toggle("is-active", active);
        b.setAttribute("aria-selected", String(active));
      });
      filterDemoCards();
    });
  });

  if (searchInput) {
    searchInput.addEventListener("input", filterDemoCards);
  }

  function showDemoToast(msg) {
    if (!toastEl) return;
    toastEl.textContent = msg;
    toastEl.classList.add("is-visible");
    if (toastTimer) clearTimeout(toastTimer);
    toastTimer = setTimeout(() => {
      toastEl.classList.remove("is-visible");
    }, 1800);
  }

  clipCards.forEach((card) => {
    card.addEventListener("click", () => {
      const label = card.dataset.label || "剪贴板记录";
      showDemoToast(`已选中「${label}」· 回车即可自动粘贴`);
    });
  });

  // Copy buttons
  document.querySelectorAll(".copy-btn").forEach((btn) => {
    btn.addEventListener("click", async () => {
      const text = btn.dataset.copy || "";
      try {
        await navigator.clipboard.writeText(text);
        const prev = btn.textContent;
        btn.textContent = "已复制";
        setTimeout(() => (btn.textContent = prev), 1500);
      } catch (_) {}
    });
  });

  // Platform detection (macOS Apple Silicon vs Intel vs non-macOS)
  async function detectMacEnv() {
    const ua = navigator.userAgent || "";
    const platform = (navigator.platform || "").toLowerCase();
    const isMac = /mac/i.test(platform) || /macintosh/i.test(ua);

    if (!isMac) {
      return { isMac: false, recId: "macos-arm64" };
    }

    let archHint = "";
    if (navigator.userAgentData && navigator.userAgentData.getHighEntropyValues) {
      try {
        const vals = await navigator.userAgentData.getHighEntropyValues(["architecture", "platform"]);
        archHint = (vals.architecture || "").toLowerCase();
      } catch (_) {}
    }

    if (archHint.includes("x86")) return { isMac: true, recId: "macos-intel" };
    if (archHint.includes("arm")) return { isMac: true, recId: "macos-arm64" };

    try {
      const canvas = document.createElement("canvas");
      const gl = canvas.getContext("webgl");
      if (gl) {
        const dbg = gl.getExtension("WEBGL_debug_renderer_info");
        const renderer = dbg ? gl.getParameter(dbg.UNMASKED_RENDERER_WEBGL) : "";
        if (/intel/i.test(renderer)) return { isMac: true, recId: "macos-intel" };
      }
    } catch (_) {}

    return { isMac: true, recId: "macos-arm64" };
  }

  // 下载与访问统计：接入统一中台 admin.wumingai.xyz（site_id=wpaste）
  function trackingInfo() {
    let from = "";
    let ref = "";
    try {
      const page = new URLSearchParams(window.location.search);
      from = (page.get("from") || page.get("utm_source") || "").slice(0, 64);
      if (document.referrer) {
        const u = new URL(document.referrer);
        if (u.host && u.host !== window.location.host) ref = u.host;
      }
    } catch (_) {}
    return { from, ref };
  }

  function trackingParams() {
    const params = new URLSearchParams();
    const { from, ref } = trackingInfo();
    if (from) params.set("from", from);
    if (ref) params.set("ref", ref);
    const qs = params.toString();
    return qs ? `?${qs}` : "";
  }

  function reportVisit() {
    try {
      if (window.location.protocol !== "http:" && window.location.protocol !== "https:") return;
      const { from, ref } = trackingInfo();
      fetch("/api/visit", {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({
          path: window.location.pathname || "/",
          from,
          ref,
        }),
        keepalive: true,
      }).catch(() => {});
    } catch (_) {}
  }

  function toTrackedUrl(url) {
    if (!url) return url;
    const m = url.match(/^\.?\/?downloads\/v([^/]+)\/([^/?#]+)$/);
    const base = m ? `/d/v${m[1]}/${m[2]}` : url.startsWith("/d/") ? url : null;
    return base ? base + trackingParams() : url;
  }

  function renderDownloads(manifest, env) {
    (manifest.artifacts || []).forEach((item) => {
      item.url = toTrackedUrl(item.url);
    });
    const versionLabel = `v${manifest.version}`;
    const navVer = document.getElementById("nav-version");
    const relVer = document.getElementById("release-version");
    const relDate = document.getElementById("release-date");
    const primaryBtn = document.getElementById("primary-download-btn");
    const primaryLabel = document.getElementById("primary-download-label");
    const envHint = document.getElementById("detected-env-hint");
    const nonMacNotice = document.getElementById("non-mac-notice");
    const grid = document.getElementById("download-grid");

    if (navVer) navVer.textContent = versionLabel;
    if (relVer) relVer.textContent = versionLabel;
    if (relDate) relDate.textContent = manifest.releasedAt || "--";
    if (nonMacNotice) nonMacNotice.hidden = env.isMac;

    const items = manifest.artifacts || [];
    const recommended = items.find((item) => item.id === env.recId && item.url) || items.find((i) => i.url);

    if (recommended && primaryBtn) {
      primaryBtn.href = recommended.url;
      primaryBtn.setAttribute("download", recommended.filename || "");
      if (primaryLabel) {
        primaryLabel.textContent = env.isMac ? `下载 ${recommended.label}` : "下载 macOS 客户端";
      }
      if (envHint) {
        envHint.innerHTML = `${versionLabel} · ${recommended.sizeText} · 仅支持 macOS 15.0+ · <a href="#downloads">查看全部架构</a>`;
      }
    }

    if (!grid) return;
    grid.innerHTML = "";

    items.forEach((item) => {
      const isRec = env.isMac && item.id === env.recId;
      const card = document.createElement("article");
      card.className = `dl-card${isRec ? " is-recommended" : ""}`;

      const shaId = `sha-${item.id}`;
      card.innerHTML = `
        <div class="dl-top">
          <div>
            <h3 class="dl-os">${item.label}</h3>
            <p class="dl-arch">${item.subtitle}</p>
          </div>
          ${isRec ? '<span class="badge-rec">推荐当前设备</span>' : ""}
        </div>
        <div class="dl-meta">
          <span>${versionLabel}</span>
          <span>${item.format}</span>
          <span>${item.sizeText || "--"}</span>
        </div>
        <div class="dl-actions">
          <a class="dl-btn${item.url ? "" : " is-disabled"}" href="${item.url || "#"}" ${
            item.filename ? `download="${item.filename}"` : ""
          }>${item.url ? "立即下载" : "暂未提供"}</a>
          ${
            item.sha256
              ? `<button type="button" class="sha-toggle" data-target="${shaId}">查看 SHA-256</button>`
              : ""
          }
        </div>
        ${
          item.sha256
            ? `<div class="sha-box" id="${shaId}">SHA-256: ${item.sha256}</div>`
            : ""
        }
      `;
      grid.appendChild(card);
    });

    grid.querySelectorAll(".sha-toggle").forEach((btn) => {
      btn.addEventListener("click", () => {
        const box = document.getElementById(btn.dataset.target);
        if (!box) return;
        const open = box.classList.toggle("is-open");
        btn.textContent = open ? "隐藏 SHA-256" : "查看 SHA-256";
      });
    });
  }

  function renderLatestReleaseChips(manifest) {
    const wrap = document.getElementById("latest-release-downloads");
    if (!wrap || !manifest || !Array.isArray(manifest.artifacts)) return;
    const available = manifest.artifacts.filter((item) => item.url);
    if (available.length === 0) return;
    wrap.innerHTML = available
      .map(
        (item) =>
          `<a class="release-dl-chip" href="${item.url}" download="${item.filename || ""}">${item.label} <span>${item.sizeText || ""}</span></a>`
      )
      .join("");
  }

  async function init() {
    const env = await detectMacEnv();
    const controller = typeof AbortController !== "undefined" ? new AbortController() : null;
    const timer = controller ? setTimeout(() => controller.abort(), 8000) : null;
    try {
      let manifest = null;
      const fetchOpts = {
        cache: "no-store",
        signal: controller ? controller.signal : undefined,
      };
      try {
        // 优先读取统一中台清单（自动返回 /d/ 统计下载链接并支持管理端覆盖地址）
        const live = await fetch("/api/releases", fetchOpts);
        if (live.ok) manifest = await live.json();
      } catch (_) {}
      if (!manifest || !Array.isArray(manifest.artifacts)) {
        const res = await fetch("/releases.json", fetchOpts);
        if (!res.ok) throw new Error(`HTTP ${res.status}`);
        manifest = await res.json();
      }
      renderDownloads(manifest, env);
      renderLatestReleaseChips(manifest);
    } catch (_) {
      const grid = document.getElementById("download-grid");
      if (grid) {
        grid.innerHTML = `<article class="dl-card is-recommended" style="grid-column: 1 / -1">
          <div class="dl-top">
            <div>
              <h3 class="dl-os">前往 GitHub Releases 获取安装包</h3>
              <p class="dl-arch">版本清单暂未加载成功，可直接从开源发布页下载 Apple 芯片或 Intel 芯片安装包。</p>
            </div>
          </div>
          <div class="dl-actions">
            <a class="dl-btn" href="https://github.com/chujianyun/wpaste/releases" target="_blank" rel="noopener noreferrer">打开 GitHub Releases →</a>
          </div>
        </article>`;
      }
    } finally {
      if (timer) clearTimeout(timer);
    }
  }

  // Contact modal
  const contactModal = document.getElementById("contact-modal");
  const contactModalClose = document.getElementById("contact-modal-close");

  function openContactModal() {
    if (!contactModal) return;
    contactModal.hidden = false;
    document.body.style.overflow = "hidden";
  }

  function closeContactModal() {
    if (!contactModal || contactModal.hidden) return;
    contactModal.hidden = true;
    document.body.style.overflow = "";
  }

  document.querySelectorAll("[data-open-contact]").forEach((btn) => {
    btn.addEventListener("click", openContactModal);
  });

  if (contactModalClose) {
    contactModalClose.addEventListener("click", closeContactModal);
  }

  if (contactModal) {
    contactModal.addEventListener("click", (e) => {
      if (e.target === contactModal) closeContactModal();
    });
  }

  // Preview lightbox (supports both real desk photo and UI close-up screenshot)
  const previewLightbox = document.getElementById("preview-lightbox");
  const previewLightboxImg = document.getElementById("preview-lightbox-img");
  const closePreviewBtn = document.getElementById("preview-lightbox-close");
  const lightboxTriggers = document.querySelectorAll("[data-lightbox-src], #open-preview-lightbox");

  function openPreviewLightbox(src, alt) {
    if (!previewLightbox) return;
    if (previewLightboxImg && src) {
      previewLightboxImg.src = src;
      if (alt) previewLightboxImg.alt = alt;
    }
    previewLightbox.hidden = false;
    document.body.style.overflow = "hidden";
  }

  function closePreviewLightbox() {
    if (!previewLightbox || previewLightbox.hidden) return;
    previewLightbox.hidden = true;
    document.body.style.overflow = "";
  }

  lightboxTriggers.forEach((trigger) => {
    trigger.addEventListener("click", () => {
      openPreviewLightbox(trigger.dataset.lightboxSrc, trigger.dataset.lightboxAlt);
    });
  });
  if (closePreviewBtn) {
    closePreviewBtn.addEventListener("click", closePreviewLightbox);
  }
  if (previewLightbox) {
    previewLightbox.addEventListener("click", (e) => {
      if (e.target === previewLightbox) closePreviewLightbox();
    });
  }

  // Docs mobile TOC drawer & scroll-spy
  const docSidebar = document.getElementById("doc-sidebar");
  const tocOpenBtn = document.getElementById("toc-open-btn");
  const tocCloseBtn = document.getElementById("toc-close-btn");
  const tocScrim = document.getElementById("toc-scrim");

  function setTocOpen(open) {
    if (!docSidebar) return;
    docSidebar.classList.toggle("is-open", open);
    if (tocScrim) tocScrim.classList.toggle("is-open", open);
    if (tocOpenBtn) tocOpenBtn.setAttribute("aria-expanded", String(open));
    document.body.style.overflow = open ? "hidden" : "";
  }

  if (tocOpenBtn) tocOpenBtn.addEventListener("click", () => setTocOpen(true));
  if (tocCloseBtn) tocCloseBtn.addEventListener("click", () => setTocOpen(false));
  if (tocScrim) tocScrim.addEventListener("click", () => setTocOpen(false));
  if (docSidebar) {
    docSidebar.querySelectorAll("a").forEach((link) => {
      link.addEventListener("click", () => {
        if (docSidebar.classList.contains("is-open")) setTocOpen(false);
      });
    });
  }

  const subLinks = [...document.querySelectorAll('.doc-sub-list a[href^="#"]')];
  if (subLinks.length > 0) {
    const sections = subLinks
      .map((a) => ({ a, el: document.getElementById(a.getAttribute("href").slice(1)) }))
      .filter((item) => item.el);

    function updateTocActive() {
      const y = window.scrollY + 120;
      let current = sections[0];
      for (const item of sections) {
        if (item.el.offsetTop <= y) current = item;
      }
      sections.forEach((item) => {
        item.a.classList.toggle("is-current", item === current);
      });
    }

    window.addEventListener("scroll", updateTocActive, { passive: true });
    updateTocActive();
  }

  document.addEventListener("keydown", (e) => {
    if (e.key === "Escape") {
      closeContactModal();
      closePreviewLightbox();
      if (docSidebar && docSidebar.classList.contains("is-open")) setTocOpen(false);
      if (nav && nav.classList.contains("open")) {
        nav.classList.remove("open");
        if (navMenuBtn) navMenuBtn.setAttribute("aria-expanded", "false");
      }
    }
  });

  reportVisit();
  init();
})();
