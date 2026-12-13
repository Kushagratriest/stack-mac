// Relays the page's video to Stack (native messaging host "com.user.stack.isle") and Stack's commands back.
let port = null, source = null, callTab = null;   // source = { tab, frame } of the video being shown
const connect = () => {
  try {
    port = chrome.runtime.connectNative("com.user.stack.isle");
    port.onMessage.addListener((m) => {
      if (m.call) { if (callTab) chrome.tabs.sendMessage(callTab, { kind: "callcmd", action: m.call }).catch(() => {}); return; }
      if (source) chrome.tabs.sendMessage(source.tab, { kind: "command", ...m }, { frameId: source.frame }).catch(() => {}); });
    port.onDisconnect.addListener(() => { port = null; });
  } catch (e) { port = null; }
};
chrome.runtime.onMessage.addListener((m, sender) => {
  if (m.kind === "callsite" && sender.tab) {
    if (!port) connect();
    if (m.gone) { if (callTab === sender.tab.id) { callTab = null; port && port.postMessage({ callsite: "" }); } return; }
    callTab = sender.tab.id;
    port && port.postMessage({ callsite: m.provider, title: m.title || sender.tab.title || "" });
    return;
  }
  if (m.kind !== "video" || !sender.tab) return;
  if (!port) connect();
  if (!port) return;
  if (m.gone) { if (source && source.tab === sender.tab.id) { source = null; port.postMessage({ gone: true }); } return; }
  if (m.playing || !source || source.tab === sender.tab.id) source = { tab: sender.tab.id, frame: sender.frameId };
  if (source.tab !== sender.tab.id) return;
  port.postMessage({ ...m, title: m.title || sender.tab.title || "", tab: sender.tab.title || "" });
});
chrome.tabs.onRemoved.addListener((id) => {
  if (callTab === id) { callTab = null; port && port.postMessage({ callsite: "" }); } if (source && source.tab === id) { source = null; port && port.postMessage({ gone: true }); } });

// Picture in picture needs a gesture inside the browser: this keyboard shortcut (⌥⇧P) is one. Stack presses it for you.
chrome.commands.onCommand.addListener(async (name) => {
  if (name !== "pip") return;
  const [active] = await chrome.tabs.query({ active: true, currentWindow: true });
  const tab = active ? active.id : source && source.tab;
  if (!tab) return;
  chrome.scripting.executeScript({
    target: { tabId: tab, allFrames: true },
    func: () => {
      if (document.pictureInPictureElement) { document.exitPictureInPicture(); return; }
      let best = null, area = 0;
      for (const v of document.querySelectorAll("video")) { const r = v.getBoundingClientRect(); if (r.width * r.height > area) { best = v; area = r.width * r.height; } }
      if (!best) return;
      best.removeAttribute("disablePictureInPicture"); best.disablePictureInPicture = false;
      best.requestPictureInPicture().catch((e) => console.log("Stack Island: PiP refused", e));
    },
  }).catch(() => {});
});
