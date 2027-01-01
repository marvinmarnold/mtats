// SPDX-License-Identifier: MIT
// lint-claims.mjs against small pages: fixtures/lint-claims holds one page that keeps every rule, and one
// page per rule that breaks it and nothing else. The names in the fixtures are made up; the real ones are
// written down in docs/ only. Run with `npm test`; no package has to be installed.
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { mkdirSync, mkdtempSync, readdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { dirname, join } from 'node:path';
import { after, test } from 'node:test';
import { fileURLToPath } from 'node:url';

const here = (path) => fileURLToPath(new URL(path, import.meta.url));
const fixture = (name) => readFileSync(here(`fixtures/lint-claims/${name}`), 'utf8');
const PASS = fixture('pass.html');
const CLAIMS = fixture('claims.json');
const SENTENCE = JSON.parse(CLAIMS).independence_sentence;
const scratch = mkdtempSync(join(tmpdir(), 'lint-claims-'));
after(() => rmSync(scratch, { recursive: true }));

/** Runs the lint in a repo that holds only what it reads. `files` adds or replaces files; null leaves one out. */
function run(files = {}) {
  const root = mkdtempSync(join(scratch, 'repo-'));
  const all = {
    'docs/claims.json': CLAIMS,
    'Scripts/min-macos.txt': '26.0\n',
    'README.md': '# mtats\n\nRequires macOS 26 or later.\n',
    'site/src/data/latest.json': '{ "sizeBytes": 1503918 }',
    'site/dist/index.html': PASS,
    ...files,
  };
  for (const [path, text] of Object.entries(all)) if (text !== null) {
    mkdirSync(dirname(join(root, path)), { recursive: true });
    writeFileSync(join(root, path), text);
  }
  const { status, stdout, stderr } = spawnSync(process.execPath, [here('lint-claims.mjs'), root], { encoding: 'utf8' });
  const findings = stderr.trim().split('\n').slice(0, -1);
  return { status, output: stdout + stderr, findings, rules: [...new Set(findings.map((f) => f.split(': ')[2]))] };
}
function passes(files, what = JSON.stringify(files)) {
  const { status, output } = run(files);
  assert.equal(status, 0, `${what} should pass:\n${output}`);
}
function breaks(rule, files, what = JSON.stringify(files)) {
  const result = run(files);
  assert.deepEqual([result.status, result.rules], [1, [rule]], `${what} should break ${rule} and nothing else:\n${result.output}`);
  return result;
}
const body = (html) => ({ 'site/dist/index.html': PASS.replace('</body>', () => `${html}</body>`) });
const head = (html) => ({ 'site/dist/index.html': PASS.replace('</head>', () => `${html}</head>`) });
const readme = (text) => ({ 'README.md': `# mtats\n\n${text}\n` });

test('the page that keeps every rule passes, and the lint did read it', () => {
  assert.match(run().output, /OK: 1 page\(s\) and README\.md; macOS 26\.0 stated 3 time\(s\), download size 1\.5 MB 1 time\(s\)/);
});

const RULES = readdirSync(here('fixtures/lint-claims')).filter((n) => n.endsWith('.html') && n !== 'pass.html').map((n) => n.slice(0, -5));
test('there is a page for each rule', () => {
  const rules = [...readFileSync(here('lint-claims.mjs'), 'utf8').matchAll(/report\('([a-z-]+)'/g)].map((m) => m[1]);
  assert.deepEqual(RULES.toSorted(), [...new Set(rules)].toSorted());
});
for (const rule of RULES) test(`${rule}.html breaks ${rule} and nothing else`, () => {
  const { findings } = breaks(rule, { 'site/dist/index.html': fixture(`${rule}.html`) });
  assert.match(findings[0], /^site\/dist\/index\.html: (<[a-z0-9]+>|the page): /); // the file and the element
});

test('banned phrases: markup and spelling do not hide them', () => {
  for (const html of ['<p>THE <b>on</b>ly one</p>', '<p>the<br>only one</p>', '<p>the&nbsp;only one</p>', '<p>the\n  first one</p>',
    '<p>the&#x20;only one</p>', '<p>works-with</p>', '<p>&ldquo;Certified&rdquo;</p>', '<p>Official<sup>1</sup></p>',
    '<img src="/a.png" alt="Our partner">', '<a href="/" title=official>x</a>', '<button aria-label="Powered by us">x</button>',
    '<svg><text>built with care</text></svg>'])
    breaks('banned-phrase', body(html), html);
  for (const html of ['<meta name="description" content="The first monitor">', '<meta property="og:description" content="the only monitor">',
    '<script type="application/ld+json">{ "description": "The official app" }</script>'])
    breaks('banned-phrase', head(html), html);
  breaks('banned-phrase', { 'site/dist/404.html': '<title>The only page</title>' });
  for (const text of ['the **only** one', 'the\nonly one', '- Built *with* care', '## Official', '<!-- x --><b>the</b> first', '![Our partner](a.png)'])
    breaks('banned-phrase', readme(text), text);
});
test('banned phrases: words that only look like them pass', () => {
  for (const html of ['<p>Unofficial. Partnerless. The onlyness of the firstborn.</p>', '<p class="partner">x</p>', '<!-- official --><script>"official"</script>', '<ul><li>the</li><li>only</li></ul>'])
    passes(body(html), html);
});

test('other products: on the comparison page and nowhere else', () => {
  const text = '<p>Smaller than Other Monitor</p>';
  passes({ 'site/dist/compare.html': text });
  passes({ 'site/dist/compare/index.html': text });
  breaks('other-product', { 'site/dist/compare-more.html': text });
  breaks('other-product', { 'site/dist/other-monitor.html': '<p>x</p>' });
  breaks('other-product', { 'site/dist/screens/other_monitor.png': 'x' });
  for (const html of ['<p>Other <i>Mon</i>itor&trade;</p>', '<p>OTHER-MONITOR-style</p>', '<a href="https://other-monitor.example/">x</a>',
    '<p>Smaller than Gauges.</p>'])
    breaks('other-product', body(html), html);
  for (const line of ['An Other Monitor alternative', '[x](https://other%2Dmonitor.example)', '`open <Other Monitor>`', '| a | Other Monitor |'])
    breaks('other-product', readme(line), line);
});

test('a tool whose reading has not shipped: nowhere', () => {
  for (const html of ['<p>La<span>ter To</span>ol</p>', '<p>Latervendor’s limits</p>', '<p>Latership</p>', '<p>Get it with later-get.</p>',
    '<img src="/latertool.png" alt="">', '<img srcset="/a.png 1x, /later_tool.png 2x" alt="">', '<a href="https://latervendor.example">x</a>', '<a href="#later-tool">x</a>'])
    breaks('not-shipped-tool', body(html), html);
  breaks('not-shipped-tool', { 'site/dist/index.html': PASS.replace('<title>', '<title>Later Tool: ') });
  breaks('not-shipped-tool', { 'site/dist/later-tool.html': '<p>x</p>' });
  breaks('not-shipped-tool', { 'site/dist/compare.html': '<p>Later Tool</p>' });
  breaks('not-shipped-tool', readme('Shows what Later **Tool** reports'));
  passes(body('<p>Tools break sooner or later; tooling is hard. Laterally.</p>'));
});

test('a shipped tool: not in a title, a main heading, a share title, one of our addresses or a file name', () => {
  for (const html of ['<h1>Limits for <b>Shipped</b>tool</h1>', '<h1><button>Shippedtool</button></h1>', '<img src="/screens/shippedtool-panel.png" alt="">', '<a href="/for/shipvendor">x</a>',
    '<a href="https://mtats.app/shippedtool">x</a>', '<img src="https://cdn.example/shippedtool.png" alt="">', '<svg><title>Shippedtool</title></svg>',
    '<img srcset="/a.png 1x, /shippedtool.png 2x" alt="">',
    '<svg><image xlink:href="/shippedtool.png"/></svg>'])
    breaks('tool-in-title', body(html), html);
  for (const html of ['<meta property="og:title" content="mtats and Shippedtool">', '<meta name="twitter:title" content="mtats and Shipvendor">',
    '<meta property="og:image" content="https://mtats.app/shippedtool.png">', '<link rel="icon" href="/shipvendor.svg">'])
    breaks('tool-in-title', head(html), html);
  breaks('tool-in-title', { 'site/dist/shippedtool.html': PASS });
  breaks('tool-in-title', { 'site/dist/screens/shippedtool.png': 'x' });
  passes(readme(`Shows the limits that Shippedtool reports.\n\n${SENTENCE}`));
  breaks('tool-in-title', { 'README.md': `# mtats for Shippedtool\n\n${SENTENCE}\n` });
  breaks('tool-in-title', { 'README.md': `mtats for Shippedtool\n===\n\n${SENTENCE}\n` });
  for (const line of ['![The panel](docs/shippedtool.png)', '[x](https://mtats.app/shippedtool)', '<https://mtats.app/shippedtool>',
    '![The panel][p]\n\n[p]: https://cdn.example/shippedtool.png'])
    breaks('tool-in-title', readme(`${line}\n\n${SENTENCE}`), line);
});

test('the independence sentence: in the text of every page that names a tool', () => {
  const page = (html) => ({ 'site/dist/more.html': `<p>Shows what Shippedtool reports.</p>${html}` });
  passes(page(`<p>${SENTENCE}</p>`));
  for (const html of ['', `<!-- ${SENTENCE} -->`, `<img src="/a.png" alt="${SENTENCE}">`, `<p>${SENTENCE.replace('is independent', 'is not independent')}</p>`])
    breaks('independence-sentence', page(html), html);
  breaks('independence-sentence', readme('Shows what Shippedtool reports.'));
});

test('llms.txt is read like the README', () => {
  const llms = (text) => ({ 'site/dist/llms.txt': `# mtats\n\n${text}\n` });
  passes(llms(`Shows what Shippedtool reports.\n\n${SENTENCE}`));
  breaks('independence-sentence', llms('Shows what Shippedtool reports.'));
  breaks('tool-in-title', { 'site/dist/llms.txt': `# mtats for Shippedtool\n\n${SENTENCE}\n` });
  breaks('minimum-macos', llms('Requires macOS 14 or later.'));
  breaks('download-size', llms('A download of 1.5 MB.'));
});

test('the minimum macOS', () => {
  for (const html of ['<p>Requires macOS 14</p>', '<p>macOS&nbsp;14+</p>', '<p>macOS <b>14</b> or later</p>', '<p>MACOS 26.1 or later</p>', '<img src="/a.png" alt="macOS 15 or later">',
    '<p>macOS 14 and later</p>', '<p>macOS 14 or newer</p>', '<p>macOS 14 or higher</p>', '<p>macOS 14 and up</p>'])
    breaks('minimum-macos', body(html), html);
  breaks('minimum-macos', readme('Requires macOS 14 or later.'));
  breaks('minimum-macos', { 'Scripts/min-macos.txt': '27.0\n' });
  passes(body('<p>Requires macOS 26. An older release said macOS 14, and macOS 15 cannot run it.</p>'));
});

test('the download size', () => {
  for (const html of ['<p>A 1.50 MB download</p>', '<p>1,5 MB</p>', '<p>1.4&#8239;MiB</p>', '<p>about 2 megabytes</p>', '<img src="/a.png" alt="1.4 MB">'])
    breaks('download-size', body(html), html);
  breaks('download-size', { 'site/src/data/latest.json': '{ "sizeBytes": 1560000 }' }); // 1.6 MB
  breaks('download-size', { 'site/src/data/latest.json': null });
  passes({ 'site/src/data/latest.json': null, 'site/dist/index.html': PASS.replace('1.5 MB · ', '') });
  passes({ 'site/dist/more.html': '<p>12 MB</p>' }); // the comparison page will state other sizes
  passes(body('<p>memory 9.8 GB of 16 GB, 84 KB</p>'));
  breaks('download-size', readme('The disk image is 1.5 MB.'));
  passes(readme('Uses 19 MB of memory; 24 GB of unified memory; 1.2 MB/s; 3 MB per second.'));
});

test('the lint never passes on nothing', () => {
  const fails = (files, words) => {
    const { status, output } = run(files);
    assert.equal(status, 1, output);
    assert.match(output, words);
  };
  fails({ 'site/dist/index.html': null }, /build the site first/);
  fails({ 'README.md': null }, /README\.md/);
  fails({ 'docs/claims.json': null }, /claims\.json/);
  fails({ 'Scripts/min-macos.txt': '26\n' }, /must hold one/);
  const edit = (change) => { const claims = JSON.parse(CLAIMS); change(claims); return { 'docs/claims.json': JSON.stringify(claims) }; };
  fails(edit((c) => { c.banned_phrases = []; }), /banned_phrases is empty/);
  fails(edit((c) => { delete c.not_shipped; }), /not_shipped must be a list/);
  fails(edit((c) => { c.shipped[1].release = null; }), /limits-shipped: "release"/);
  fails(edit((c) => { c.not_shipped[0].release = '1.0.0'; }), /limits-later: "release"/);
  fails(edit((c) => { c.not_shipped[0].id = 'cpu'; }), /id of its own/);
  fails(edit((c) => { delete c.not_shipped[0].vendor; }), /go together/);
});

test('docs/claims.json: every name and phrase in it is found, and the charter says the same', () => {
  const text = readFileSync(here('../../docs/claims.json'), 'utf8');
  const claims = JSON.parse(text);
  const charter = readFileSync(here('../../docs/CHARTER.md'), 'utf8');
  const page = (words) => ({ 'docs/claims.json': text, 'site/dist/index.html': `<p>smaller than ${words}</p>` });
  passes(page('before'));
  for (const name of claims.other_products) breaks('other-product', page(name), name);
  for (const entry of claims.not_shipped)
    for (const name of [entry.tool, entry.vendor, ...(entry.also ?? [])].filter(Boolean)) breaks('not-shipped-tool', page(name), name);
  for (const phrase of claims.banned_phrases) {
    breaks('banned-phrase', page(phrase), phrase);
    assert.ok(charter.includes(`"${phrase}"`), `docs/CHARTER.md does not list "${phrase}"`);
  }
  assert.ok(charter.includes(claims.independence_sentence), 'docs/CHARTER.md has another independence sentence');
  assert.ok(charter.includes(`\`${claims.comparison_page}\``), 'docs/CHARTER.md does not name the comparison page');
});
