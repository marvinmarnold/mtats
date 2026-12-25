// SPDX-License-Identifier: MIT
// Usage: node site/scripts/lint-claims.mjs [<repo root>]   (after a site build)
// Checks every built page (site/dist) and README.md against docs/claims.json. The rules and their
// reasons are in docs/CHARTER.md. This is not a part of `npm run build`: the release and the site
// deploy run that build, and a rule about wording must never be able to stop them.
import { existsSync, readdirSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';

const SITE = 'https://mtats.app/';

// ---- A page or the README as a list of segments: { where, kind, text, title?, image? }
//   text     what a reader sees             spoken   words in an attribute: alt, title, description
//   address  a link or a file               code     comments, scripts, class names: read for names only
// title: it headlines the page. image: the address is a picture's.

// Text runs on through every other element, so a name with a <b> or a <span> inside is still one word.
const BLOCKS = new Set(('address article aside blockquote body button caption dd details dialog div dl dt fieldset figcaption figure ' +
  'footer form h1 h2 h3 h4 h5 h6 head header html legend li main nav ol option p pre section select summary svg table tbody td text ' +
  'textarea tfoot th thead title tr ul').split(' '));
const GAPS = new Set(['br', 'hr', 'img', 'sub', 'sup']);
const SPOKEN = /^(alt|title|label|placeholder|content|value|summary|aria-.+)$/;
const ADDRESS = /^(href|src|srcset|poster|action|data|xlink:href)$/;
const TOKEN = new RegExp([
  /<!--(?<comment>[\s\S]*?)(?:-->|$)/, /<![a-z][^>]*>/,
  /<(?<raw>script|style)\b(?<rawAttributes>[^>]*)>(?<rawText>[\s\S]*?)<\/\k<raw>\s*>/,
  /<(?<closing>\/?)(?<tag>[a-z][^\s/>]*)(?<attributes>(?:"[^"]*"|'[^']*'|[^>"'])*)>/,
].map((r) => r.source).join('|'), 'gi');
const ATTRIBUTE = /([^\s=/"'>]+)(?:\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'>]+)))?/g;

const ENTITIES = { amp: '&', lt: '<', gt: '>', quot: '"', apos: "'", period: '.', plus: '+', hyphen: '-',
  shy: '', zwj: '', zwnj: '', NoBreak: '', ZeroWidthSpace: '' };
const character = (code) => (code > 0 && code <= 0x10ffff ? String.fromCodePoint(code) : ' ');
// Any other named character counts as a space: none of them is a part of a name or phrase we look for.
const decode = (text) => text
  .replace(/&(?:#x([0-9a-f]+);?|#(\d+);?|([a-z][a-z0-9]*);)/gi, (_, hex, dec, name) =>
    hex ? character(parseInt(hex, 16)) : dec ? character(Number(dec)) : ENTITIES[name] ?? ' ')
  .replace(/[\u00AD\u200B-\u200D\u2060\uFEFF]/g, ''); // characters that take no room

function readHTML(html) {
  const segments = [];
  const open = ['body'];
  let text = '';
  const endBlock = () => {
    const title = open.some((tag) => tag === 'title' || tag === 'h1');
    text = decode(text).replace(/\s+/g, ' ').trim();
    if (text) segments.push({ where: `<${open.at(-1)}>`, kind: 'text', text, title });
    text = '';
  };
  const readAttributes = (tag, source) => {
    const attributes = [...source.matchAll(ATTRIBUTE)].map((m) => [m[1].toLowerCase(), decode(m[2] ?? m[3] ?? m[4] ?? '')]);
    const get = (name) => attributes.find(([key]) => key === name)?.[1] ?? '';
    const meta = tag === 'meta' ? get('property') || get('name') : '';
    const image = /^(img|image|source|video)$/.test(tag) || /image/.test(meta) || /icon/.test(get('rel'));
    const code = [tag]; // the names of the tag and its attributes, and the values that nobody reads
    for (const [name, value] of attributes) {
      code.push(name);
      const where = meta ? `<meta ${meta}>` : `<${tag} ${name}>`;
      if (ADDRESS.test(name) || (name === 'content' && /^(https?:\/)?\//.test(value)))
        for (const address of name === 'srcset' ? value.split(/,\s+|(?<=\s[\d.]+[wx]),/) : [value]) segments.push({ where, kind: 'address', text: address, image });
      else if (SPOKEN.test(name)) segments.push({ where, kind: 'spoken', text: value, title: name === 'content' && /^(og|twitter):title$/.test(meta) });
      else code.push(value);
    }
    segments.push({ where: `<${tag}>`, kind: 'code', text: code.join(' ') });
  };
  let end = 0;
  for (const token of html.matchAll(TOKEN)) {
    text += html.slice(end, token.index);
    end = token.index + token[0].length;
    const { comment, raw, rawAttributes, rawText, closing, attributes } = token.groups;
    const tag = token.groups.tag?.toLowerCase();
    if (comment) segments.push({ where: 'a comment', kind: 'code', text: decode(comment) });
    if (raw) {
      readAttributes(raw, rawAttributes);
      segments.push({ where: `<${raw}>`, kind: /ld\+json/.test(rawAttributes) ? 'spoken' : 'code', text: decode(rawText) });
    }
    if (GAPS.has(tag)) text += ' ';
    if (BLOCKS.has(tag)) {
      endBlock();
      if (!closing) open.push(tag);
      else if (open.lastIndexOf(tag) > 0) open.length = open.lastIndexOf(tag);
    }
    if (tag && !closing) readAttributes(tag, attributes);
  }
  text += html.slice(end);
  endBlock();
  return segments;
}

// The README: each block (paragraph, heading, list item) is read as HTML once its Markdown marks are gone.
function readMarkdown(markdown) {
  const segments = [];
  let block = [];
  const endBlock = (next) => {
    const source = block.join('\n');
    const where = `line ${next - block.length + 1}`;
    const title = /^ {0,3}#\s/.test(source) || /^[^\n]+\n=+\s*$/.test(source);
    for (const [, mark, address] of source.matchAll(/(!?)\[[^\]]*\]\(([^)]*)\)/g)) segments.push({ where, kind: 'address', text: decode(address), image: mark === '!' });
    for (const [, address] of source.matchAll(/^ {0,3}\[[^\]]+\]:\s*(\S+)/gm)) segments.push({ where, kind: 'address', text: decode(address), image: /\.(png|jpe?g|gif|svg|webp)$/i.test(address) });
    for (const [address] of source.matchAll(/https?:\/\/[^\s)>"'`]+/g)) segments.push({ where, kind: 'address', text: decode(address) });
    const text = source.replace(/\]\([^)]*\)/g, ']').replace(/[*`~[\]]|\\(?=\W)|(?<!\w)_+|_+(?!\w)/g, '');
    for (const s of readHTML(text)) segments.push({ ...s, where, title: s.title || (title && s.kind === 'text') });
    block = [];
  };
  const lines = markdown.split('\n');
  lines.forEach((line, i) => {
    const heading = /^ {0,3}#{1,6}\s/.test(line);
    if (!line.trim() || heading || /^\s*([-*+]|\d+[.)])\s/.test(line)) endBlock(i);
    if (line.trim()) block.push(line);
    if (heading) endBlock(i + 1);
  });
  endBlock(lines.length);
  return segments.filter((s) => s.text);
}

// ---- What the rules look for

const literal = (word) => word.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
const words = (phrase, gap) => new RegExp(`(?<![\\p{L}\\p{Nd}])${phrase.split(' ').map(literal).join(gap)}(?![\\p{L}\\p{Nd}])`, 'iu');
const phrasePattern = (phrase) => words(phrase, '[\\s\\p{Pd}]+');
const namePattern = (name) => words(name, '[\\s\\p{Pd}_.+]*'); // also "claude-code" and "ClaudeCode"
// A name that is also an ordinary word counts only with its capital and after a lower-case word: "than Stats".
const ordinaryWordPattern = (name) => new RegExp(`(?<=\\p{Ll}[,:]?\\s+)${literal(name)}(?![\\p{L}\\p{Nd}])`, 'u');

const MINIMUM = /requires\s+macOS\s+(\d+(?:\.\d+)*)|macOS\s+(\d+(?:\.\d+)*)(?:\s+or\s+later|\s*\+)/giu;
const withoutZeros = (version) => version.replace(/(\.0)+$/, '');
// "1.5 MB", but not a rate ("1.2 MB/s") and not an amount of memory ("19 MB of memory", "16 GB RAM").
const SIZE = /(?<![\d.,])(\d+(?:[.,]\d+)?)[\s\p{Pd}]*([KMG]i?B|(?:kilo|mega|giga)bytes?)(?!\p{L})(?!\s*\/|\s+per\s|\s+(?:of\s+)?(?:\p{L}+\s+)?(?:memory|RAM)(?!\p{L}))/giu;

const unescaped = (address) => { try { return decodeURIComponent(address); } catch { return address; } };
/** The path of an address on our own site, or of a picture anywhere; '' for a link to another site. */
function ownPath({ text, image }) {
  let url;
  try { url = new URL(text.trim().split(/\s+/)[0], SITE); } catch { return ''; }
  return image || url.origin === new URL(SITE).origin ? unescaped(url.pathname) : '';
}

function loadClaims(root) {
  const claims = JSON.parse(readFileSync(join(root, 'docs/claims.json'), 'utf8'));
  const need = (condition, what) => { if (!condition) throw new Error(`docs/claims.json: ${what}`); };
  for (const key of ['shipped', 'not_shipped', 'banned_phrases', 'other_products', 'ordinary_words']) need(Array.isArray(claims[key]), `${key} must be a list`);
  for (const key of ['banned_phrases', 'other_products', 'comparison_page', 'independence_sentence', 'min_macos_source']) need(claims[key]?.length, `${key} is empty`);
  const entries = [...claims.shipped, ...claims.not_shipped];
  need(new Set(entries.map((e) => e.id)).size === entries.length, 'every entry needs an id of its own');
  for (const e of entries) {
    need(e.id && e.description, `an entry lacks its id or description: ${JSON.stringify(e)}`);
    need(claims.shipped.includes(e) ? /^\d+\.\d+\.\d+$/.test(e.release) : e.release === null, `${e.id}: "release" is the version that shipped it, and null under not_shipped`);
    need(Boolean(e.tool) === Boolean(e.vendor), `${e.id}: a tool and its vendor go together`);
  }
  return claims;
}

function lint(root) {
  const claims = loadClaims(root);
  const minimum = readFileSync(join(root, claims.min_macos_source), 'utf8').trim();
  if (!/^\d+\.\d+$/.test(minimum)) throw new Error(`${claims.min_macos_source} must hold one <major>.<minor>, not '${minimum}'`);
  const dist = join(root, 'site/dist');
  if (!existsSync(join(dist, 'index.html'))) throw new Error('site/dist/index.html is missing: build the site first');
  const data = join(root, 'site/src/data/latest.json'); // what the build read; absent before the first release
  const size = existsSync(data) ? `${(JSON.parse(readFileSync(data, 'utf8')).sizeBytes / 1_000_000).toFixed(1)} MB` : null;

  const tools = (entries) => entries.filter((e) => e.tool).map((e) => ({ id: e.id, patterns: [e.tool, e.vendor, ...(e.also ?? [])].map(namePattern) }));
  const shipped = tools(claims.shipped).flatMap((t) => t.patterns);
  const notShipped = tools(claims.not_shipped);
  const others = claims.other_products.map((name) => (claims.ordinary_words.includes(name) ? ordinaryWordPattern : namePattern)(name));
  const banned = claims.banned_phrases.map(phrasePattern);
  const first = (patterns, text) => { for (const p of patterns) { const m = p.exec(text); if (m) return m; } return null; };

  const findings = [];
  const counts = { pages: 0, minimums: 0, sizes: 0 };

  function check(file, path, segments) {
    const report = (rule, where, match, why) => {
      const around = match.input.slice(Math.max(0, match.index - 30), match.index + match[0].length + 30).replace(/\s+/g, ' ').trim();
      findings.push(`${file}: ${where}: ${rule}: "${match[0]}" ${why} (in "${around}")`);
    };
    let named = null;
    for (const segment of segments) {
      const { where, kind, title } = segment;
      const text = kind === 'address' ? unescaped(segment.text) : segment.text;

      const other = path !== claims.comparison_page && first(others, text);
      if (other) report('other-product', where, other, `is another product; only ${claims.comparison_page} may name it`);
      for (const { id, patterns } of notShipped) {
        const match = first(patterns, text);
        if (match) report('not-shipped-tool', where, match, `belongs to a reading that has not shipped (${id})`);
      }
      named ??= first(shipped, text);
      const headline = first(shipped, kind === 'address' ? ownPath(segment) : title ? text : '');
      if (headline) report('tool-in-title', where, headline, "names a tool or its vendor in a title, a main heading, a share title, one of our addresses or a picture's file name");

      if (kind !== 'text' && kind !== 'spoken') continue;
      for (const match of banned.map((p) => p.exec(text)).filter(Boolean)) report('banned-phrase', where, match, 'may not be used');
      for (const match of text.matchAll(MINIMUM)) {
        counts.minimums++;
        if (withoutZeros(match[1] ?? match[2]) !== withoutZeros(minimum)) report('minimum-macos', where, match, `is not the minimum, which is ${minimum} (${claims.min_macos_source})`);
      }
      if (path !== '/' && file !== 'README.md') continue;
      const memory = 'write an amount of memory as "N MB of memory"';
      for (const match of text.matchAll(SIZE)) {
        if (file === 'README.md') report('download-size', where, match, `is a size, and the README states none; ${memory}`);
        else if (`${match[1]} ${match[2]}` === size) counts.sizes++;
        else report('download-size', where, match, `is not the size of the published download (${size ?? 'none was published for this build'}); ${memory}`);
      }
    }
    const isPage = file === 'README.md' || file.endsWith('.html'); // and not a picture or a style sheet
    if (named && isPage && !segments.some((s) => s.kind === 'text' && s.text.includes(claims.independence_sentence)))
      report('independence-sentence', 'the page', named, `is named, so the page must say: ${claims.independence_sentence}`);
  }

  for (const name of readdirSync(dist, { recursive: true }).sort()) {
    const path = `/${name}`.replace(/(\/index)?\.html$/, '') || '/';
    const segments = [{ where: 'its path', kind: 'address', text: path }];
    if (name.endsWith('.html')) { counts.pages++; segments.push(...readHTML(readFileSync(join(dist, name), 'utf8'))); }
    check(`site/dist/${name}`, path, segments);
  }
  check('README.md', null, readMarkdown(readFileSync(join(root, 'README.md'), 'utf8')));
  return { findings, counts, minimum, size };
}

try {
  const root = process.argv[2] ?? fileURLToPath(new URL('../..', import.meta.url));
  const { findings, counts, minimum, size } = lint(root);
  for (const finding of findings) console.error(finding);
  if (findings.length) throw new Error(`${findings.length} finding(s); the rules are in docs/CHARTER.md`);
  console.log(`claims lint OK: ${counts.pages} page(s) and README.md; macOS ${minimum} stated ${counts.minimums} time(s), download size ${size ?? '(none published)'} ${counts.sizes} time(s)`);
} catch (error) {
  console.error(`claims lint: ${error.message}`);
  process.exit(1);
}
