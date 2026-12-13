// Finds the main video on the page, reports its state to Isle, and obeys Isle's commands.
// Works on Netflix, YouTube and most players because it only uses the standard <video> element.
(() => {
  const pick = () =>
    [...document.querySelectorAll("video")]
      .filter((video) => video.readyState > 0)
      .sort((a, b) => b.clientWidth * b.clientHeight - a.clientWidth * a.clientHeight)[0];

  let last = "";
  const report = () => {
    const video = pick();
    if (!video) return;
    const state = {
      title: navigator.mediaSession?.metadata?.title || document.title,
      artwork: navigator.mediaSession?.metadata?.artwork?.at(-1)?.src ?? null,
      position: video.currentTime,
      duration: Number.isFinite(video.duration) ? video.duration : 0,
      playing: !video.paused,
      pip: document.pictureInPictureElement === video,
    };
    const key = JSON.stringify({ ...state, position: Math.round(state.position) });
    if (key !== last) {
      last = key;
      chrome.runtime.sendMessage(state).catch(() => {});
    }
  };
  setInterval(report, 500);

  chrome.runtime.onMessage.addListener(async (command) => {
    const video = pick();
    if (!video) return;
    if (command.type === "play") video.play();
    if (command.type === "pause") video.pause();
    if (command.type === "toggle") video.paused ? video.play() : video.pause();
    if (command.type === "seek") video.currentTime = command.value * video.duration;
    if (command.type === "skip") video.currentTime += command.value;
    if (command.type === "pip") {
      // Needs a user gesture on some sites; Isle sends it from the click on its own button.
      if (document.pictureInPictureElement) await document.exitPictureInPicture();
      else await video.requestPictureInPicture().catch(() => {});
    }
    report();
  });
})();
