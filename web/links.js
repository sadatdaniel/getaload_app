// Links to the app's own pages (a[href="/files/…"]) are real links, so a middle or Ctrl click opens a new tab. A normal
// click belongs to the app, which switches the page itself: without this the browser would load everything again.
document.addEventListener('click', (e) => {
  const plain = e.button === 0 && !(e.ctrlKey || e.metaKey || e.shiftKey || e.altKey);
  if (plain && e.target.closest && e.target.closest('a[href^="/"]')) e.preventDefault();
}, true);
