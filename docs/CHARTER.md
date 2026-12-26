# Charter: what the site and the README may say

mtats is a small system monitor for the Mac's menu bar.

This page holds the rules for all public copy: the site, the README, the repository's description and topics, release notes and posts. `docs/claims.json` lists what the app does today and what it does not do yet. A check on every pull request looks in the built pages and the README for the listed words and names, the minimum macOS and the download size. The rest of this page is for a person to check.

## The description
- Until a release shows the plan limits of a coding agent: "A small system monitor for your Mac's menu bar".
- From that release on: "See whether your Mac or your plan will run out first".

## Naming other companies and their products
1. **Never in a name or a headline.** Not in the name of the app, a plugin, a plugin list or the repository; not in the repository's description, a package name, a domain or the path of a page; not in a page title, a main heading, a share title, the title of a post or of a panel section, a logo or the file name of a picture. No logo and no window of another company in a picture. No trademark sign.
2. **Only in a sentence that describes.** "Shows the session and weekly limits that [tool] reports on this Mac." The sentence is factual and stands apart from our own name and slogan. A row in the panel may say whose limit it shows, and a repository topic may name a tool once its reading has shipped.
3. **A tool only when it is true.** A coding agent or its maker is named only when `docs/claims.json` lists the reading under `shipped`.
4. **With the independence sentence.** Every page that names a tool, the README included, says in its text: "mtats is independently developed and is not affiliated with, endorsed by or sponsored by the companies whose tools are named on this page."
5. **Other monitors and usage tools on one page.** They are named on the comparison page, `/compare`, and nowhere else. That page shows only what was measured on the same Mac, and every row that was measured. It says nothing about what another maker intends.

No company has approved these rules or our wording, and no copy may suggest that one has. If a company objects to a sentence, use general words: "your coding agent's plan limits". Mac, macOS and Apple silicon name the platform and are not covered by these five points.

## Words that are not used
"official", "powered by", "built with", "partner", "certified", "works with", "the only", "the first".

They claim a tie or a rank that we do not have. The check finds these exact words, also in passing: "for the first time" has to be written another way. Other forms with the same meaning ("officially", "partnered") are not used either.

## Memory
Copy says "Memory", never "RAM". The settings key stays `ram`.

## When copy changes
Copy about what the app does changes in a site-only pull request (the site, the README and `docs/claims.json`, nothing that is built into the app), merged after the stable release that makes it true. The site is deployed on every merge that touches it; the app changes only with a release.

## Figures
- The minimum macOS is the one in `Scripts/min-macos.txt`.
- The download size is worked out from the published file: bytes divided by 1,000,000, with one decimal. It is never typed, and the README states none.
- Never in public copy: how many people download, install or use mtats; what anything cost or earned; targets, odds and forecasts; a measurement without the Mac, the macOS version and the settings it was taken with.

## Links
`utm_medium` is only `paid`, `organic` or `email`.

## The check
After a site build, `node site/scripts/lint-claims.mjs` reads the built HTML pages and the README, and names the file, the element and the rule. Of any other file it sees only the name, and it skips comments, style sheets, class names and scripts (structured data aside). It checks:

- the listed words;
- the listed names, where each may stand, and the independence sentence;
- the minimum macOS, where copy says "requires macOS 26", "macOS 26+" or "macOS 26 or later" (also "and later", "or newer", "or higher", "and up"). It is strict: "macOS 27 or later" fails even in a sentence about something else;
- the download size: an MB figure on the home page must be the published one, and the README has none.

A person checks the rest: a feature that is not shipped and has no name to look for, "RAM", measurements, links, other forms of the listed words, pictures, the update feed, `Releases/`, `docs/`, and the names, posts and settings of point 1 that live outside this repository. `cd site && npm test` tests the check itself.
