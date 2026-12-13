// Stack Island: reports the main <video> on this page (or in this frame) to Stack, and obeys play/pause/seek.
(() => {
  let last = 0, shot = 0, thumb = "", current = null;
  const pick = () => {
    let best = null, area = 0;
    for (const v of document.querySelectorAll("video")) {
      const r = v.getBoundingClientRect(), a = r.width * r.height;
      if (v.duration > 30 && a > area) { best = v; area = a; }
    }
    return best;
  };
  const frame = (v) => {
    // A small still for the island. Fails quietly on protected or cross-origin video.
    try {
      const c = document.createElement("canvas"), w = 320, h = Math.round(w * (v.videoHeight || 9) / (v.videoWidth || 16));
      c.width = w; c.height = h;
      const g = c.getContext("2d");
      g.drawImage(v, 0, 0, w, h);
      // protected video (Netflix, Prime…) draws as pure black: don't send that
      const px = g.getImageData(0, 0, w, h).data;
      let sum = 0;
      for (let i = 0; i < px.length; i += 400) sum += px[i] + px[i + 1] + px[i + 2];
      if (sum / (px.length / 400) < 12) return "";
      return c.toDataURL("image/jpeg", 0.7);
    } catch (e) { return ""; }
  };
  const send = (force) => {
    const v = pick();
    if (!v) { if (current) { current = null; chrome.runtime.sendMessage({ kind: "video", gone: true }).catch(() => {}); } return; }
    current = v;
    const now = Date.now();
    if (!force && now - last < 5000) return;   // battery: every 5 s while playing; Stack counts the seconds itself
    last = now;
    // no live frames (Kush: meaningless, costs battery): the island shows the page's artwork instead
    // the real title: the page's media session, Netflix's player title, then the tab title
    const md = navigator.mediaSession && navigator.mediaSession.metadata;
    const nf = document.querySelector('[data-uia="video-title"]');
    // Netflix's title is "Show" + "E1" + "Episode" in separate elements: join them with dots
    const parts = nf ? [...nf.querySelectorAll("h4, span")].map((e) => e.textContent.trim()).filter(Boolean) : [];
    const named = nf ? (parts.length ? parts.join(" · ") : nf.textContent.trim()) : md && md.title ? [md.title, md.artist].filter(Boolean).join(" · ") : "";
    const art = (md && md.artwork && md.artwork.length ? md.artwork[md.artwork.length - 1].src : "")
      || (document.querySelector('meta[property="og:image"]') || {}).content || v.poster || "";
    chrome.runtime.sendMessage({
      kind: "video", title: named || (window.top === window ? document.title : ""), site: location.hostname, art,
      position: v.currentTime || 0, length: v.duration || 0, playing: !v.paused && !v.ended, thumb,
    }).catch(() => {});
  };
  for (const ev of ["play", "pause", "seeked", "ended", "loadedmetadata"])
    document.addEventListener(ev, (e) => { if (e.target instanceof HTMLVideoElement) send(ev === "seeked" ? "seek" : true); }, true);
  document.addEventListener("timeupdate", (e) => { if (e.target instanceof HTMLVideoElement) send(false); }, true);
  window.addEventListener("pagehide", () => { if (current) chrome.runtime.sendMessage({ kind: "video", gone: true }).catch(() => {}); });
  chrome.runtime.onMessage.addListener((m) => {
    const v = current || pick();
    if (!v || m.kind !== "command") return;
    if (m.action === "toggle") v.paused ? v.play() : v.pause();
    const netflix = location.hostname.includes("netflix");
    // Netflix's player breaks if currentTime is set directly; its own arrow keys skip 10 s
    if (netflix && (m.action === "skip" || m.action === "seek")) {
      const by = m.action === "skip" ? m.by : m.to - v.currentTime;
      const key = by >= 0 ? "ArrowRight" : "ArrowLeft";
      for (let i = 0; i < Math.min(30, Math.max(1, Math.round(Math.abs(by) / 10))); i++)
        document.dispatchEvent(new KeyboardEvent("keydown", { key, code: key, keyCode: by >= 0 ? 39 : 37, bubbles: true }));
      return;
    }
    if (m.action === "seek" && isFinite(m.to)) v.currentTime = m.to;
    if (m.action === "skip" && isFinite(m.by)) v.currentTime = Math.max(0, v.currentTime + m.by);
    if (m.action === "pip" && document.pictureInPictureEnabled) v.requestPictureInPicture().catch(() => {});
  });
})();

// Calls in the browser (Meet, Teams, Zoom web, Slack huddles, Discord): tell Stack this tab is a meeting,
// and press the page's own Leave / Mute buttons when Stack asks.
(() => {
  const h = location.hostname, p = location.pathname;
  const provider = h === "meet.google.com" && /^\/[a-z]{3}-[a-z]{4}-[a-z]{3}/.test(p) ? "meet"
    : /teams\.(microsoft|live)\.com$/.test(h) ? "teams"
    : h === "app.zoom.us" && p.startsWith("/wc") ? "zoom"
    : h === "app.slack.com" ? "slack"
    : h === "discord.com" && p.startsWith("/channels") ? "discord" : "";
  if (!provider || window.top !== window) return;
  const say = () => chrome.runtime.sendMessage({ kind: "callsite", provider, title: document.title }).catch(() => {});
  say(); setInterval(say, 10000);
  window.addEventListener("pagehide", () => chrome.runtime.sendMessage({ kind: "callsite", gone: true }).catch(() => {}));
  const find = (re, not) => [...document.querySelectorAll("button, [role=button]")].find((b) => {
    const l = (b.getAttribute("aria-label") || b.getAttribute("title") || b.getAttribute("data-tooltip") || "").toLowerCase();
    return re.test(l) && !(not && not.test(l));
  });
  chrome.runtime.onMessage.addListener((m) => {
    if (m.kind !== "callcmd") return;
    if (m.action === "leave") find(/leave call|leave meeting|hang up|end call|^leave$|disconnect/, /chat|channel|group/)?.click();
    if (m.action === "mute") find(/microphone|^mute|unmute/, /notification|chat|channel/)?.click();
  });
})();
