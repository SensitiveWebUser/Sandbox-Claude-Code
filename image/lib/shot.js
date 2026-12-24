// scc: source-available under PolyForm Noncommercial 1.0.0 (see LICENSE).
// Implementation of `shot`. Prints the saved path, and page errors to stderr.
const { execFileSync } = require('node:child_process');
const fs = require('node:fs');
const path = require('node:path');
const { pathToFileURL } = require('node:url');
const { parseArgs } = require('node:util');

const USAGE = `usage: shot <url|file> [name.png] [options]
  --full          capture the whole page, not just the window
  --mobile        phone-sized window
  --size WxH      window size (default 1280x800)
  --wait MS       extra time before the screenshot
Saves into the project's .scc/ folder unless the name contains a slash.`;

function fail(message) {
  console.error(`shot: ${message}`);
  process.exit(1);
}

let options;
let args;
try {
  ({ values: options, positionals: args } = parseArgs({
    allowPositionals: true,
    options: {
      full: { type: 'boolean' },
      mobile: { type: 'boolean' },
      size: { type: 'string', default: '1280x800' },
      wait: { type: 'string', default: '0' },
      help: { type: 'boolean', short: 'h' },
    },
  }));
} catch (error) {
  fail(`${error.message}\n${USAGE}`);
}
if (options.help) {
  console.log(USAGE);
  process.exit(0);
}

const [target, name = `shot-${new Date().toISOString().replace(/[:.]/g, '-')}.png`] = args;
const size = /^(\d+)x(\d+)$/.exec(options.size);
if (!target || !size || !/^\d+$/.test(options.wait)) fail(`bad arguments\n${USAGE}`);

let url = target;
if (fs.existsSync(target)) url = pathToFileURL(path.resolve(target)).href;
// Without a scheme it is a host, and scc:3000 is a host and port.
else if (!/^([a-z][a-z0-9+.-]*:\/\/|(about|data|file):)/i.test(target)) url = `http://${target}`;

const outdir = path.join(process.env.SCC_PROJECT || process.cwd(), '.scc');
let output = path.resolve(name);
if (!name.includes('/')) output = path.join(outdir, name);
// scc-outdir creates it, with the files that keep it out of git.
if (output.startsWith(outdir + path.sep)) execFileSync('scc-outdir');

(async () => {
  const { chromium, devices } = require('playwright');
  const browser = await chromium.launch();
  try {
    const view = options.mobile
      ? devices['iPhone 15']
      : { viewport: { width: Number(size[1]), height: Number(size[2]) } };
    const page = await browser.newPage(view);
    page.on('pageerror', (error) => console.error(`page error: ${error.message}`));
    page.on('console', (message) => {
      if (message.type() === 'error') console.error(`console error: ${message.text()}`);
    });
    const response = await page.goto(url, { waitUntil: 'load', timeout: 30000 });
    if (response && !response.ok()) console.error(`warning: HTTP ${response.status()} from ${url}`);
    // Best effort: a page that polls never goes idle.
    await page.waitForLoadState('networkidle', { timeout: 3000 }).catch(() => {});
    if (Number(options.wait)) await page.waitForTimeout(Number(options.wait));
    fs.mkdirSync(path.dirname(output), { recursive: true });
    await page.screenshot({ path: output, fullPage: Boolean(options.full) });
    console.log(output);
  } finally {
    await browser.close();
  }
})().catch((error) => fail(error.message));
