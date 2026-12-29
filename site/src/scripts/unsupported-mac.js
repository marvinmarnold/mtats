// SPDX-License-Identifier: MIT
// Why this visitor's Mac cannot run mtats, or null when the browser does not say that it cannot.
// Only Chromium browsers tell (User-Agent Client Hints). Safari and Firefox report every Mac as an Intel Mac
// on 10.15, so nothing is read from the user agent string.
export async function unsupportedMac(uaData, minOS) {
  if (uaData?.platform !== 'macOS') return null;
  let hints;
  try {
    hints = await uaData.getHighEntropyValues(['architecture', 'platformVersion']);
  } catch {
    return null;
  }
  const reasons = [];
  // "Your browser says": a browser running under Rosetta may report Intel on an Apple silicon Mac.
  if (hints.architecture === 'x86') reasons.push('has an Intel chip');
  const [major, minor = 0] = String(hints.platformVersion).split('.').map(Number);
  const [minMajor, minMinor = 0] = minOS.split('.').map(Number);
  if (major > 0 && (major < minMajor || (major === minMajor && minor < minMinor))) reasons.push(`runs macOS ${major}`);
  return reasons.length ? `Your browser says this Mac ${reasons.join(' and ')}. mtats will not start on such a Mac.` : null;
}
