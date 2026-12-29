// Jump to a part of the video.
document.querySelectorAll('[data-t]').forEach(function (b) {
  b.addEventListener('click', function () { var v = document.getElementById('v'), go = function () { v.currentTime = +b.dataset.t; v.play(); }; v.scrollIntoView({ block: 'center' }); if (v.readyState) go(); else { v.addEventListener('loadedmetadata', go, { once: true }); v.load(); } });
});
