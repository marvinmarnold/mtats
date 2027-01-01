// SPDX-License-Identifier: MIT
// Moves the models on the page: one second at a time, and only while one of them is on screen.
import { loop, readings } from '../data/scenes.js';

/** Seeded random numbers, 0 to 1 (mulberry32). */
export function random(seed) {
  let a = seed >>> 0;
  return () => {
    a = (a + 0x6d2b79f5) >>> 0;
    let t = Math.imul(a ^ (a >>> 15), a | 1);
    t ^= t + Math.imul(t ^ (t >>> 7), t | 61);
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
  };
}

const within = (value, low, high) => Math.min(Math.max(value, low), high);

/** A source of sample readings: the same seed gives the same figures, second after second. */
export function walk(seed = readings.seed) {
  const next = random(seed);
  const step = (value, size, low, high) => within(value + (next() - 0.5) * size, low, high);
  let { cpu, memory, down, up } = readings;
  let cores = readings.cores;
  const history = [];
  function tick() {
    // Mostly quiet, with a short burst now and then, as a Mac at work looks.
    cpu = next() < 0.08 ? 35 + next() * 30 : step(cpu + (12 - cpu) * 0.4, 9, 3, 70);
    memory = step(memory, 1.2, 55, 68);
    down = step(down, 0.5, 0.1, 3);
    up = step(up, 30, 12, 240);
    cores = cores.map((_, i) => Math.round(within(cpu * (i < 4 ? 1.6 : 0.5) + (next() - 0.5) * 16, 1, 100)));
    history.push(Math.round(cpu));
    if (history.length > 60) history.shift();
    return now();
  }
  const now = () => ({ cpu: Math.round(cpu), memory: Math.round(memory), down: down.toFixed(1), up: Math.round(up), cores: [...cores], history: [...history] });
  for (let i = 0; i < 60; i++) tick();
  return { tick, now };
}

/** The agents model at second `t` of its loop. */
export function moment(t) {
  const at = t % loop.length;
  return { state: at >= loop.waitsAt ? 'waiting' : 'calm', hint: at >= loop.hintAt, first: at === 0 };
}

/** The history as an area under a line, in a box `width` by `height`; `load` of 100 is the full height. */
export function area(history, width, height) {
  const step = width / (history.length - 1);
  const points = history.map((v, i) => `${(i * step).toFixed(1)} ${(height - (v / 100) * height).toFixed(1)}`);
  return `M0 ${height}L${points.join('L')}L${width} ${height}Z`;
}

/** The logo's line across the hero: its flat part carries the sample CPU, and it ends in the M. */
export function trace(history) {
  const last = history.slice(-30);
  const points = last.map((v, i) => `${Math.round((i * 880) / (last.length - 1))} ${Math.round(100 - Math.min(v, 70) * 0.8)}`);
  return `M-30 100L${points.join('L')}L905 100 945 24 1043 82 1141 24 1181 100H1290`;
}

function start() {
  const still = matchMedia('(prefers-reduced-motion: reduce)');
  const source = walk();
  const stages = [...document.querySelectorAll('[data-scene]')].map((root) => ({ root, t: 0, playing: !still.matches, seen: false, held: false }));
  if (!stages.length) return;
  const line = document.querySelectorAll('.trace path');
  const text = (root, key, value) => root.querySelectorAll(`[data-v="${key}"]`).forEach((el) => { el.textContent = value; });

  function figures(root, f) {
    text(root, 'cpu', `${f.cpu}%`);
    text(root, 'memory', `${f.memory}%`);
    text(root, 'down', `${f.down} MB/s`);
    text(root, 'up', `${f.up} KB/s`);
    root.querySelectorAll('[data-graph]').forEach((el) => el.setAttribute('d', area(f.history, Number(el.dataset.graph), Number(el.dataset.high))));
    text(root, 'peak', `peak ${Math.max(...f.history)}%`);
    root.querySelectorAll('[data-core]').forEach((el) => el.style.setProperty('--load', `${f.cores[el.dataset.core]}%`));
    root.querySelectorAll('[data-load]').forEach((el) => el.style.setProperty('--load', `${f.cpu}%`));
  }

  function draw(stage) {
    if (stage.root.dataset.scene !== 'agents') return;
    const m = moment(stage.t);
    const answer = stage.root.querySelector('.answer-box');
    // Once the visitor has touched it, the model no longer goes back by itself.
    if (m.first && !stage.held && answer) answer.checked = false;
    if (!stage.held || m.state === 'waiting') stage.root.dataset.state = m.state;
    stage.root.toggleAttribute('data-hint', m.hint && !stage.held);
  }

  let timer = 0;
  const running = () => stages.filter((s) => s.playing && s.seen);
  function clock() {
    const needed = running().length > 0 && !document.hidden;
    if (needed && !timer) {
      timer = setInterval(() => {
        const f = source.tick();
        for (const stage of running()) {
          stage.t++;
          figures(stage.root, f);
          draw(stage);
        }
        // The line follows the hero's model, and stands still when that does.
        if (stages[0].playing && stages[0].seen) line.forEach((el) => el.setAttribute('d', trace(f.history)));
      }, 1000);
    } else if (!needed && timer) {
      clearInterval(timer);
      timer = 0;
    }
  }

  const observer = new IntersectionObserver((entries) => {
    for (const entry of entries) stages.find((s) => s.root === entry.target).seen = entry.isIntersecting;
    clock();
  });

  for (const stage of stages) {
    const { root } = stage;
    const button = root.querySelector('.play');
    const label = () => { button.textContent = stage.playing ? 'Pause' : 'Play'; };
    if (button) {
      button.hidden = false;
      label();
      button.addEventListener('click', () => {
        stage.playing = !stage.playing;
        if (stage.playing) stage.held = false;
        label();
        clock();
      });
    }
    root.addEventListener('change', (event) => {
      if (!event.target.matches('input')) return;
      stage.held = true;
      root.removeAttribute('data-hint');
    });
    // A row whose tab is in front already changes nothing, and is still a click.
    root.addEventListener('click', (event) => {
      if (!event.target.closest('label')) return;
      stage.held = true;
      root.removeAttribute('data-hint');
    });
    if (stage.playing) draw(stage);
    observer.observe(root);
  }
  document.addEventListener('visibilitychange', clock);
  still.addEventListener('change', () => {
    if (!still.matches) return;
    for (const stage of stages) {
      stage.playing = false;
      const button = stage.root.querySelector('.play');
      if (button) button.textContent = 'Play';
    }
    clock();
  });
}

if (typeof document !== 'undefined') start();
