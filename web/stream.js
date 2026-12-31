// Plays a repackaged stream of the server (/v1/play) in a <video> as if it were the whole file: full timeline, seeking,
// steady memory. The server starts anywhere on ?t=seconds and keeps the original times, so a seek outside the buffer
// simply asks again from there. Used by lib/shared/browser_video_web.dart.
// ponytail: MediaSource only; iPhones need ManagedMediaSource, add it when someone watches there.
window.getaloadStream = (video, base, type, duration, start) => {
  const AHEAD = 45, BEHIND = 20; // seconds kept in memory after and before the current moment
  const source = new MediaSource(), url = URL.createObjectURL(source);
  let buffer, request, run = 0, want = start, timer, seekTimer;
  const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
  const idle = async () => { while (buffer.updating) await new Promise((r) => buffer.addEventListener('updateend', r, { once: true })); };
  const range = (t, slack = 0.3) => {
    const b = video.buffered;
    for (let i = 0; i < b.length; i++) if (b.start(i) - slack <= t && t < b.end(i)) return [b.start(i), b.end(i)];
  };
  const remove = async (from, to) => { await idle(); if (to > from) { buffer.remove(from, to); await idle(); } };

  async function append(data, me) {
    for (;;) {
      await idle();
      if (me !== run) return;
      try { return buffer.appendBuffer(data); } catch (e) {
        if (e.name !== 'QuotaExceededError') throw e;
        await remove(0, video.currentTime - 5); // the browser's memory limit: drop what was watched, wait for the rest
        await sleep(500);
      }
    }
  }

  async function load(t, fresh) {
    const me = ++run;
    want = t;
    request?.abort();
    request = new AbortController();
    for (let tries = 0; me === run; tries++) {
      try {
        await idle();
        if (me !== run) return;
        if (fresh) { if (source.readyState === 'open') buffer.abort(); await remove(0, Infinity); fresh = false; }
        const r = await fetch(`${base}&t=${t.toFixed(3)}`, { signal: request.signal });
        if (!r.ok) { video.getaloadError = (await r.text()).trim(); return source.readyState === 'open' && source.endOfStream('decode'); }
        for (const body = r.body.getReader(); ;) {
          const { done, value } = await body.read();
          if (me !== run) return;
          if (done) { await idle(); if (me === run && source.readyState === 'open') source.endOfStream(); return; }
          await append(value, me);
          tries = 0;
          while (me === run && (range(video.currentTime)?.[1] ?? 0) - video.currentTime > AHEAD) {
            await remove(0, video.currentTime - BEHIND);
            await sleep(500);
          }
        }
      } catch (e) {
        if (me !== run || video.error) return;
        if (tries >= 6) { video.getaloadError = 'the connection to the server was lost'; return source.readyState === 'open' && source.endOfStream('network'); }
        await sleep(1000 * (tries + 1)); // a network hiccup or a server restart: go on where the buffer ends
        t = range(video.currentTime)?.[1] ?? video.currentTime;
      }
    }
  }

  const seeking = () => {
    clearTimeout(seekTimer);
    const t = video.currentTime;
    if (range(t) || (Math.abs(t - want) < 0.5 && !video.buffered.length)) return;
    seekTimer = setTimeout(() => load(video.currentTime, true), 150); // dragging the bar asks once, at the end
  };
  source.addEventListener('sourceopen', () => {
    if (buffer) return;
    buffer = source.addSourceBuffer(type);
    source.duration = duration;
    video.addEventListener('loadedmetadata', () => { if (start > 0) video.currentTime = start; }, { once: true });
    video.addEventListener('seeking', seeking);
    // The picture can begin a moment after the asked time; browsers wait there forever.
    timer = setInterval(() => {
      const t = video.currentTime, b = video.buffered;
      if (video.readyState < 3 && !range(t, 0) && b.length && b.start(0) > t && b.start(0) - t < 2) video.currentTime = b.start(0) + 0.01;
    }, 300);
    load(start);
  });
  return {
    url,
    stop() {
      run++;
      request?.abort();
      clearInterval(timer);
      clearTimeout(seekTimer);
      video.removeEventListener('seeking', seeking);
      URL.revokeObjectURL(url);
    },
  };
};

// While another file is opened the video has no size for a moment and Flutter takes it off the page, sometimes twice,
// which makes the browser pause it. Nobody asked for that: carry on. Returns a function that ends this.
window.getaloadKeepPlaying = (video) => {
  const { pause } = video;
  let asked = false; // by a person or the app, through pause(); media keys count too once it has settled
  let opened = 0;
  video.pause = () => { asked = !video.paused; pause.call(video); };
  const fresh = () => { asked = false; opened = Date.now(); };
  const sized = () => { opened = Date.now(); };
  const go = () => {
    const settling = !video.isConnected || !video.played.length || Date.now() - opened < 2000;
    if (!asked && !video.ended && settling) video.play().catch(() => {});
    asked = false;
  };
  video.addEventListener('emptied', fresh);
  video.addEventListener('loadedmetadata', sized);
  video.addEventListener('pause', go);
  return () => {
    video.removeEventListener('emptied', fresh);
    video.removeEventListener('loadedmetadata', sized);
    video.removeEventListener('pause', go);
    delete video.pause;
  };
};
