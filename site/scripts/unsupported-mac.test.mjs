// SPDX-License-Identifier: MIT
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { unsupportedMac } from '../src/scripts/unsupported-mac.js';

const mac = (architecture, platformVersion) => ({ platform: 'macOS', getHighEntropyValues: async () => ({ architecture, platformVersion }) });

test('warns an Intel Mac and an older macOS', async () => {
  assert.equal(await unsupportedMac(mac('x86', '26.1.0'), '26'), 'Your browser says this Mac has an Intel chip. mtats will not start on such a Mac.');
  assert.equal(await unsupportedMac(mac('arm', '15.7.1'), '26'), 'Your browser says this Mac runs macOS 15. mtats will not start on such a Mac.');
  assert.equal(await unsupportedMac(mac('x86', '14.0.0'), '26'), 'Your browser says this Mac has an Intel chip and runs macOS 14. mtats will not start on such a Mac.');
});

test('says nothing when the Mac can run it or the browser does not tell', async () => {
  assert.equal(await unsupportedMac(mac('arm', '26.0.0'), '26'), null);
  assert.equal(await unsupportedMac(mac('arm', '27.1.0'), '26'), null);
  assert.equal(await unsupportedMac(mac('', ''), '26'), null);
  assert.equal(await unsupportedMac(mac('arm', '26.0.0'), '26.0'), null);
  assert.equal(await unsupportedMac(undefined, '26'), null);
  assert.equal(await unsupportedMac({ platform: 'Windows' }, '26'), null);
  assert.equal(await unsupportedMac({ platform: 'macOS', getHighEntropyValues: async () => { throw new Error('denied'); } }, '26'), null);
});
