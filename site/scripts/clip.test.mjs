// SPDX-License-Identifier: MIT
// A clip plays only on screen, never by itself under reduced motion, and stops on Pause.
import assert from 'node:assert/strict';
import { existsSync, readFileSync } from 'node:fs';
import test from 'node:test';
import { clips } from '../src/scripts/clip.js';

function made({ reduced = false, narrow = false } = {}) {
  const on = {};
  const video = (shape) => ({ shape, paused: true, muted: false, controls: true, play() { this.paused = false; }, pause() { this.paused = true; }, removeAttribute() { this.controls = false; } });
  const videos = [video('wide'), video('tall')];
  const classes = new Set();
  const button = { hidden: true, classList: { toggle: (c, yes) => (yes ? classes.add(c) : classes.delete(c)), add: (c) => classes.add(c) }, addEventListener: (_, f) => { on.click = f; } };
  const root = { querySelector: () => button, querySelectorAll: () => videos };
  const still = { matches: reduced, addEventListener: (_, f) => { on.still = f; } };
  const win = {
    matchMedia: (q) => (q.includes('reduced-motion') ? still : { addEventListener: () => {} }),
    getComputedStyle: (v) => ({ display: (v.shape === 'tall') === narrow ? 'block' : 'none' }),
    IntersectionObserver: class { constructor(f) { on.see = (seen) => f([{ target: root, isIntersecting: seen }]); } observe() {} },
  };
  clips({ querySelectorAll: () => [root] }, win);
  const playing = () => videos.filter((v) => !v.paused).map((v) => v.shape);
  return { on, videos, button, classes, still, playing };
}

test('only the clip that is displayed plays, and only on screen', () => {
  for (const [narrow, shape] of [[false, 'wide'], [true, 'tall']]) {
    const c = made({ narrow });
    assert.deepEqual(c.playing(), []);
    c.on.see(true);
    assert.deepEqual(c.playing(), [shape]);
    assert.ok(c.videos.every((v) => v.muted && !v.controls) && !c.button.hidden);
    c.on.see(false);
    assert.deepEqual(c.playing(), []);
  }
});

test('Pause stops it, and it stays stopped when it comes back on screen', () => {
  const c = made();
  c.on.see(true);
  c.on.click();
  c.on.see(false);
  c.on.see(true);
  assert.deepEqual(c.playing(), []);
  assert.ok(c.classes.has('paused'));
  c.on.click();
  assert.deepEqual(c.playing(), ['wide']);
});

test('under reduced motion it does not play until asked, and stops when that is turned on', () => {
  const c = made({ reduced: true });
  c.on.see(true);
  assert.deepEqual(c.playing(), []);
  assert.ok(c.classes.has('paused'));
  c.on.click();
  assert.deepEqual(c.playing(), ['wide']);
  c.still.matches = true;
  c.on.still();
  assert.deepEqual(c.playing(), []);
});

test('scrolled past before it loaded, it still plays later; refused by the browser, its button says Play', async () => {
  for (const [name, stopped] of [['AbortError', false], ['NotAllowedError', true]]) {
    const c = made();
    const play = c.videos[0].play;
    c.videos[0].play = () => Promise.reject(Object.assign(new Error(name), { name }));
    c.on.see(true);
    c.on.see(false);
    await new Promise(setImmediate);
    c.videos[0].play = play;
    c.on.see(true);
    assert.deepEqual(c.playing(), stopped ? [] : ['wide'], name);
    assert.equal(c.classes.has('paused'), stopped, name);
  }
});

const page = new URL('../dist/index.html', import.meta.url);
test('every clip in the page is muted, loops, plays inline, waits to be started and has its files', { skip: !existsSync(page) && 'not built' }, () => {
  const videos = readFileSync(page, 'utf8').match(/<video[^>]*>/g);
  assert.equal(videos.length, 10);
  for (const tag of videos) {
    for (const word of [' muted', ' loop', ' playsinline', 'preload="none"']) assert.ok(tag.includes(word), `${word}: ${tag}`);
    assert.ok(!tag.includes('autoplay'), tag);
    for (const [, path] of tag.matchAll(/(?:src|poster)="([^"]+)"/g)) assert.ok(existsSync(new URL(`../public${path}`, import.meta.url)), path);
  }
});
