-- Tests for the marketing site analytics (20270102000000_site_analytics.sql):
-- what the website sends, how a visit is counted and classified, what is
-- dropped, and what admin → Marketing site reads. Local copy only.
\set ON_ERROR_STOP 1
set client_min_messages = notice;

select not exists (select 1 from pg_namespace where nspname = 't') as need_seed \gset
\if :need_seed
\ir seed.sql
\endif

-- A browser on an Android phone in Lahore, as PostgREST passes it on.
create function t.browser(ua text, country text default 'PK', city text default 'Lahore') returns void language sql as $$
  select set_config('request.headers', json_build_object('user-agent', ua, 'cf-ipcountry', country, 'cf-ipcity', city, 'cf-region', 'Punjab')::text, false)
$$;
grant execute on function t.browser(text, text, text) to public;

-- ================================================ where a visit came from
select t.ok((select source || '/' || medium from site_source('/?utm_source=wa&utm_campaign=Eid%20Cup', null, '', 'cricket.fawadiqbal.dev')) = 'whatsapp/social',
            'utm_source=wa is WhatsApp, social');
select t.ok((select campaign from site_source('/?utm_source=wa&utm_campaign=Eid+Cup', null, '', '')) = 'eid-cup', 'the campaign is cleaned');
select t.ok((select source || '/' || medium from site_source('/', 'https://www.google.com.pk/', '', '')) = 'google/search', 'Google search');
select t.ok((select source || '/' || medium from site_source('/', 'https://m.facebook.com/', '', '')) = 'facebook/social', 'Facebook');
select t.ok((select source || '/' || medium from site_source('/', 'https://chatgpt.com/', '', '')) = 'chatgpt/ai', 'ChatGPT is AI chat');
select t.ok((select source || '/' || medium from site_source('/?gclid=abc', null, '', '')) = 'google/paid', 'a Google ad click');
select t.ok((select source || '/' || medium from site_source('/', 'https://cricketclubs.pk/list', '', '')) = 'cricketclubs.pk/referral', 'another site');
select t.ok((select source from site_source('/pricing/', 'https://cricket.fawadiqbal.dev/', '', 'cricket.fawadiqbal.dev')) = 'direct',
            'the site itself is not a source');
select t.ok((select source from site_source('/', null, 'Mozilla/5.0 (Linux; Android 14) [FBAN/FB4A;FBAV/450.0]', '')) = 'facebook',
            'Facebook in-app browser without a referrer');
select t.ok((select source || '/' || medium from site_source('/', null, 'Mozilla/5.0', '')) = 'direct/direct', 'typed or bookmarked');

-- ================================================================ devices
select t.ok((select device || '/' || os || '/' || browser from site_device('Mozilla/5.0 (Linux; Android 14; SM-A145F) AppleWebKit/537.36 Chrome/131.0 Mobile Safari/537.36'))
            = 'phone/Android/Chrome', 'an Android phone on Chrome');
select t.ok((select device || '/' || os || '/' || browser from site_device('Mozilla/5.0 (iPhone; CPU iPhone OS 18_1 like Mac OS X) AppleWebKit/605.1.15 Version/18.1 Mobile/15E148 Safari/604.1'))
            = 'phone/iOS/Safari', 'an iPhone on Safari');
select t.ok((select device || '/' || os || '/' || browser from site_device('Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/131.0 Safari/537.36 Edg/131.0'))
            = 'computer/Windows/Edge', 'Edge on Windows');
select t.ok((select device from site_device('Mozilla/5.0 (Linux; Android 13; SM-X200) AppleWebKit/537.36 Chrome/131.0 Safari/537.36')) = 'tablet',
            'Android without "Mobile" is a tablet');
select t.ok(site_is_bot('Mozilla/5.0 (compatible; Googlebot/2.1)') and site_is_bot('WhatsApp/2.23') and site_is_bot('')
            and site_is_bot('Mozilla/5.0 HeadlessChrome/131.0') and not site_is_bot('Mozilla/5.0 (iPhone) Safari/604.1'),
            'bots, link previews and headless browsers are spotted');

-- ================================================================ tracking
set role anon;
select t.browser('Mozilla/5.0 (Linux; Android 14; SM-A145F) AppleWebKit/537.36 Chrome/131.0 Mobile Safari/537.36');
select site_track('{"k":"view","v":"v_visit0000001","u":"u_person000001","p":"/?utm_source=whatsapp&utm_campaign=eid-cup","r":"","l":"en-PK","h":"cricket.fawadiqbal.dev"}');
select site_track('{"k":"view","v":"v_visit0000001","u":"u_person000001","p":"/pricing/"}');
select site_track('{"k":"click","v":"v_visit0000001","u":"u_person000001","p":"/pricing/","b":"pricing_free","t":"download"}');
select site_track('{"k":"view","v":"v_visit0000001","u":"u_person000001","p":"/download/"}');
select site_track('{"k":"click","v":"v_visit0000001","u":"u_person000001","p":"/download/","b":"download_auto","t":"apk"}');
select site_track('{"k":"leave","v":"v_visit0000001","u":"u_person000001","s":95}');
-- someone else's visit id: ignored
select site_track('{"k":"view","v":"v_visit0000001","u":"u_intruder0001","p":"/help/"}');
-- an iPhone reading one page
select t.browser('Mozilla/5.0 (iPhone; CPU iPhone OS 18_1 like Mac OS X) AppleWebKit/605.1.15 Version/18.1 Mobile/15E148 Safari/604.1', 'AE', 'Dubai');
select site_track('{"k":"view","v":"v_visit0000002","u":"u_person000002","p":"/ur/","r":"https://www.google.com/","l":"ur"}');
-- dropped: a bot, a bad id, a bad event
select t.browser('Mozilla/5.0 (compatible; Googlebot/2.1; +http://www.google.com/bot.html)');
select site_track('{"k":"view","v":"v_bot000000001","u":"u_bot000000001","p":"/"}');
select t.browser('Mozilla/5.0 (Windows NT 10.0) Chrome/131.0 Safari/537.36');
select site_track('{"k":"view","v":"nope","u":"u_person000003","p":"/"}');
select site_track('{"k":"drop table","v":"v_visit0000003","u":"u_person000003","p":"/"}');
select site_track('"just a string"');
reset role;

select t.ok((select count(*) from site_visits) = 2, 'two visits counted, bots and junk dropped');
select t.ok((select pages || '/' || clicks || '/' || downloads from site_visits where id = 'v_visit0000001') = '3/2/1',
            'visit 1: 3 pages, 2 button presses, 1 download');
select t.ok((select seconds from site_visits where id = 'v_visit0000001') = 95, 'time on site from the leave event');
select t.ok((select source || '/' || medium || '/' || campaign || '/' || landing_path from site_visits where id = 'v_visit0000001')
            = 'whatsapp/social/eid-cup//', 'visit 1 came from the WhatsApp campaign and landed on the home page');
select t.ok((select country || '/' || city || '/' || device || '/' || lang || '/' || last_button from site_visits where id = 'v_visit0000001')
            = 'PK/Lahore/phone/en/download_auto', 'visit 1: Pakistan, Lahore, phone, English, last button');
select t.ok((select source || '/' || country || '/' || os || '/' || lang from site_visits where id = 'v_visit0000002') = 'google/AE/iOS/ur',
            'visit 2: Google, UAE, iPhone, Urdu');
select t.ok((select count(*) from site_events where visit_id = 'v_visit0000001') = 5, 'every view and press is kept');
select t.ok(not exists (select 1 from site_events where path like '%utm%'), 'paths are stored without the query');

set role anon;
select t.fails('select * from site_visits', 'permission denied', 'the website cannot read visits');
select t.fails('select admin_site_report(7)', 'permission denied', 'the website cannot read the report');
reset role;

-- ================================================================ report
set role authenticated;
select t.act('club');
select t.fails('select admin_site_report(7)', 'Not allowed', 'a club owner cannot read the report');
select t.fails('select admin_site_visits()', 'Not allowed', 'a club owner cannot list visits');

select t.act('owner');
select t.ok((admin_site_report(7)->'totals'->>'visits')::int = 2 and (admin_site_report(7)->'totals'->>'visitors')::int = 2, 'report: 2 visits, 2 visitors');
select t.ok((admin_site_report(7)->'totals'->>'engagedVisits')::int = 1, 'report: 1 engaged visit');
select t.ok((admin_site_report(7)->'totals'->>'clickedVisits')::int = 1 and (admin_site_report(7)->'totals'->>'downloadedVisits')::int = 1,
            'report: 1 visit pressed Download, 1 started it');
select t.ok((admin_site_report(7)->'totals'->>'pageViews')::int = 4, 'report: 4 pages read');
select t.ok(jsonb_array_length(admin_site_report(7)->'daily') between 7 and 8, 'report: one row per day');
select t.ok(admin_site_report(7)->'sources'->0->>'source' in ('whatsapp', 'google'), 'report: channels');
select t.ok((admin_site_report(7)->'campaigns'->0->>'campaign') = 'eid-cup', 'report: campaigns');
select t.ok((select count(*) from jsonb_array_elements(admin_site_report(7)->'buttons')) = 2, 'report: both buttons');
select t.ok((select x->'regions'->0->>'name' from jsonb_array_elements(admin_site_report(7)->'countries') x where x->>'country' = 'PK') = 'Punjab',
            'report: countries with regions');
select t.ok((admin_site_report(7)->'live'->>'now')::int = 2, 'report: 2 on the site now');
select t.ok((admin_site_report(7)->'live'->'recent'->0->>'did') in ('downloaded', 'reading'), 'report: what the latest visits did');
select t.ok((admin_site_visits(7, 1, 20, 'downloaded')->>'total')::int = 1, 'visits: filter by what they did');
select t.ok((admin_site_visits(7, 1, 20, null, null, 'dubai')->'items'->0->>'city') = 'Dubai', 'visits: search by city');
select t.ok((admin_site_visits(7, 1, 20)->'counts'->>'all')::int = 2, 'visits: counts per outcome');
reset role;

select 'All site analytics tests passed.';
