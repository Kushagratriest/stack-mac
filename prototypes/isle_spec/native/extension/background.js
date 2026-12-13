// Relays between the tab that is playing video and Isle (via the native host).
let port = null;
let activeTab = null;

function connect() {
  port = chrome.runtime.connectNative("com.isle.bridge");
  // Commands from Isle: { type: "play" | "pause" | "toggle" | "seek" | "skip" | "pip", value? }
  port.onMessage.addListener((command) => {
    if (activeTab !== null) chrome.tabs.sendMessage(activeTab, command).catch(() => {});
  });
  port.onDisconnect.addListener(() => {
    port = null;
    setTimeout(connect, 3000);
  });
}
connect();

// State from content scripts: the most recent playing video wins.
chrome.runtime.onMessage.addListener((state, sender) => {
  if (!sender.tab) return;
  if (state.playing || sender.tab.id === activeTab) activeTab = sender.tab.id;
  port?.postMessage({ ...state, tab: sender.tab.id, site: new URL(sender.tab.url ?? "about:blank").hostname });
});
