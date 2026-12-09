// Renders the live stream graphics (web_public/pub/strip.js) from sample
// data to PNGs, to eyeball them without a camera:
//
//   GRAPHICS_OUT=build/graphics flutter test test/live_graphics_test.dart
//   node tool/graphics_preview/render.mjs build/graphics [fonts dir]
//
// Each <name>.json (OverlayData.toJson) becomes <name>.png beside it.
import { createRequire } from 'node:module';
import { readFileSync, readdirSync, writeFileSync, existsSync } from 'node:fs';
import { join, dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const { chromium } = createRequire(import.meta.url)('playwright');
const here = dirname(fileURLToPath(import.meta.url));
const dir = resolve(process.argv[2] || 'build/graphics');
const fonts = process.argv[3] ? resolve(process.argv[3]) : null;
const strip = readFileSync(join(here, '../../web_public/pub/strip.js'), 'utf8');
const face = (name, file) =>
  fonts && existsSync(join(fonts, file))
    ? `@font-face{font-family:'${name}';src:url(data:font/ttf;base64,${readFileSync(join(fonts, file)).toString('base64')})}`
    : '';

const browser = await chromium.launch();
const page = await browser.newPage({ viewport: { width: 1280, height: 720 } });
await page.setContent(`<style>${face('Inter', 'Inter.ttf')}${face('Space Grotesk', 'SpaceGrotesk.ttf')}
  body{margin:0}</style><canvas id=c width=1280 height=720></canvas>
  <span style="font-family:Inter">.</span><span style="font-family:'Space Grotesk'">.</span>
  <script>${strip}</script>`);
await page.evaluate(() => document.fonts.ready);
for (const f of readdirSync(dir).filter((f) => f.endsWith('.json'))) {
  const data = JSON.parse(readFileSync(join(dir, f), 'utf8'));
  const png = await page.evaluate((d) => {
    const cv = document.getElementById('c'), c = cv.getContext('2d');
    // A grass-and-sky backdrop in place of the camera picture.
    const g = c.createLinearGradient(0, 0, 0, 720);
    g.addColorStop(0, '#A9C9E0'); g.addColorStop(0.3, '#6F8597'); g.addColorStop(0.4, '#3E7A35'); g.addColorStop(1, '#4A8C3A');
    c.fillStyle = g; c.fillRect(0, 0, 1280, 720);
    window.Strip.draw(c, d, { strip: true, popups: true, now: Date.now() });
    return cv.toDataURL('image/png');
  }, data);
  writeFileSync(join(dir, f.replace(/\.json$/, '.png')), Buffer.from(png.split(',')[1], 'base64'));
  console.log('wrote', f.replace(/\.json$/, '.png'));
}
await browser.close();
