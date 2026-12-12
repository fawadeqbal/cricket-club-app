// Renders build/promo/*.html (from gen.py) to PNGs next to them.
//   npm i --no-save playwright && npx playwright install chromium   (once)
//   node tool/promo/render.cjs
const { chromium } = require('playwright');
const { readdirSync } = require('node:fs');
const { join, resolve } = require('node:path');

(async () => {
  const dir = resolve(__dirname, '../../build/promo');
  const browser = await chromium.launch({ args: ['--allow-file-access-from-files'] });
  for (const f of readdirSync(dir).filter((f) => f.endsWith('.html'))) {
    const size = /(^|-)story-/.test(f) ? { width: 1080, height: 1920 } : { width: 1080, height: 1350 };
    const page = await browser.newPage({ viewport: size });
    await page.goto('file://' + join(dir, f));
    await page.waitForTimeout(300);
    await page.screenshot({ path: join(dir, f.replace(/\.html$/, '.png')) });
    await page.close();
    console.log(f.replace(/\.html$/, '.png'));
  }
  await browser.close();
})();
