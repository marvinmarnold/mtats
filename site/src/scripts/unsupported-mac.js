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
  if (hints.architecture === 'x86') reasons.push('has an Intel chip');
  const major = parseInt(hints.platformVersion, 10);
  if (major > 0 && major < parseInt(minOS, 10)) reasons.push(`runs macOS ${major}`);
  return reasons.length ? `This Mac ${reasons.join(' and ')}, so mtats will not start on it.` : null;
}
