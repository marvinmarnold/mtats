// SPDX-License-Identifier: MIT
// Plays a clip while it is on screen, never by itself under reduced motion, and stops it on Pause.

export function clips(doc, win) {
  const still = win.matchMedia('(prefers-reduced-motion: reduce)');
  const all = [...doc.querySelectorAll('.clip')].map((root) => ({
    root, button: root.querySelector('.play'), videos: [...root.querySelectorAll('video')], playing: !still.matches, seen: false,
  }));
  if (!all.length) return;

  function apply(clip) {
    clip.button.classList.toggle('paused', !clip.playing);
    for (const video of clip.videos) {
      // The other shape is not displayed.
      const shown = win.getComputedStyle(video).display !== 'none';
      // A browser may refuse to start it: the button then says Play. A start cut short by pause() below (scrolled past
      // before it loaded) is no refusal.
      if (shown && clip.playing && clip.seen) video.play()?.catch((error) => {
        if (error?.name === 'AbortError') return;
        clip.playing = false;
        clip.button.classList.add('paused');
      });
      else video.pause();
    }
  }

  const observer = new win.IntersectionObserver((entries) => {
    for (const entry of entries) {
      const clip = all.find((c) => c.root === entry.target);
      clip.seen = entry.isIntersecting;
      apply(clip);
    }
  });

  for (const clip of all) {
    for (const video of clip.videos) {
      video.muted = true;
      video.removeAttribute('controls');
    }
    clip.button.hidden = false;
    clip.button.addEventListener('click', () => {
      clip.playing = !clip.playing;
      apply(clip);
    });
    apply(clip);
    observer.observe(clip.root);
  }
  still.addEventListener('change', () => {
    if (still.matches) for (const clip of all) { clip.playing = false; apply(clip); }
  });
  // A turned phone or a resized window shows the other shape.
  win.matchMedia('(max-width: 40rem)').addEventListener('change', () => all.forEach(apply));
}
