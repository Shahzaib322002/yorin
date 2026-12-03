// Runs before first paint: applies a light/dark choice saved by the theme button (the only thing the site
// stores, in this browser only) and marks that JavaScript is available for the scroll-reveal styles.
(function () {
  var d = document.documentElement;
  d.classList.add('js');
  try {
    var t = localStorage.getItem('yorin-theme');
    if (t === 'light' || t === 'dark') d.dataset.theme = t;
  } catch {
    /* storage blocked: follow the OS */
  }
})();
