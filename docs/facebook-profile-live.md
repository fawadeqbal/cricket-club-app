# Facebook live on pages and profiles

The app puts every match live on Facebook with no Go live button to press.

| Where | How | Needs Meta approval? |
|---|---|---|
| Pages | **Continue with Facebook** (Facebook Login), then tick the pages | Yes, for people outside the app's roles |
| Personal profile | The same login, tick the profile | Yes, for people outside the app's roles |

Stream keys from Live Producer are no longer offered in the app. Groups only
worked with a stream key (Meta removed the Groups API for all apps in April
2024), so groups aren't offered either.

## One login, then pick

1. In **More › Facebook live** the owner or admin taps **Continue with
   Facebook**. The app gets a one-time code from `fb_connect_start(club,
   'all')` and opens `fb-oauth?state=<code>.x` in a tab inside the app
   (flutter_web_auth_2, Custom Tabs).
2. Facebook Login asks for the page permissions and `publish_video` together.
3. `fb-oauth` swaps the code for a long-lived token and hands the person's
   profile (when `publish_video` was allowed) and every page they manage, with
   tokens, to `fb_connect_offer()`. That keeps them aside for 30 minutes under
   a new code and the function redirects the tab to
   `com.cricketclubmanager.app://facebook?choice=<code>` (or `?error=...`). The
   tab closes and the app is back in front.
4. The app shows `fb_connect_options(code)`: the account, its profile and
   pages, without tokens. The owner ticks what to use and
   `fb_connect_choose(code, ids)` keeps those (`fb_private.pages` and
   `live_destinations`, with the account's id and name) and drops the
   account's others. Tokens of pages not picked are never kept.
5. **Add another Facebook account** opens the login in a fresh tab without the
   browser's Facebook sign-in, so someone else can log in. The app lists every
   page and profile under the Facebook account it came from.

Older app versions keep using the pages-only and profile-only logins
(`<code>` and `<code>.u`), which end on a page that says to go back to the app.

## How the automatic profile option works

1. In **More › Facebook live** the club owner or admin taps **Continue with
   Facebook** and ticks the profile. Facebook Login asks for `publish_video`.
2. The `fb-oauth` Edge Function swaps the login for a long-lived token
   (about 60 days) and saves it on the server (`fb_private.pages`, kind
   `profile`). It never reaches a phone.
3. When a match starts, the server creates a live video on
   `/{user-id}/live_videos` with `status=LIVE_NOW` and
   `privacy={"value":"EVERYONE"}`. It is public as soon as the camera's video
   arrives.
4. **Who can watch** (in the page's or profile's menu, and on the new match
   screen) picks the audience: Public, Friends or Only me for a profile;
   Public or Only page admins (unpublished) for a page.
5. About every 60 days Facebook asks the person to log in again. The app shows
   "The Facebook login has expired. Connect it again" and **Connect again** in
   the profile's menu.

Facebook's own rules for going live through the API (since June 2024):

- The Facebook account must be at least 60 days old.
- A profile needs **professional mode** and at least **100 followers**.
- The video can't be more public than the audience the person picked for
  the app when they logged in. Pick **Public**.

## Setup (once)

1. Run `supabase/migrations/20261212000000_fb_profile.sql` in the Supabase
   SQL editor.
2. Redeploy the `fb-oauth` Edge Function (verify JWT off, same as before).
3. In the Meta app (App ID 1834097141073592) open **Use cases** and add the
   **publish_video** permission and the **Live Video API** feature. In
   Development mode they work right away for app admins, developers and
   testers (**App roles › Roles**).

## Opening it to every Facebook user

While the app is in Development mode, only people with a role on the app can
connect a page or profile. To let any club connect:

### 1. Business Verification

- Meta for Developers › your app › **App settings › Basic**: connect the app to
  a Meta Business portfolio.
- In Business settings › **Security center**, start verification. You need the
  business's legal name, address, phone number and a document such as a
  business registration, utility bill or tax certificate in that name. It
  usually takes 1 to 5 working days.
- Meta requires this for any app that asks for Advanced Access, and the Live
  Video API feature says it is "only available with business verification".

### 2. App Review

Under **App Review › Permissions and features**, request **Advanced Access** for:

- `pages_show_list`, `pages_read_engagement`, `pages_manage_posts` (pages)
- `pages_read_user_content` (pages: read fans' comments on the live video,
  for the strip's comments, polls and the Fans screen)
- `pages_manage_engagement` (pages: like, answer and hide comments on the
  live video, and comment as the page, from the app's Fans screen). Until
  it's granted, only people with a role on the Meta app can use those
  buttons; everyone else gets "Facebook didn't take it".
- `publish_video` and the **Live Video API** feature (profiles)

For each one, Meta asks for:

- A short screen recording that shows the whole flow: log in to the app,
  More › Facebook live › Connect, the Facebook Login screen with the
  permission, then starting a match and the live video appearing on Facebook.
  Show the English UI and say what each tap does.
- A sentence on why the app needs it, for example "The app creates a live video
  on the club's page or the user's profile when they start scoring a cricket
  match, so it goes live without them opening Facebook."
- Test login details for a reviewer (an app account with a club, and a Facebook
  test user or instructions).

The app also needs a privacy policy URL, a terms URL, an app icon, a category
and a **Data deletion** instructions URL in **App settings › Basic**.

### 3. Go live

After approval switch the app to **Live** mode (top of the app dashboard).
Anyone can then connect a page or profile.

Meta reviews profile access (`publish_video`) more strictly than page access.
If it is refused, pages still work automatically and profiles still work with
a stream key.

## Sources

- Live Video API, getting started: https://developers.facebook.com/docs/live-video-api/getting-started
- Live Video API feature: https://developers.facebook.com/documentation/development/features-reference/live-video-api
- User live videos: https://developers.facebook.com/docs/graph-api/reference/user/live_videos/
- Permissions reference: https://developers.facebook.com/docs/permissions
- Business Verification: https://developers.facebook.com/docs/development/release/business-verification
- Groups API deprecation: https://developers.facebook.com/community/threads/2076398286093257/
