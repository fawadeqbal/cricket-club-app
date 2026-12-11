# SEO: marketing site

Same approach as the Vibe landing site, built into `tool/public_site/`.

## What's in place

| Area | Where |
|---|---|
| Title, description, keywords, canonical, robots (`max-image-preview:large`), Open Graph with `en_PK`/`ur_PK` locales, Twitter card | `head()` in `site_layout.mjs` |
| English ↔ Urdu `hreflang` on every page that exists in both | `BOTH` in `site_layout.mjs` |
| Structured data on every page: Organization (CodeCrood), WebSite, MobileApplication (free, Android, Pakistan), WebPage with breadcrumbs, FAQPage from the page's `<details>` questions | `structuredData()` in `site_layout.mjs` |
| 6 search landing pages, each in English and Urdu: cricket scoring app, cricket club management app, cricket tournament app, live streaming cricket with score, tape ball cricket scoring, Urdu cricket app | `landing_pages.mjs` → `/<slug>/`, `/ur/<slug>/` |
| Footer "Cricket apps" column linking every landing page from every page | `footer()` |
| Sitemap with hreflang alternates, priorities, lastmod where known; robots.txt naming search and AI crawlers; `llms.txt`; web manifest | `build.mjs` |
| Search Console / Bing verification | repository variables `GOOGLE_SITE_VERIFICATION`, `BING_SITE_VERIFICATION` |

## Launch checklist (once)

- [ ] Google Search Console → Add property → URL prefix `https://cricket.fawadiqbal.dev/` → HTML tag. Copy only the `content="…"` value into the repository variable `GOOGLE_SITE_VERIFICATION` (Settings → Secrets and variables → Actions → Variables), re-run the Website workflow, then press Verify.
- [ ] Search Console → Sitemaps → submit `sitemap.xml`. URL Inspection → Request indexing for `/`, `/ur/`, `/cricket-scoring-app/`, `/cricket-tournament-app/`, `/cricket-club-management-app/`.
- [ ] Bing Webmaster Tools → Import from Google Search Console (also covers DuckDuckGo, Yahoo and ChatGPT search).
- [ ] Test a page in Google's Rich Results Test and the WhatsApp / Facebook link preview.

## What actually moves rankings (ongoing)

Technical SEO makes the site eligible; these get it ranked. Long-tail Pakistani searches ("tape ball scoring app", "cricket app Urdu", "cricket tournament app points table") are realistic within weeks; "cricket scoring app" on its own is competitive and takes longer. Nobody can promise position 1.

1. **Google Play listing** with the main words in the title ("Club Manager: Cricket Scoring") and a link to the site.
2. **Every public match and tournament link** already points to this domain; each share on WhatsApp/Facebook is a visit and a signal. Ask clubs to put the tournament link in their Facebook page posts.
3. **Backlinks**: Pakistani tech sites (ProPakistani, TechJuice), local cricket Facebook groups and league pages, AlternativeTo, Product Hunt.
4. **Short videos** of the Facebook Live score strip on TikTok / Reels / Shorts, linking to the site.
5. **More pages**, each with a real angle (not the same page with a word swapped): city pages for big tape-ball scenes (Karachi, Lahore, Peshawar), a blog post per month (how to calculate net run rate, how to run a Ramzan night tournament, tape-ball rules).

## Adding a landing page

Add an entry to `LANDING` in `tool/public_site/landing_pages.mjs` with both `en` and `ur` copy. It gets its page, hreflang, schema, sitemap entry, footer link and `llms.txt` line automatically. Keep every claim true to the app, and bump `UPDATED` when you change copy.

## Social posts and link tags

Post images for Instagram, Facebook, TikTok and YouTube Shorts come from the real screenshots in `test/shots/`: `python3 tool/promo/gen.py && node tool/promo/render.cjs` writes them to `build/promo/`. Keep every line on a post true to the screen it shows. Urdu posts (`ur-*`) use `tool/promo/NotoNastaliqUrdu.ttf` (SIL Open Font License, from github.com/google/fonts).

Tag every link you post so admin → Marketing site shows where visits came from, for example `https://cricket.fawadiqbal.dev/?utm_source=instagram&utm_campaign=score-kya-hai` (`utm_source` = instagram, facebook, tiktok, youtube or whatsapp). The QR code next to the home page's download button opens `/download/?utm_source=qr`, so scans from a computer screen show as their own source.

## Guides

`web_site/guides/` holds evergreen pages people search for and share in groups: a net run rate calculator (`guides/net-run-rate/`, the calculator is in `site.js` and uses the same ICC method as `NrrTally` in `lib/scoring/engine.dart`), how to score a match and how to run a tournament. They carry Article structured data (`"article": true` in the settings line) and are linked from the footer. Add one a month with a real angle; keep every claim about the app true.
