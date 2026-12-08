# Public match pages

Anyone with a link can follow a match or tournament without the app:

- `https://fawadeqbal.github.io/cricket-club-app/m/<code>`: live score, full scorecard, commentary, result, or the countdown before the match.
- `https://fawadeqbal.github.io/cricket-club-app/t/<code>`: fixtures, live scores, points table, leaders and awards.

`<code>` is the first 8 hex digits of the match or tournament id.

## How it works

1. Every time the app saves a match that is public (`is_public`, on by default), it also saves a ready-made snapshot in `matches.public_card` (`lib/public/public_card.dart`). It holds names and cricket numbers only: no phone numbers, member ids or money. Tournaments get `tournaments.public_card` the same way.
2. The page (`web_public/pub/app.js`) reads the snapshot through the `public_match(code)` / `public_tournament(code)` functions, which anyone can call and which return nothing for private matches.
3. The page subscribes to Supabase Realtime changes on that match row and fetches the snapshot again on every change, so the score moves ball by ball. If the live connection drops it polls every 15 seconds and shows a "Connection lost" banner.
4. The **Website** workflow (`.github/workflows/admin-web.yml`) runs on every push and every 10 minutes. It writes a real page for each public match changed in the last 45 days, with link-preview tags and a 1200x630 `og.png`, so WhatsApp shows the score in the preview. Links to older or brand-new matches still open through `404.html`, just without the preview image.

In the app, the link icon on the scoring, scorecard, result and availability screens (and on a tournament) opens the share sheet: switch the public link on or off, copy it, send it on WhatsApp, show a QR code, share a score image, and choose whether commentary and squads appear.

Database changes: `supabase/migrations/20261208040000_public_pages.sql`.

## Local preview

```
node tool/public_site/build.mjs /tmp/site/cricket-club-app   # shell pages only without SUPABASE_URL
```
Open `m/?m=<code>` on any static server; `window.PUBLIC_MOCK = (fn, args) => ({...})` set before `app.js` loads replaces the Supabase calls.
