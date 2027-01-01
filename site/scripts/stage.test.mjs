// SPDX-License-Identifier: MIT
// The models move the same way every time, and every word they can show is in the built page, where the
// claims lint reads it. Run after a build.
import assert from 'node:assert/strict';
import { existsSync, readFileSync } from 'node:fs';
import test from 'node:test';
import { app, output, sessions, tabs } from '../src/data/scenes.js';
import { area, moment, trace, walk } from '../src/scripts/stage.js';

test('the same seed gives the same figures', () => {
  const a = walk(3), b = walk(3);
  for (let i = 0; i < 90; i++) assert.deepEqual(a.tick(), b.tick());
  assert.equal(a.now().history.length, 60);
});

test('figures stay within what they can be', () => {
  const w = walk(11);
  for (let i = 0; i < 2000; i++) {
    const f = w.tick();
    for (const load of [f.cpu, f.memory, ...f.cores]) assert.ok(load >= 0 && load <= 100, `${load}`);
    assert.ok(!/NaN/.test(trace(f.history) + area(f.history, 256, 40)));
  }
});

test('moth starts to wait at the third second, in every round', () => {
  assert.deepEqual([0, 2, 3, 9, 10, 13].map((t) => moment(t).state), ['calm', 'calm', 'waiting', 'waiting', 'calm', 'waiting']);
  assert.deepEqual([5, 6].map((t) => moment(t).hint), [false, true]);
});

const page = new URL('../dist/index.html', import.meta.url);
test('every word a model can show is in the built pages', { skip: !existsSync(page) && 'not built' }, () => {
  const decode = (s) => s.replace(/&gt;/g, '>').replace(/&lt;/g, '<').replace(/&#39;/g, "'").replace(/&quot;/g, '"').replace(/&amp;/g, '&').replace(/\s+/g, ' ');
  const m = output.moth;
  const words = [app.section, app.needsYou, app.waited, app.barWaiting, app.tool, 'click it', 'Answer', ...sessions.flatMap((s) => [s.name, s.folder, s.state]),
    ...tabs.filter((t) => t !== 'moth').flatMap((t) => output[t]), ...m.asked, ...m.before, ...m.waiting, ...m.after];
  for (const name of ['agents.html']) {
    const html = decode(readFileSync(new URL(name, page), 'utf8'));
    for (const word of words) assert.ok(html.includes(decode(word)), `${name}: ${word}`);
  }
});

const html = (name) => readFileSync(new URL(name, page), 'utf8');
const panelOf = (name) => html(name).split('class="ppanel"')[1].split('class="foot"')[0];
const headings = (panel) => [...panel.matchAll(/class="sec-h[^"]*"[^>]*>.*?<\/svg>([A-Za-z]+)</gs)].map((m) => m[1]);

test('the agents model shows its own section alone', { skip: !existsSync(page) && 'not built' }, () => {
  assert.deepEqual(headings(panelOf('agents.html')), ['mAgents']);
});

test('in the monitor model one press shows one reading, and Checkup below CPU', { skip: !existsSync(page) && 'not built' }, () => {
  const panel = panelOf('index.html');
  assert.deepEqual(headings(panel), ['CPU', 'Checkup', 'Memory', 'Network']);
  assert.deepEqual([...panel.matchAll(/data-w="(\w+)"/g)].map((m) => m[1]), ['cpu', 'cpu', 'memory', 'network']);
  for (const id of ['cpu', 'memory', 'network']) assert.match(html('index.html'), new RegExp(`type="radio" name="item" id="item-${id}"`));
  const css = readFileSync(new URL('../src/styles/site.css', import.meta.url), 'utf8');
  assert.match(css, /\.stage-monitor \.sec\[data-w\] \{ display: none; \}/);
});
