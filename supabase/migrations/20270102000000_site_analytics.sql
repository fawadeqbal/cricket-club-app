-- Marketing site analytics, the same as Vibe's admin → Marketing site.
--
-- The website (web_site/site.js) sends small events to site_track(): a page
-- view, a press of a Download / Google Play button, and time on the site when
-- the tab is hidden. No cookies and no third parties: a random visitor id and
-- the current visit live in the visitor's browser only. A visit ends after 30
-- minutes with nothing happening. Bots and link previews are dropped here.
--
-- The admin panel reads admin_site_report(days) and admin_site_visits(...).
-- The day boundaries are Pakistan time (UTC+5).
--
-- Where a visit came from, the device and the bot check are worked out here
-- from the page address, the referrer and the browser's user agent, so the
-- rules live in one tested place (supabase/tests/site_analytics_test.sql).

-- ---------------------------------------------------------------- tables
create table if not exists public.site_visits (
  id            text primary key check (id ~ '^v_[a-z0-9]{8,40}$'),
  visitor_id    text not null check (visitor_id ~ '^u_[a-z0-9]{8,40}$'),
  started_at    timestamptz not null default now(),
  last_at       timestamptz not null default now(),
  landing_path  text not null,
  referrer_host text,
  -- google, whatsapp, facebook, youtube, tiktok, …, direct, or the referring host
  source        text not null default 'direct',
  -- search, social, paid, ai, referral, email, direct (or the link's utm_medium)
  medium        text not null default 'direct',
  campaign      text,
  country       text,
  region        text,
  city          text,
  device        text not null default 'computer' check (device in ('phone', 'tablet', 'computer')),
  os            text not null default 'Other',
  browser       text not null default 'Other',
  lang          text,
  pages         integer not null default 1,
  -- presses of any Download / Google Play button
  clicks        integer not null default 0,
  -- the APK download started (download page) or Google Play opened
  downloads     integer not null default 0,
  last_button   text,
  seconds       integer not null default 0
);
create index if not exists site_visits_started on public.site_visits (started_at desc);
create index if not exists site_visits_last on public.site_visits (last_at desc);
create index if not exists site_visits_visitor on public.site_visits (visitor_id, started_at desc);

create table if not exists public.site_events (
  id       bigserial primary key,
  visit_id text not null references public.site_visits on delete cascade,
  at       timestamptz not null default now(),
  kind     text not null check (kind in ('view', 'click')),
  path     text not null,
  button   text,
  -- click: download (the download page), apk (the file itself), play
  target   text
);
create index if not exists site_events_at on public.site_events (at desc);
create index if not exists site_events_visit on public.site_events (visit_id);

-- Nobody reads or writes these directly: site_track() writes, the admin_site_*
-- functions read.
alter table public.site_visits enable row level security;
alter table public.site_events enable row level security;
revoke all on public.site_visits, public.site_events from anon, authenticated;

-- ------------------------------------------------------------- helpers
-- One query parameter of a page address, cleaned to a short lowercase word.
create or replace function public.site_param(p_url text, p_name text)
returns text language sql immutable set search_path = public as $$
  select nullif(left(regexp_replace(regexp_replace(lower(replace(replace(
           (regexp_match(coalesce(p_url, ''), '[?&]' || p_name || '=([^&#]*)'))[1], '+', '-'), '%20', '-')),
           '%[0-9a-f]{2}', '', 'g'), '[^a-z0-9._-]+', '-', 'g'), 60), '')
$$;

-- "https://m.facebook.com/…" → "facebook.com"
create or replace function public.site_host(p_url text)
returns text language sql immutable set search_path = public as $$
  select nullif(regexp_replace(lower((regexp_match(coalesce(p_url, ''), '^[a-zA-Z][a-zA-Z0-9+.-]*://([^/:?#]+)'))[1]),
                '^(www\.|m\.|l\.|lm\.|mobile\.)', ''), '')
$$;

-- A link opened inside a social app's own browser says so in the user agent.
create or replace function public.site_in_app(p_ua text)
returns text language sql immutable set search_path = public as $$
  select case
    when p_ua ~* 'instagram' then 'instagram'
    when p_ua ~* 'FBAN|FBAV|FB_IAB|FBIOS|\[FB' then 'facebook'
    when p_ua ~* 'musical_ly|tiktok|bytedance' then 'tiktok'
    when p_ua ~* 'snapchat' then 'snapchat'
    when p_ua ~* 'LinkedInApp' then 'linkedin'
    when p_ua ~* 'Twitter' then 'x'
  end
$$;

-- Where a visit came from. Order: the link's utm tags, ad click ids, the
-- referring site, an in-app browser, else direct. The site itself is never a
-- source (p_own is the site's host name).
create or replace function public.site_source(p_url text, p_ref text, p_ua text, p_own text,
  out source text, out medium text, out campaign text, out referrer_host text)
language plpgsql immutable set search_path = public as $$
declare
  ref text := site_host(p_ref);
  utm text := site_param(p_url, 'utm_source');
  hit text[];
begin
  referrer_host := case when ref is null or ref = regexp_replace(lower(coalesce(p_own, '')), '^www\.', '')
                          or ref ~ '(^|\.)(fawadiqbal\.dev|github\.io|localhost)$' then null else ref end;
  campaign := site_param(p_url, 'utm_campaign');

  if utm is not null then
    source := case utm when 'fb' then 'facebook' when 'ig' then 'instagram' when 'insta' then 'instagram'
                       when 'yt' then 'youtube' when 'wa' then 'whatsapp' when 'tt' then 'tiktok'
                       when 'twitter' then 'x' when 'google-ads' then 'google' when 'adwords' then 'google' else utm end;
    medium := coalesce(site_param(p_url, 'utm_medium'),
      case when source in ('google', 'bing', 'duckduckgo', 'yahoo', 'yandex') then 'search'
           when source in ('chatgpt', 'perplexity', 'gemini', 'copilot', 'claude') then 'ai'
           when source in ('facebook', 'instagram', 'tiktok', 'youtube', 'whatsapp', 'x', 'telegram', 'snapchat', 'reddit', 'linkedin') then 'social'
           else 'referral' end);
    return;
  end if;
  if p_url ~ '[?&](gclid|gbraid|wbraid)=' then source := 'google'; medium := 'paid'; return; end if;
  if p_url ~ '[?&]msclkid=' then source := 'bing'; medium := 'paid'; return; end if;
  if p_url ~ '[?&]ttclid=' then source := 'tiktok'; medium := 'paid'; return; end if;

  if referrer_host is not null then
    hit := case
      when referrer_host ~ '(^|\.)google\.[a-z.]+$' and referrer_host !~ '^gemini\.' then array['google', 'search']
      when referrer_host ~ '(^|\.)bing\.com$' then array['bing', 'search']
      when referrer_host ~ '(^|\.)duckduckgo\.com$' then array['duckduckgo', 'search']
      when referrer_host ~ '(^|\.)yahoo\.[a-z.]+$' then array['yahoo', 'search']
      when referrer_host ~ '(^|\.)yandex\.[a-z.]+$' then array['yandex', 'search']
      when referrer_host ~ '(^|\.)(chatgpt\.com|openai\.com)$' then array['chatgpt', 'ai']
      when referrer_host ~ '(^|\.)perplexity\.ai$' then array['perplexity', 'ai']
      when referrer_host ~ '^gemini\.google\.com$' then array['gemini', 'ai']
      when referrer_host ~ '(^|\.)copilot\.microsoft\.com$' then array['copilot', 'ai']
      when referrer_host ~ '(^|\.)claude\.ai$' then array['claude', 'ai']
      when referrer_host ~ '(^|\.)(facebook\.com|fb\.com|fb\.me|messenger\.com)$' then array['facebook', 'social']
      when referrer_host ~ '(^|\.)instagram\.com$' then array['instagram', 'social']
      when referrer_host ~ '(^|\.)tiktok\.com$' then array['tiktok', 'social']
      when referrer_host ~ '(^|\.)(youtube\.com|youtu\.be)$' then array['youtube', 'social']
      when referrer_host ~ '(^|\.)(whatsapp\.com|wa\.me)$' then array['whatsapp', 'social']
      when referrer_host ~ '(^|\.)(t\.co|twitter\.com|x\.com)$' then array['x', 'social']
      when referrer_host ~ '(^|\.)(t\.me|telegram\.org)$' then array['telegram', 'social']
      when referrer_host ~ '(^|\.)snapchat\.com$' then array['snapchat', 'social']
      when referrer_host ~ '(^|\.)reddit\.com$' then array['reddit', 'social']
      when referrer_host ~ '(^|\.)(linkedin\.com|lnkd\.in)$' then array['linkedin', 'social']
      when referrer_host ~ '(^|\.)(gmail\.com|mail\.google\.com|outlook\.(live|office)\.com|mail\.yahoo\.com)$' then array['email', 'email']
      when referrer_host ~ '(^|\.)(play\.google\.com|android-app)$' then array['play', 'referral']
    end;
    if hit is not null then source := hit[1]; medium := hit[2]; return; end if;
    source := left(referrer_host, 60); medium := 'referral'; return;
  end if;
  if p_url ~ '[?&]fbclid=' then source := coalesce(site_in_app(p_ua), 'facebook'); medium := 'social'; return; end if;
  source := site_in_app(p_ua);
  if source is not null then medium := 'social'; return; end if;
  source := 'direct'; medium := 'direct';
end $$;

-- Phone, tablet or computer; the system; the browser.
create or replace function public.site_device(p_ua text, out device text, out os text, out browser text)
language sql immutable set search_path = public as $$
  select
    case when p_ua ~* 'ipad|tablet|kindle|silk|playbook' or (p_ua ~* 'android' and p_ua !~* 'mobile') then 'tablet'
         when p_ua ~* 'mobi|iphone|ipod|android|windows phone' then 'phone'
         else 'computer' end,
    case when p_ua ~* 'android' then 'Android'
         when p_ua ~* 'iphone|ipad|ipod' then 'iOS'
         when p_ua ~* 'windows' then 'Windows'
         when p_ua ~* 'CrOS' then 'ChromeOS'
         when p_ua ~* 'macintosh|mac os x' then 'macOS'
         when p_ua ~* 'linux' then 'Linux'
         else 'Other' end,
    case when p_ua ~* 'FBAN|FBAV|FB_IAB|\[FB' then 'Facebook app'
         when p_ua ~* 'instagram' then 'Instagram app'
         when p_ua ~* 'musical_ly|tiktok|bytedance' then 'TikTok app'
         when p_ua ~* 'Edg[A-Z]*/' then 'Edge'
         when p_ua ~* 'OPR/|Opera|OPiOS' then 'Opera'
         when p_ua ~* 'SamsungBrowser' then 'Samsung Internet'
         when p_ua ~* 'UCBrowser' then 'UC Browser'
         when p_ua ~* 'MiuiBrowser|XiaoMi' then 'Mi Browser'
         when p_ua ~* 'Firefox|FxiOS' then 'Firefox'
         when p_ua ~* 'CriOS|Chrome' then 'Chrome'
         when p_ua ~* 'Safari' then 'Safari'
         else 'Other' end
$$;

-- Crawlers, link previews, test robots and scripts.
create or replace function public.site_is_bot(p_ua text)
returns boolean language sql immutable set search_path = public as $$
  select coalesce(p_ua, '') = ''
      or p_ua ~* 'bot|crawl|spider|slurp|preview|headless|lighthouse|pagespeed|gtmetrix|python|curl|wget|httpclient|okhttp|java/|go-http|axios|node-fetch|facebookexternalhit|facebookcatalog|whatsapp/|phantom|selenium|puppeteer|playwright|monitor|uptime|scan'
$$;

-- ------------------------------------------------------------- tracking
-- One event from the website. Never fails the page: anything that doesn't
-- look right is dropped quietly.
--   {k:"view",  v, u, p: path (+ ?query on the first page), r?: referrer, l?: language, h?: site host, c?: country guess}
--   {k:"click", v, u, p, b: button id, t: download | apk | play}
--   {k:"leave", v, u, s: seconds since the visit started}
create or replace function public.site_track(p jsonb)
returns void language plpgsql security definer set search_path = public as $$
declare
  hdr jsonb := coalesce(nullif(current_setting('request.headers', true), '')::jsonb, '{}');
  ua text := left(coalesce(hdr->>'user-agent', ''), 400);
  k text := p->>'k';
  vid text := p->>'v';
  uid text := p->>'u';
  path text := left(coalesce(p->>'p', '/'), 400);
  clean_path text;
  btn text := nullif(left(regexp_replace(coalesce(p->>'b', ''), '[^a-z0-9_]', '', 'g'), 40), '');
  tgt text := case when p->>'t' in ('download', 'apk', 'play') then p->>'t' end;
  secs integer := case when p->>'s' ~ '^[0-9]{1,6}$' then least((p->>'s')::integer, 6 * 3600) end;
  geo text := upper(coalesce(hdr->>'cf-ipcountry', hdr->>'x-vercel-ip-country', ''));
  v site_visits;
  src record;
  dev record;
begin
  if jsonb_typeof(p) <> 'object' or k not in ('view', 'click', 'leave')
     or vid !~ '^v_[a-z0-9]{8,40}$' or uid !~ '^u_[a-z0-9]{8,40}$' or site_is_bot(ua) then
    return;
  end if;
  if left(path, 1) <> '/' then path := '/' || path; end if;
  clean_path := regexp_replace(split_part(split_part(path, '#', 1), '?', 1), '/index\.html$', '/');

  select * into v from site_visits where id = vid;
  if found and v.visitor_id <> uid then return; end if;

  if k = 'leave' then
    if found and secs is not null then
      update site_visits set seconds = greatest(seconds, secs), last_at = greatest(last_at, now() - interval '1 second')
       where id = vid;
    end if;
    return;
  end if;

  if not found then
    -- A busy visitor id (a script) starts at most 40 visits a day.
    if (select count(*) from site_visits where visitor_id = uid and started_at > now() - interval '1 day') >= 40 then return; end if;
    select * into src from site_source(path, p->>'r', ua, p->>'h');
    select * into dev from site_device(ua);
    insert into site_visits (id, visitor_id, landing_path, referrer_host, source, medium, campaign,
                             country, region, city, device, os, browser, lang, pages)
    values (vid, uid, clean_path, src.referrer_host, src.source, src.medium, src.campaign,
            case when geo ~ '^[A-Z]{2}$' and geo not in ('XX', 'T1') then geo
                 when p->>'c' ~ '^[A-Z]{2}$' then p->>'c' end,
            nullif(left(coalesce(hdr->>'cf-region', hdr->>'x-vercel-ip-country-region', ''), 60), ''),
            nullif(left(coalesce(hdr->>'cf-ipcity', hdr->>'x-vercel-ip-city', ''), 60), ''),
            dev.device, dev.os, dev.browser,
            nullif(lower(substring(coalesce(p->>'l', '') from '^([A-Za-z]{2,3})')), ''),
            case when k = 'view' then 1 else 0 end)
    on conflict (id) do nothing;
    if k = 'view' then
      insert into site_events (visit_id, kind, path) values (vid, 'view', clean_path);
      return;
    end if;
  elsif (v.pages + v.clicks) >= 300 then
    return;
  elsif k = 'view' then
    update site_visits set pages = pages + 1, last_at = now(),
           seconds = greatest(seconds, least(extract(epoch from now() - started_at)::integer, 6 * 3600))
     where id = vid;
    insert into site_events (visit_id, kind, path) values (vid, 'view', clean_path);
    return;
  end if;

  -- k = 'click'
  if btn is null or tgt is null then return; end if;
  update site_visits set clicks = clicks + 1, last_button = btn, last_at = now(),
         downloads = downloads + case when tgt in ('apk', 'play') then 1 else 0 end,
         seconds = greatest(seconds, least(extract(epoch from now() - started_at)::integer, 6 * 3600))
   where id = vid;
  insert into site_events (visit_id, kind, path, button, target) values (vid, 'click', clean_path, btn, tgt);
end $$;
revoke all on function public.site_track(jsonb) from public;
grant execute on function public.site_track(jsonb) to anon, authenticated;
revoke all on function public.site_source(text, text, text, text) from public, anon, authenticated;
revoke all on function public.site_device(text) from public, anon, authenticated;

-- ---------------------------------------------------------------- report
-- Everything on admin → Marketing site for the last p_days × 24 hours,
-- against the same time before.
create or replace function public.admin_site_report(p_days integer default 7)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  d integer := greatest(1, least(coalesce(p_days, 7), 365));
  t1 timestamptz := now();
  t0 timestamptz := now() - make_interval(days => d);
  p0 timestamptz := now() - make_interval(days => 2 * d);
  fresh timestamptz := now() - interval '5 minutes';
  res jsonb;
begin
  if not is_platform_admin() then raise exception 'Not allowed' using errcode = '42501'; end if;

  with w as (
    select v.*, (v.pages > 1 or v.seconds >= 10 or v.clicks > 0) as engaged,
           (v.clicks > 0) as clicked, (v.downloads > 0) as downloaded
      from site_visits v where v.started_at >= t0 and v.started_at < t1
  ), pw as (
    select v.*, (v.pages > 1 or v.seconds >= 10 or v.clicks > 0) as engaged,
           (v.clicks > 0) as clicked, (v.downloads > 0) as downloaded
      from site_visits v where v.started_at >= p0 and v.started_at < t0
  ), days as (
    select to_char(g::date, 'YYYY-MM-DD') as day
      from generate_series((t0 at time zone 'Asia/Karachi')::date, (t1 at time zone 'Asia/Karachi')::date, interval '1 day') g
  )
  select jsonb_build_object(
    'days', d,
    'generatedAt', t1,
    'totals', (select jsonb_build_object(
        'visitors', count(distinct visitor_id), 'visits', count(*), 'pageViews', coalesce(sum(pages), 0),
        'engagedVisits', count(*) filter (where engaged), 'clickedVisits', count(*) filter (where clicked),
        'clicks', coalesce(sum(clicks), 0), 'downloadedVisits', count(*) filter (where downloaded),
        'downloads', coalesce(sum(downloads), 0),
        'medianSeconds', coalesce(round(percentile_cont(0.5) within group (order by seconds) filter (where seconds > 0)), 0),
        'newClubs', (select count(*) from clubs c where c.created_at >= t0 and c.created_at < t1)) from w),
    'previous', (select jsonb_build_object(
        'visitors', count(distinct visitor_id), 'visits', count(*), 'pageViews', coalesce(sum(pages), 0),
        'engagedVisits', count(*) filter (where engaged), 'clickedVisits', count(*) filter (where clicked),
        'clicks', coalesce(sum(clicks), 0), 'downloadedVisits', count(*) filter (where downloaded),
        'downloads', coalesce(sum(downloads), 0),
        'medianSeconds', coalesce(round(percentile_cont(0.5) within group (order by seconds) filter (where seconds > 0)), 0),
        'newClubs', (select count(*) from clubs c where c.created_at >= p0 and c.created_at < t0)) from pw),
    'daily', (select coalesce(jsonb_agg(jsonb_build_object('day', days.day,
                'visitors', coalesce(x.visitors, 0), 'visits', coalesce(x.visits, 0),
                'clicked', coalesce(x.clicked, 0), 'downloaded', coalesce(x.downloaded, 0)) order by days.day), '[]')
              from days left join (
                select to_char((started_at at time zone 'Asia/Karachi')::date, 'YYYY-MM-DD') as day,
                       count(distinct visitor_id) visitors, count(*) visits,
                       count(*) filter (where clicked) clicked, count(*) filter (where downloaded) downloaded
                  from w group by 1) x on x.day = days.day),
    'sources', (select coalesce(jsonb_agg(to_jsonb(x) order by x.visits desc), '[]') from (
                  select source, medium, count(distinct visitor_id) visitors, count(*) visits,
                         count(*) filter (where clicked) clicked, count(*) filter (where downloaded) downloaded
                    from w group by 1, 2 order by 4 desc limit 200) x),
    'campaigns', (select coalesce(jsonb_agg(to_jsonb(x) order by x.visits desc), '[]') from (
                  select campaign, source, medium, count(distinct visitor_id) visitors, count(*) visits,
                         count(*) filter (where clicked) clicked, count(*) filter (where downloaded) downloaded
                    from w where campaign is not null group by 1, 2, 3 order by 5 desc limit 200) x),
    'pages', (select coalesce(jsonb_agg(to_jsonb(x) order by x.visits desc), '[]') from (
                  select landing_path as path, count(*) visits, count(*) filter (where clicked) clicked,
                         count(*) filter (where downloaded) downloaded
                    from w group by 1 order by 2 desc limit 300) x),
    'buttons', (select coalesce(jsonb_agg(to_jsonb(x) order by x.clicks desc), '[]') from (
                  select e.button, (array_agg(e.target order by e.at desc))[1] as target, count(*) clicks,
                         (select count(*) from w where w.last_button = e.button and w.downloaded) downloaded
                    from site_events e
                   where e.kind = 'click' and e.button is not null and e.at >= t0 and e.at < t1
                   group by 1 order by 3 desc limit 200) x),
    'countries', (select coalesce(jsonb_agg(jsonb_build_object('country', c.country, 'visitors', c.visitors,
                    'regions', coalesce((select jsonb_agg(jsonb_build_object('name', r.region, 'visitors', r.n) order by r.n desc)
                                           from (select region, count(distinct visitor_id) n from w
                                                  where coalesce(w.country, 'Unknown') = c.country and region is not null
                                                  group by 1 order by 2 desc limit 20) r), '[]'))
                    order by c.visitors desc), '[]')
                  from (select coalesce(country, 'Unknown') country, count(distinct visitor_id) visitors
                          from w group by 1 order by 2 desc limit 250) c),
    'cities', (select coalesce(jsonb_agg(to_jsonb(x) order by x.visitors desc), '[]') from (
                  select city, country, count(distinct visitor_id) visitors from w where city is not null
                   group by 1, 2 order by 3 desc limit 200) x),
    'devices', jsonb_build_object(
        'device', (select coalesce(jsonb_agg(jsonb_build_object('name', name, 'visitors', n) order by n desc), '[]')
                     from (select device name, count(distinct visitor_id) n from w group by 1) x),
        'os', (select coalesce(jsonb_agg(jsonb_build_object('name', name, 'visitors', n) order by n desc), '[]')
                 from (select os name, count(distinct visitor_id) n from w group by 1 order by 2 desc limit 8) x),
        'browser', (select coalesce(jsonb_agg(jsonb_build_object('name', name, 'visitors', n) order by n desc), '[]')
                      from (select browser name, count(distinct visitor_id) n from w group by 1 order by 2 desc limit 8) x),
        'lang', (select coalesce(jsonb_agg(jsonb_build_object('name', name, 'visitors', n) order by n desc), '[]')
                   from (select coalesce(lang, '?') name, count(distinct visitor_id) n from w group by 1 order by 2 desc limit 8) x),
        'site', (select coalesce(jsonb_agg(jsonb_build_object('name', name, 'visitors', n) order by n desc), '[]')
                   from (select case when landing_path like '/ur/%' then 'ur' else 'en' end name, count(distinct visitor_id) n
                           from w group by 1) x)),
    'live', jsonb_build_object(
        'now', (select count(*) from site_visits where last_at >= fresh),
        'recent', (select coalesce(jsonb_agg(jsonb_build_object(
                      'at', x.last_at, 'country', x.country, 'region', x.region, 'city', x.city, 'source', x.source,
                      'path', x.landing_path, 'button', x.last_button,
                      'did', case when x.downloads > 0 then 'downloaded' when x.clicks > 0 then 'clicked'
                                  when x.last_at >= fresh then 'reading' else 'left' end) order by x.last_at desc), '[]')
                     from (select * from site_visits order by last_at desc limit 10) x))
  ) into res;
  return res;
end $$;
revoke all on function public.admin_site_report(integer) from public, anon;
grant execute on function public.admin_site_report(integer) to authenticated;

-- Every visit in the period, newest first, a page at a time.
-- p_did: downloaded | clicked | reading | left (null = everyone).
create or replace function public.admin_site_visits(p_days integer default 7, p_page integer default 1, p_size integer default 20,
  p_did text default null, p_source text default null, p_q text default null)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  d integer := greatest(1, least(coalesce(p_days, 7), 365));
  sz integer := greatest(1, least(coalesce(p_size, 20), 500));
  pg integer := greatest(1, coalesce(p_page, 1));
  fresh timestamptz := now() - interval '5 minutes';
  q text := nullif(lower(trim(coalesce(p_q, ''))), '');
  res jsonb;
begin
  if not is_platform_admin() then raise exception 'Not allowed' using errcode = '42501'; end if;
  with w as (
    select v.*, case when v.downloads > 0 then 'downloaded' when v.clicks > 0 then 'clicked'
                     when v.last_at >= fresh then 'reading' else 'left' end as did
      from site_visits v
     where v.started_at >= now() - make_interval(days => d)
  ), f as (
    select * from w
     where (p_source is null or p_source = '' or source = p_source)
       and (q is null or lower(concat_ws(' ', city, region, country, landing_path, campaign, source)) like '%' || q || '%')
  )
  select jsonb_build_object(
    'page', pg, 'pageSize', sz,
    'total', (select count(*) from f where p_did is null or p_did = '' or did = p_did),
    'counts', (select jsonb_build_object('all', count(*),
                 'downloaded', count(*) filter (where did = 'downloaded'), 'clicked', count(*) filter (where did = 'clicked'),
                 'reading', count(*) filter (where did = 'reading'), 'left', count(*) filter (where did = 'left')) from f),
    'sources', (select coalesce(jsonb_agg(source order by n desc), '[]') from (select source, count(*) n from w group by 1) s),
    'items', (select coalesce(jsonb_agg(jsonb_build_object(
                 'at', x.last_at, 'startedAt', x.started_at, 'country', x.country, 'region', x.region, 'city', x.city,
                 'source', x.source, 'medium', x.medium, 'campaign', x.campaign, 'path', x.landing_path,
                 'device', x.device, 'os', x.os, 'browser', x.browser, 'lang', x.lang, 'pages', x.pages,
                 'seconds', x.seconds, 'did', x.did, 'button', x.last_button) order by x.last_at desc), '[]')
                from (select * from f where p_did is null or p_did = '' or did = p_did
                       order by last_at desc offset (pg - 1) * sz limit sz) x)
  ) into res;
  return res;
end $$;
revoke all on function public.admin_site_visits(integer, integer, integer, text, text, text) from public, anon;
grant execute on function public.admin_site_visits(integer, integer, integer, text, text, text) to authenticated;
