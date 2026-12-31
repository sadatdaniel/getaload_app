// What a website does by itself, and a page drawn by Flutter has to be taught.

// Links to the app's own pages (a[href="/files/…"]) are real links, so a middle or Ctrl click opens a new tab. A normal
// click belongs to the app, which switches the page itself: without this the browser would load everything again.
document.addEventListener('click', (e) => {
  const plain = e.button === 0 && !(e.ctrlKey || e.metaKey || e.shiftKey || e.altKey);
  if (plain && e.target.closest && e.target.closest('a[href^="/"]')) e.preventDefault();
}, true);

// The browser's own menu (Back, Paste, Open link in new tab) opens everywhere except where the app has one of its own: the
// app says so while the mouse moves (lib/shared/ui.dart, OwnMenu). A finger held down is the app's, except in a field.
document.addEventListener('contextmenu', (e) => {
  const field = e.composedPath()[0].closest?.('input, textarea');
  if (window.getaloadOwnMenu || (e.pointerType === 'touch' && !field)) e.preventDefault();
}, true);

// When the button that was clicked disappears, the browser takes the keyboard away from the app: Escape and the other
// keys would do nothing until the next click. Not for a field that is still there: a phone would open its keyboard again.
document.addEventListener('focusout', (e) => setTimeout(() => {
  const field = e.target.matches?.('input, textarea') && e.target.isConnected;
  if (!field && document.activeElement === document.body && document.hasFocus()) {
    document.querySelector('flutter-view')?.focus();
  }
}), true);
