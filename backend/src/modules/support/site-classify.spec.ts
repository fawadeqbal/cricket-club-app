import {
  siteDevice,
  siteHost,
  siteInApp,
  siteIsBot,
  siteParam,
  siteSource,
} from './site-classify.js';

// Cases from supabase/tests/site_analytics_test.sql, plus a few edges.
describe('site classification (legacy site_* helpers)', () => {
  const src = (url: string, ref: string | null, ua = '', own = '') => {
    const s = siteSource(url, ref, ua, own);
    return `${s.source}/${s.medium}`;
  };

  it('reads utm tags, cleaning the campaign', () => {
    expect(
      src(
        '/?utm_source=wa&utm_campaign=Eid%20Cup',
        null,
        '',
        'cricket.fawadiqbal.dev',
      ),
    ).toBe('whatsapp/social');
    expect(
      siteSource('/?utm_source=wa&utm_campaign=Eid+Cup', null, '', '').campaign,
    ).toBe('eid-cup');
    expect(src('/?utm_source=Google-Ads', null)).toBe('google/search');
    expect(src('/?utm_source=newsletter&utm_medium=Email', null)).toBe(
      'newsletter/email',
    );
    expect(src('/?utm_source=partner', null)).toBe('partner/referral');
    expect(siteParam('/?a=1&utm_source=%F0%9F%8F%8F%20x', 'utm_source')).toBe(
      '-x',
    );
    expect(siteParam('/?utm_source=', 'utm_source')).toBeNull();
  });

  it('knows search engines, social sites, AI chats, ads and other sites', () => {
    expect(src('/', 'https://www.google.com.pk/')).toBe('google/search');
    expect(src('/', 'https://m.facebook.com/')).toBe('facebook/social');
    expect(src('/', 'https://chatgpt.com/')).toBe('chatgpt/ai');
    expect(src('/', 'https://gemini.google.com/app')).toBe('gemini/ai');
    expect(src('/?gclid=abc', null)).toBe('google/paid');
    expect(src('/?x=1&msclkid=abc', null)).toBe('bing/paid');
    expect(src('/', 'https://cricketclubs.pk/list')).toBe(
      'cricketclubs.pk/referral',
    );
    expect(src('/', 'https://mail.google.com/')).toBe('google/search');
    expect(
      siteSource('/', 'https://cricketclubs.pk/', '', '').referrerHost,
    ).toBe('cricketclubs.pk');
  });

  it('never counts the site itself as a source', () => {
    expect(
      src(
        '/pricing/',
        'https://cricket.fawadiqbal.dev/',
        '',
        'cricket.fawadiqbal.dev',
      ),
    ).toBe('direct/direct');
    expect(src('/', 'https://www.example.org/', '', 'example.org')).toBe(
      'direct/direct',
    );
    expect(src('/', 'http://localhost:8080/x')).toBe('direct/direct');
  });

  it('spots in-app browsers without a referrer, else direct', () => {
    expect(
      src('/', null, 'Mozilla/5.0 (Linux; Android 14) [FBAN/FB4A;FBAV/450.0]'),
    ).toBe('facebook/social');
    expect(src('/?fbclid=1', null, 'Mozilla/5.0 Instagram 300.0')).toBe(
      'instagram/social',
    );
    expect(src('/?fbclid=1', null, 'Mozilla/5.0')).toBe('facebook/social');
    expect(src('/', null, 'Mozilla/5.0')).toBe('direct/direct');
    expect(siteInApp('Mozilla/5.0 Twitter for iPhone')).toBe('x');
  });

  it('reads host names', () => {
    expect(siteHost('https://lm.facebook.com/l.php?u=x')).toBe('facebook.com');
    expect(siteHost('android-app://com.google.android.gm/')).toBe(
      'com.google.android.gm',
    );
    expect(siteHost('not a url')).toBeNull();
    expect(siteHost(null)).toBeNull();
  });

  it('tells phones, tablets and computers, systems and browsers apart', () => {
    const d = (ua: string) => {
      const x = siteDevice(ua);
      return `${x.device}/${x.os}/${x.browser}`;
    };
    expect(
      d(
        'Mozilla/5.0 (Linux; Android 14; SM-A145F) AppleWebKit/537.36 Chrome/131.0 Mobile Safari/537.36',
      ),
    ).toBe('phone/Android/Chrome');
    expect(
      d(
        'Mozilla/5.0 (iPhone; CPU iPhone OS 18_1 like Mac OS X) AppleWebKit/605.1.15 Version/18.1 Mobile/15E148 Safari/604.1',
      ),
    ).toBe('phone/iOS/Safari');
    expect(
      d(
        'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/131.0 Safari/537.36 Edg/131.0',
      ),
    ).toBe('computer/Windows/Edge');
    expect(
      siteDevice(
        'Mozilla/5.0 (Linux; Android 13; SM-X200) AppleWebKit/537.36 Chrome/131.0 Safari/537.36',
      ).device,
    ).toBe('tablet');
    expect(d('Mozilla/5.0 (X11; CrOS x86_64) Chrome/131.0')).toBe(
      'computer/ChromeOS/Chrome',
    );
    expect(d('Something else')).toBe('computer/Other/Other');
  });

  it('spots bots, link previews and headless browsers', () => {
    expect(siteIsBot('Mozilla/5.0 (compatible; Googlebot/2.1)')).toBe(true);
    expect(siteIsBot('WhatsApp/2.23')).toBe(true);
    expect(siteIsBot('')).toBe(true);
    expect(siteIsBot(undefined)).toBe(true);
    expect(siteIsBot('Mozilla/5.0 HeadlessChrome/131.0')).toBe(true);
    expect(siteIsBot('Mozilla/5.0 (iPhone) Safari/604.1')).toBe(false);
  });
});
