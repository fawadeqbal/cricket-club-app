# Public match pages

Anyone with a link can follow a match or tournament without the app:

- `https://cricket.fawadiqbal.dev/m/<code>`: live score, full scorecard, commentary, result, or the countdown before the match.
- `https://cricket.fawadiqbal.dev/t/<code>`: fixtures, live scores, points table, leaders and awards.

`<code>` is the first 8 hex digits of the match or tournament id.

## How it works

1. Every time the app saves a match that is public (`is_public`, on by default), it also saves a ready-made snapshot in `matches.public_card` (`lib/public/public_card.dart`). It holds names and cricket numbers only: no phone numbers, member ids or money. Tournaments get `tournaments.public_card` the same way.
2. The page (`web_public/pub/app.js`) reads the snapshot through the `public_match(code)` / `public_tournament(code)` functions, which anyone can call and which return nothing for private matches.
3. The page subscribes to Supabase Realtime changes on that match row and fetches the snapshot again on every change, so the score moves ball by ball. If the live connection drops it polls every 15 seconds and shows a "Connection lost" banner.
4. The **Website** workflow (`.github/workflows/admin-web.yml`) runs on every push and every 10 minutes. It writes a real page for each public match changed in the last 45 days, with link-preview tags and a 1200x630 `og.png`, so WhatsApp shows the score in the preview. Links to older or brand-new matches still open through `404.html`, just without the preview image.

In the app, the link icon on the scoring, scorecard, result and availability screens (and on a tournament) opens the share sheet: switch the public link on or off, copy it, send it on WhatsApp, show a QR code, share a score image, and choose whether commentary and squads appear.

Database changes: `supabase/migrations/20261208040000_public_pages.sql`.

## Live video player

When the club's studio is sending the match, the Live tab shows the picture from the ground (WebRTC from the relay). Under it: sound, picture in picture (where the browser has it) and full screen.

- Full screen opens from the button, a double tap, a double click or the F key (M toggles sound). Esc, the button, a double tap or the phone's Back button closes it.
- Chrome, Edge, Firefox, Android and iPad use the browser's full screen for the whole player; Android phones also turn to landscape. iPhone Safari can only put a video full screen, so it opens Safari's own full-screen player; the score strip is drawn into the picture, so it stays. Anywhere full screen isn't allowed, the player fills the window instead.
- In full screen the buttons sit along the top (the score strip is at the bottom) and fade after 3 seconds. The page under the player is not redrawn while full screen is open, because that would close it; it catches up on exit.
- A phone held sideways without full screen gets a player that fits the screen height.
- When the picture isn't moving there is always a button over it, in the page and in full screen:
  - paused by the browser or phone (autoplay refused, Low Power Mode, back from picture in picture): a play button;
  - connection lost, or the picture froze for about 9 seconds: **Reload video**, while it also tries again by itself after 3 s, then longer, up to 15 s (at once when the phone comes back online);
  - still connecting after 10 seconds: **Try again**;
  - the club stopped the video while the match goes on: a slim bar with **Check again** where the picture was. It also checks every 15 s and the picture comes back by itself.

## Camera page

The page a phone films from (`/cam/#<token>`) has the same full screen: the button, a double tap on the picture, or F. On iPhone, where the page only fills the window, the Back gesture closes it. Also:

- **Try now** while it is reconnecting, in the side panel and in full screen, instead of waiting for the countdown.
- **Camera stopped** over the picture when the camera goes away (a call or another app takes it, or the phone locks), with **Restart camera**. It also restarts the camera by itself when the page comes back to the front. Viewers see a still picture meanwhile, and the side panel says so.

## Local preview

```
node tool/public_site/build.mjs /tmp/site   # shell pages only without SUPABASE_URL
```
Open `m/?m=<code>` on any static server; `window.PUBLIC_MOCK = (fn, args) => ({...})` set before `app.js` loads replaces the Supabase calls.
