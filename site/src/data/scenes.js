// SPDX-License-Identifier: MIT
// What the two models on the site show. Every name, folder and figure here is made up.

/** How the released app draws things. A release that changes them changes this object alone. */
export const app = {
  section: 'mAgents',
  needsYou: 'needs you: input needed',
  waited: 'waiting 3m',
  /** The menu bar item: its words while nobody waits, and while somebody does (the symbol changes too). */
  barCalm: '4',
  barWaiting: '1 needs you',
  tool: 'Claude Code',
};

/** The loop of the agents model, in seconds: moth starts to wait at `waitsAt`. */
export const loop = { length: 10, waitsAt: 3, hintAt: 6 };

/** In the order the panel lists them while moth waits. `calm` is the place while nobody does. */
export const sessions = [
  { name: 'moth', folder: 'docs', age: '12m', state: 'working', calm: 1 },
  { name: 'fern', folder: 'ios-app', age: '47m', state: 'working', calm: 0 },
  { name: 'tide', folder: 'shop-api', age: '2h', state: 'working', calm: 2 },
  { name: 'kite', folder: 'web-tests', age: '1h', state: 'idle', calm: 3 },
];

/** What each tab of the plain box shows; moth's changes with its state. */
export const tabs = ['tide', 'moth', 'fern', 'kite'];
export const output = {
  tide: ['> Make the order endpoint reject an empty cart.', '', 'Added the check and a test for it.', 'Running the tests…', '  41 passed, 0 failed', 'Working…'],
  fern: ['> Move the settings screen to the new layout.', '', 'Moved 3 views.', 'Building for the simulator…', '', 'Working…'],
  kite: ['> Run the browser tests again.', '', '  18 passed, 0 failed', '', 'Done. Nothing else to do.', '> _'],
  moth: {
    asked: ['> Update the install page.', ''],
    before: ['Reading the two guides…', '', 'Working…'],
    waiting: ['The two guides disagree about the', 'minimum version. Which one should', 'I follow?'],
    after: ['Following the release notes.', 'Rewriting the page…', '', 'Working…'],
  },
};

/** The first figures of both models; a seeded walk moves on from them. */
export const readings = { seed: 7, cpu: 12, memory: 61, down: 1.2, up: 84, cores: [22, 9, 31, 6, 14, 4, 11, 3] };
