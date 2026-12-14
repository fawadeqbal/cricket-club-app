// Shared layout for the marketing pages in web_site/: <head>, header, footer,
// icons, and the plan values the admin panel controls (Plans page).
//
// A page in web_site/ starts with one line of settings, then its <main>:
//   <!--page {"lang":"en","page":"pricing","title":"...","description":"..."}-->
// Inside a page:
//   {{i:name}} or {{i:name:class}}  an icon from ICONS
//   {{ck}} / {{no}}                 included / not included marks
//   {{href:pricing}}                the page in this language, or English until it exists
//   <li>{{ck}}text</li>             a tick list row
//   data-k="pro.price_month_pkr"    a plan number, filled here and refreshed by site.js
//   data-lim="free.max_members"     a limit: data-n="Up to {n} members" data-u="Unlimited members"
//                                   (data-n1 is the wording for exactly 1)
//   data-feat="free.live_stream"    a feature switch shown as a tick or a dash
//   data-show="free.exports"        hidden unless the value is set
//   data-plus="exports"             shown only when Pro has the switch and Free does not
// site.js repeats the last five on load with the live values, so a change in the
// admin panel shows without a rebuild.

import { LANDING, LANDING_BOTH } from './landing_pages.mjs';

export const ICONS = {
  download: ['M12 4v11', 'M7 10l5 5 5-5', 'M5 20h14'],
  check: ['M5 12.5l4.5 4.5L19 7.5'],
  menu: ['M4 7h16', 'M4 12h16', 'M4 17h16'],
  close: ['M6 6l12 12', 'M18 6L6 18'],
  arrow: ['M5 12h14', 'M13 6l6 6-6 6'],
  chev: ['M9 6l6 6-6 6'],
  chevd: ['M6 9l6 6 6-6'],
  plus: ['M12 5v14', 'M5 12h14'],
  activity: ['M3 12h4l3-8 4 16 3-8h4'],
  wallet: ['M19 7V5a1 1 0 0 0-1-1H5a2 2 0 0 0 0 4h15a1 1 0 0 1 1 1v3h-3a2 2 0 0 0 0 4h3a1 1 0 0 0 1-1v-2', 'M3 6v12a2 2 0 0 0 2 2h15a1 1 0 0 0 1-1v-3'],
  trophy: ['M6 9H4.5a2.5 2.5 0 0 1 0-5H6', 'M18 9h1.5a2.5 2.5 0 0 0 0-5H18', 'M4 22h16', 'M10 14.7V17c0 .6-.5 1-1 1.2C7.9 18.8 7 20.2 7 22', 'M14 14.7V17c0 .6.5 1 1 1.2 1.1.6 2 2 2 3.8', 'M18 2H6v7a6 6 0 0 0 12 0z'],
  link: ['M10 13a5 5 0 0 0 7.5.5l3-3a5 5 0 0 0-7-7l-1.7 1.7', 'M14 11a5 5 0 0 0-7.5-.5l-3 3a5 5 0 0 0 7 7l1.7-1.7'],
  video: ['M16 10.5l5.2-3a.5.5 0 0 1 .8.4v8.2a.5.5 0 0 1-.8.4L16 13.5', 'M4 6h10a2 2 0 0 1 2 2v8a2 2 0 0 1-2 2H4a2 2 0 0 1-2-2V8a2 2 0 0 1 2-2z'],
  chart: ['M3 3v18h18', 'M18 17V9', 'M13 17V5', 'M8 17v-3'],
  users: ['M16 21v-2a4 4 0 0 0-4-4H6a4 4 0 0 0-4 4v2', 'M9 3a4 4 0 1 1 0 8 4 4 0 0 1 0-8z', 'M22 21v-2a4 4 0 0 0-3-3.9', 'M16 3.1a4 4 0 0 1 0 7.8'],
  wifi: ['M2 8.5a15 15 0 0 1 20 0', 'M5 12.5a10 10 0 0 1 14 0', 'M8.5 16.4a5 5 0 0 1 7 0', 'M12 20h.01'],
  globe: ['M3 12a9 9 0 1 0 18 0 9 9 0 0 0-18 0', 'M3 12h18', 'M12 3a14 14 0 0 1 0 18', 'M12 3a14 14 0 0 0 0 18'],
  chat: ['M4 20l1.3-4A8 8 0 1 1 8 18.7z'],
  list: ['M8 6h13', 'M8 12h13', 'M8 18h13', 'M3 6h.01', 'M3 12h.01', 'M3 18h.01'],
  undo: ['M9 14L4 9l5-5', 'M4 9h10.5a5.5 5.5 0 0 1 0 11H11'],
  shield: ['M12 22s8-4 8-10V5l-8-3-8 3v7c0 6 8 10 8 10z'],
  file: ['M14 2H6a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V8z', 'M14 2v6h6', 'M8 13h8', 'M8 17h5'],
  bell: ['M6 8a6 6 0 0 1 12 0c0 7 3 9 3 9H3s3-2 3-9', 'M10.3 21a2 2 0 0 0 3.4 0'],
  pin: ['M20 10c0 6-8 12-8 12s-8-6-8-12a8 8 0 0 1 16 0z', 'M12 7a3 3 0 1 1 0 6 3 3 0 0 1 0-6z'],
  search: ['M11 4a7 7 0 1 1 0 14 7 7 0 0 1 0-14z', 'M21 21l-4.3-4.3'],
  mail: ['M4 5h16a2 2 0 0 1 2 2v10a2 2 0 0 1-2 2H4a2 2 0 0 1-2-2V7a2 2 0 0 1 2-2z', 'M22 7l-10 7L2 7'],
  phone: ['M7 2h10a2 2 0 0 1 2 2v16a2 2 0 0 1-2 2H7a2 2 0 0 1-2-2V4a2 2 0 0 1 2-2z', 'M11 18h2'],
  flag: ['M4 22V4', 'M4 15s1-1 4-1 5 2 8 2 4-1 4-1V3s-1 1-4 1-5-2-8-2-4 1-4 1'],
  star: ['M12 2.5l2.9 6 6.6.9-4.8 4.6 1.2 6.5L12 17.4l-5.9 3.1 1.2-6.5-4.8-4.6 6.6-.9z'],
  info: ['M12 3a9 9 0 1 1 0 18 9 9 0 0 1 0-18z', 'M12 11v5', 'M12 7.5h.01'],
  clip: ['M21.4 11.1l-9.2 9.2a6 6 0 0 1-8.5-8.5l9.2-9.2a4 4 0 0 1 5.7 5.7l-9.2 9.2a2 2 0 0 1-2.8-2.8l8.5-8.5'],
  copy: ['M11 9h9a2 2 0 0 1 2 2v9a2 2 0 0 1-2 2h-9a2 2 0 0 1-2-2v-9a2 2 0 0 1 2-2z', 'M5 15H4a2 2 0 0 1-2-2V4a2 2 0 0 1 2-2h9a2 2 0 0 1 2 2v1'],
  send: ['M21 3L10.5 13.5', 'M21 3l-6.5 18-4-7.5L3 9.5z'],
  image: ['M5 3h14a2 2 0 0 1 2 2v14a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2V5a2 2 0 0 1 2-2z', 'M9 7.5a1.5 1.5 0 1 1 0 3 1.5 1.5 0 0 1 0-3z', 'M21 15l-5-5L5 21'],
  back: ['M19 12H5', 'M11 6l-6 6 6 6'],
  lock: ['M5 11h14a2 2 0 0 1 2 2v7a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2v-7a2 2 0 0 1 2-2z', 'M7 11V7a5 5 0 0 1 10 0v4'],
  alert: ['M12 3a9 9 0 1 1 0 18 9 9 0 0 1 0-18z', 'M12 7.5v5', 'M12 16.5h.01'],
};

export function icon(name, cls = '') {
  const paths = (ICONS[name] || []).map((d) => `<path d="${d}"/>`).join('');
  return `<svg class="i${cls ? ' ' + cls : ''}" viewBox="0 0 24 24" aria-hidden="true">${paths}</svg>`;
}

const LOGO = '<svg class="logo" viewBox="0 0 34 34" aria-hidden="true"><rect width="34" height="34" rx="9" fill="#0F5C46"/>'
  + '<rect x="14.6" y="6" width="4.6" height="16.4" rx="2.3" fill="#fff"/><rect x="16.2" y="21" width="1.4" height="6.6" rx=".7" fill="#fff"/>'
  + '<circle cx="22.4" cy="24.2" r="2.9" fill="#F6C453"/></svg>';

export const WORDS = {
  en: {
    how: 'How it works', features: 'Features', pricing: 'Pricing', help: 'Help', download: 'Download', dlLong: 'Download for Android',
    otherLabel: '<span class="ur-t">اردو</span>', otherLang: 'ur', menu: 'Menu', skip: 'Skip to content',
    product: 'Product', helpH: 'Help', legal: 'Legal', install: 'Install guide', contact: 'Contact us',
    privacy: 'Privacy policy', terms: 'Terms of service', del: 'Delete your data', admin: 'Admin sign in', language: 'Language',
    blurb: 'Live cricket scoring, club money and tournaments for cricket clubs in Pakistan. In English and Urdu.',
    copy: '© 2026 CodeCrood. Club Manager is an app by CodeCrood, run by Fawad Iqbal, Totalai, District Buner, Pakistan.',
    unlimited: 'Unlimited', yes: 'Included', no: 'Not included', apps: 'Cricket apps', home: 'Home',
    guides: 'Cricket guides', nrr: 'Net run rate calculator',
  },
  ur: {
    how: 'کیسے کام کرتی ہے', features: 'فیچرز', pricing: 'قیمتیں', help: 'مدد', download: 'ڈاؤن لوڈ', dlLong: 'اینڈرائیڈ کے لیے ڈاؤن لوڈ کریں',
    otherLabel: 'English', otherLang: 'en', menu: 'مینو', skip: 'مواد پر جائیں',
    product: 'ایپ', helpH: 'مدد', legal: 'قانونی', install: 'انسٹال کرنے کا طریقہ', contact: 'ہم سے رابطہ',
    privacy: 'پرائیویسی پالیسی', terms: 'شرائط و ضوابط', del: 'اپنا ڈیٹا ڈیلیٹ کریں', admin: 'ایڈمن سائن اِن', language: 'زبان',
    blurb: 'پاکستان کے کرکٹ کلبوں کے لیے لائیو اسکورنگ، کلب کا حساب اور ٹورنامنٹ۔ اردو اور انگریزی میں۔',
    copy: '<span class="ltr">Club Manager</span>، <span class="ltr">CodeCrood</span> کی ایپ ہے، جسے فواد اقبال ٹوٹالئی، ضلع بونیر، پاکستان سے چلاتے ہیں۔ <span class="ltr">© 2026 CodeCrood</span>',
    unlimited: 'لامحدود', yes: 'شامل', no: 'شامل نہیں', apps: 'کرکٹ ایپس', home: 'ہوم',
    guides: 'کرکٹ گائیڈز', nrr: 'نیٹ رن ریٹ کیلکولیٹر',
  },
};

// Pages that exist in both languages: the header's language link and the
// hreflang tags point at the same page in the other language. The search
// landing pages (landing_pages.mjs) are added from there.
export const BOTH = {
  home: ['', 'ur/'], how: ['how-it-works/', 'ur/how-it-works/'], features: ['features/', 'ur/features/'],
  pricing: ['pricing/', 'ur/pricing/'], help: ['help/', 'ur/help/'],
  invite: ['invite/', 'ur/invite/'], contact: ['contact/', 'ur/contact/'],
  ...LANDING_BOTH,
};
const NAV = ['how', 'features', 'pricing', 'help'];
// The phone menu has room for one more.
const MNAV = [...NAV, 'contact'];

// A link to page k in this language, or the English page while the Urdu one
// is not written yet. have(path) says whether web_site/<path>index.html exists.
const pageHref = (lang, k, have) => {
  const [en, ur] = BOTH[k];
  return lang === 'ur' && have(ur) ? ur : en;
};

function header(lang, page, have) {
  const t = WORDS[lang];
  const p = lang === 'en' ? '' : 'ur/';
  const cur = (k) => (page === k ? ' aria-current="page"' : '');
  const links = NAV.map((k) => [k, pageHref(lang, k, have)]);
  const mlinks = MNAV.map((k) => [k, pageHref(lang, k, have)]);
  const want = BOTH[page] ? BOTH[page][lang === 'en' ? 1 : 0] : null;
  const other = want && have(want) ? want : (lang === 'en' ? 'ur/' : './');
  const otherAttr = `lang="${t.otherLang}" hreflang="${t.otherLang}"`;
  return `<a class="skip" href="#main">${t.skip}</a>
<header class="top" id="top">
<div class="wrap">
<a class="brand" href="${p || './'}">${LOGO}<span class="ltr">Club Manager</span></a>
<nav class="nav" aria-label="${t.menu}">${links.map(([k, h]) => `<a href="${h}"${cur(k)}>${t[k]}</a>`).join('')}</nav>
<div class="top-end">
<a class="lang" href="${other}" ${otherAttr}>${icon('globe')}${t.otherLabel}</a>
<a class="btn btn-primary btn-sm" href="download/" data-b="header">${icon('download', 'i-sm')}${t.download}</a>
<button class="menu-btn" type="button" aria-expanded="false" aria-controls="mnav" aria-label="${t.menu}">${icon('menu', 'i-menu')}${icon('close', 'i-close')}</button>
</div>
</div>
<nav class="mnav" id="mnav" aria-label="${t.menu}">${mlinks.map(([k, h]) => `<a class="item" href="${h}"${cur(k)}>${t[k]}${icon('chev', 'i-dir')}</a>`).join('')}<a class="item" href="${other}" ${otherAttr}>${t.otherLabel}${icon('globe')}</a>
<a class="btn btn-primary btn-lg btn-block" href="download/" data-b="menu">${icon('download')}${t.dlLong}</a></nav>
</header>`;
}

function footer(lang, have) {
  const t = WORDS[lang];
  const p = lang === 'en' ? '' : 'ur/';
  const h = (k) => pageHref(lang, k, have);
  return `<footer class="foot">
<div class="wrap">
<div class="foot-grid">
<div class="foot-brand"><a class="brand" href="${p || './'}">${LOGO}<span class="ltr">Club Manager</span></a><p>${t.blurb}</p></div>
<div><h2 class="foot-h">${t.product}</h2><ul><li><a href="${h('how')}">${t.how}</a></li><li><a href="${h('features')}">${t.features}</a></li><li><a href="${h('pricing')}">${t.pricing}</a></li><li><a href="download/" data-b="footer">${t.download}</a></li></ul></div>
<div><h2 class="foot-h">${t.apps}</h2><ul>${LANDING.map((l) => `<li><a href="${p}${l.slug}/">${l[lang].nav}</a></li>`).join('')}</ul></div>
<div><h2 class="foot-h">${t.helpH}</h2><ul><li><a href="${h('help')}">${t.help}</a></li><li><a href="${h('help')}#install">${t.install}</a></li><li><a href="${h('contact')}">${t.contact}</a></li><li><a href="guides/">${t.guides}</a></li><li><a href="guides/net-run-rate/">${t.nrr}</a></li></ul></div>
<div><h2 class="foot-h">${t.legal}</h2><ul><li><a href="privacy/">${t.privacy}</a></li><li><a href="terms/">${t.terms}</a></li><li><a href="delete-data/">${t.del}</a></li><li><a href="admin/">${t.admin}</a></li></ul></div>
</div>
<div class="foot-bottom"><span>${t.copy}</span><nav class="langs" aria-label="${t.language}"><a href="./" lang="en"${lang === 'en' ? ' aria-current="true"' : ''}>English</a><a href="ur/" lang="ur"${lang === 'ur' ? ' aria-current="true"' : ''}><span class="ur-t">اردو</span></a></nav></div>
</div>
</footer>`;
}

// ---------------------------------------------------------------- structured data
// One schema.org graph per page. The Organization, WebSite and app nodes have
// fixed ids so every page points at the same things. No ratings or reviews:
// add them only once they are real (Google penalises made-up review markup).
const ID = { org: '__SITE__#organization', site: '__SITE__#website', app: '__SITE__#app' };
const APP_FEATURES = {
  en: ['Ball-by-ball cricket scoring with MCC Laws', 'Works offline at the ground', 'Live score links for WhatsApp',
    'Tournaments with fixtures, points table and net run rate', 'Club fees with WhatsApp reminders',
    'Facebook Live with the score on screen', 'Player records and stats', 'English and Urdu'],
  ur: ['ایم سی سی قوانین کے مطابق گیند بہ گیند اسکورنگ', 'گراؤنڈ پر انٹرنیٹ کے بغیر', 'واٹس ایپ کے لیے لائیو اسکور لنک',
    'فکسچر، پوائنٹس ٹیبل اور نیٹ رن ریٹ کے ساتھ ٹورنامنٹ', 'واٹس ایپ یاد دہانی کے ساتھ کلب فیس',
    'اسکرین پر اسکور کے ساتھ فیس بک لائیو', 'کھلاڑیوں کا ریکارڈ', 'اردو اور انگریزی'],
};

// Questions and answers from the page's FAQ blocks:
// <details><summary>Q<span class="pm">…</span></summary><div>A</div></details>
export function faqsIn(body) {
  const ent = { amp: '&', lt: '<', gt: '>', quot: '"', '#39': "'", nbsp: ' ' };
  const text = (h) => h.replace(/<[^>]+>/g, '').replace(/\{\{[^}]+\}\}/g, '').replace(/&(amp|lt|gt|quot|#39|nbsp);/g, (_, e) => ent[e])
    .replace(/\s+/g, ' ').trim();
  const out = [];
  for (const m of body.matchAll(/<details[^>]*>\s*<summary>([\s\S]*?)<\/summary>\s*<div>([\s\S]*?)<\/div>\s*<\/details>/g)) {
    const q = text(m[1].replace(/<span class="pm">[\s\S]*?<\/span>/, ''));
    const a = text(m[2]);
    if (q && a) out.push({ q, a });
  }
  return out;
}

export function structuredData(meta, faqs = []) {
  const { lang, title, description, path = '', page } = meta;
  const t = WORDS[lang];
  const url = `__SITE__${path}`;
  const homePath = lang === 'en' ? '' : 'ur/';
  const nodes = [
    {
      '@type': 'Organization', '@id': ID.org, name: 'CodeCrood', url: '__SITE__',
      logo: { '@type': 'ImageObject', url: '__SITE__img/app-icon.png' },
      founder: { '@type': 'Person', name: 'Fawad Iqbal' },
      address: { '@type': 'PostalAddress', addressLocality: 'Totalai, District Buner', addressRegion: 'Khyber Pakhtunkhwa', addressCountry: 'PK' },
    },
    {
      '@type': 'WebSite', '@id': ID.site, name: 'Club Manager', alternateName: 'Club Manager cricket app',
      url: '__SITE__', inLanguage: ['en', 'ur'], publisher: { '@id': ID.org },
    },
    {
      '@type': 'MobileApplication', '@id': ID.app, name: 'Club Manager',
      alternateName: 'Club Manager: cricket scoring and club app',
      description: WORDS[lang].blurb.replace(/<[^>]+>/g, ''),
      applicationCategory: 'SportsApplication', applicationSubCategory: 'Cricket scoring',
      operatingSystem: 'Android', inLanguage: ['en', 'ur'], countriesSupported: 'PK',
      downloadUrl: '__SITE__download/', installUrl: '__SITE__download/',
      image: '__SITE__img/app-icon.png', screenshot: ['__SITE__img/s-scoring.jpg', '__SITE__img/s-tournament.jpg', '__SITE__img/s-dues.jpg'],
      featureList: APP_FEATURES[lang],
      offers: { '@type': 'Offer', price: '0', priceCurrency: 'PKR', category: 'free' },
      publisher: { '@id': ID.org }, author: { '@id': ID.org },
    },
    {
      '@type': page === 'help' ? ['WebPage', 'FAQPage'] : page === 'contact' ? 'ContactPage' : 'WebPage', '@id': `${url}#webpage`, url, name: title, description,
      inLanguage: lang, isPartOf: { '@id': ID.site }, about: { '@id': ID.app },
      dateModified: meta.updated, primaryImageOfPage: { '@type': 'ImageObject', url: '__SITE__img/og.png' },
      ...(path && path !== homePath ? {
        breadcrumb: {
          '@type': 'BreadcrumbList',
          itemListElement: [
            { '@type': 'ListItem', position: 1, name: t.home, item: `__SITE__${homePath}` },
            { '@type': 'ListItem', position: 2, name: meta.crumb || title.split(' · ')[0], item: url },
          ],
        },
      } : {}),
    },
  ];
  // Guide pages ("article": true in the settings line) are articles too.
  if (meta.article) {
    nodes.push({
      '@type': 'Article', '@id': `${url}#article`, headline: meta.h1 || title.split(' · ')[0], description, inLanguage: lang,
      datePublished: meta.published || meta.updated, dateModified: meta.updated, image: '__SITE__img/og.png',
      author: { '@id': ID.org }, publisher: { '@id': ID.org }, mainEntityOfPage: { '@id': `${url}#webpage` }, about: { '@id': ID.app },
    });
  }
  if (faqs.length) {
    const qa = faqs.map((f) => ({ '@type': 'Question', name: f.q, acceptedAnswer: { '@type': 'Answer', text: f.a } }));
    if (page === 'help') nodes[3].mainEntity = qa;
    else nodes.push({ '@type': 'FAQPage', '@id': `${url}#faq`, url, inLanguage: lang, isPartOf: { '@id': `${url}#webpage` }, mainEntity: qa });
  }
  // Dropping undefined keys, and "<" so the JSON can't close the script tag.
  return JSON.stringify({ '@context': 'https://schema.org', '@graph': nodes }).replace(/</g, '\\u003c');
}

function head(meta, esc, faqs) {
  const { lang, page, title, description, path = '', noindex } = meta;
  const alt = BOTH[page]
    ? [`<link rel="alternate" hreflang="en" href="__SITE__${BOTH[page][0]}">`,
       `<link rel="alternate" hreflang="ur" href="__SITE__${BOTH[page][1]}">`,
       `<link rel="alternate" hreflang="x-default" href="__SITE__${BOTH[page][0]}">`].join('\n')
    : '';
  const locale = lang === 'ur' ? 'ur_PK' : 'en_PK';
  const otherLocale = lang === 'ur' ? 'en_PK' : 'ur_PK';
  const ogTitle = meta.ogTitle || title;
  // English pages only need the four letters of the Urdu language link.
  const urdu = lang === 'ur'
    ? 'https://fonts.googleapis.com/css2?family=Noto+Nastaliq+Urdu:wght@400;600;700&display=swap'
    : 'https://fonts.googleapis.com/css2?family=Noto+Nastaliq+Urdu&text=%D8%A7%D8%B1%D8%AF%D9%88&display=swap';
  return `<!doctype html>
<html lang="${lang}" dir="${lang === 'ur' ? 'rtl' : 'ltr'}">
<head>
<meta charset="utf-8">
<base href="__BASE__">
<meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">
<meta name="theme-color" content="#0F5C46">
<title>${esc(title)}</title>
<meta name="description" content="${esc(description)}">
${meta.keywords ? `<meta name="keywords" content="${esc(meta.keywords)}">\n` : ''}<meta name="robots" content="${noindex ? 'noindex, follow' : 'index, follow, max-image-preview:large, max-snippet:-1, max-video-preview:-1'}">
<meta name="author" content="CodeCrood">
<meta name="application-name" content="Club Manager">
__VERIFY__<meta property="og:type" content="website">
<meta property="og:site_name" content="Club Manager">
<meta property="og:locale" content="${locale}">
${BOTH[page] ? `<meta property="og:locale:alternate" content="${otherLocale}">\n` : ''}<meta property="og:title" content="${esc(ogTitle)}">
<meta property="og:description" content="${esc(description)}">
<meta property="og:url" content="__SITE__${path}">
<meta property="og:image" content="__SITE__img/og.png">
<meta property="og:image:width" content="1200">
<meta property="og:image:height" content="630">
<meta property="og:image:alt" content="${esc(ogTitle)}">
<meta name="twitter:card" content="summary_large_image">
<meta name="twitter:title" content="${esc(ogTitle)}">
<meta name="twitter:description" content="${esc(description)}">
<meta name="twitter:image" content="__SITE__img/og.png">
<link rel="canonical" href="__SITE__${path}">
${alt}
<link rel="icon" type="image/png" href="favicon.png">
<link rel="apple-touch-icon" href="img/app-icon.png">
<link rel="manifest" href="site.webmanifest">
<link rel="preconnect" href="https://fonts.googleapis.com">
<link rel="preconnect" href="https://fonts.gstatic.com" crossorigin>
<link rel="stylesheet" href="https://fonts.googleapis.com/css2?family=Inter:wght@400;500;600;700&display=swap">
<link rel="stylesheet" href="${urdu}">
<link rel="stylesheet" href="site.css?v=__VER__">
${noindex ? '' : `<script type="application/ld+json">${structuredData(meta, faqs)}</script>\n`}</head>
<body>`;
}

const CHECK = `<span class="ck">${icon('check')}</span>`;

// Reads the page's settings line and wraps its body in the shared layout.
export function renderPage(src, esc, have = () => true) {
  const m = /^<!--page (\{.*\})-->\r?\n/.exec(src);
  if (!m) throw new Error('page settings line missing');
  const meta = JSON.parse(m[1]);
  const t = WORDS[meta.lang];
  let body = src.slice(m[0].length);
  body = body.replace(/<li([^>]*)>\{\{ck\}\}([\s\S]*?)<\/li>/g, (_, a, s) => `<li${a}>{{ck}}<span>${s}</span></li>`);
  body = body.replaceAll('{{ck}}', CHECK.replace('</span>', `<span class="sr">${t.yes}</span></span>`));
  body = body.replaceAll('{{no}}', `<span class="dash">—<span class="sr">${t.no}</span></span>`);
  body = body.replace(/\{\{i:([a-z]+)(?::([a-z -]+))?\}\}/g, (_, n, c) => icon(n, c || ''));
  body = body.replace(/\{\{href:([a-z]+)\}\}/g, (_, k) => pageHref(meta.lang, k, have));
  const html = `${head(meta, esc, faqsIn(body))}
${header(meta.lang, meta.page, have)}
${body.trim()}
${footer(meta.lang, have)}
<script>window.SITE_CFG = __CFG__;</script>
<script src="pub/api.js?v=__VER__" defer></script>
<script src="site.js?v=__VER__" defer></script>
</body>
</html>
`;
  return { meta, html };
}

// ---------------------------------------------------------------- plan values
// Free and Pro from the admin panel, plus two numbers worked out from them.
export function planValues(plans) {
  const p = { free: { ...(plans.free || {}) }, pro: { ...(plans.pro || {}) } };
  const m = +p.pro.price_month_pkr || 0, y = +p.pro.price_year_pkr || 0;
  const save = m > 0 && y > 0 && y < m * 12 ? Math.round((1 - y / (m * 12)) * 100) : 0;
  p.calc = { save_pct: save, year_month: y > 0 ? Math.round(y / 12) : 0 };
  return p;
}

const fmt = (v) => (typeof v === 'number' ? v.toLocaleString('en-US') : String(v));
const attr = (tag, name) => { const r = new RegExp(`\\b${name}="([^"]*)"`).exec(tag); return r ? r[1] : null; };

// Fills data-k, data-lim, data-feat, data-show and data-plus with the values at
// build time. site.js does the same in the browser with fresh values.
export function fillPlans(html, plans, lang) {
  const v = planValues(plans);
  const get = (k) => k.split('.').reduce((a, x) => (a == null ? a : a[x]), v);
  const t = WORDS[lang];
  const yes = CHECK.replace('</span>', `<span class="sr">${t.yes}</span></span>`);
  const no = `<span class="dash">—<span class="sr">${t.no}</span></span>`;
  html = html.replace(/(<(\w+)\b[^>]*\bdata-k="([^"]+)"[^>]*>)([^<]*)(<\/\2>)/g, (all, open, tag, k, inner, close) => {
    const val = get(k);
    return val === undefined || val === null || k === 'version' || k === 'apk_size' ? all : open + fmt(val) + close;
  });
  html = html.replace(/(<(\w+)\b[^>]*\bdata-lim="([^"]+)"[^>]*>)([^<]*)(<\/\2>)/g, (all, open, tag, k, inner, close) => {
    const val = get(k);
    const text = val === null || val === undefined
      ? (attr(open, 'data-u') ?? t.unlimited)
      : ((val === 1 && attr(open, 'data-n1')) || attr(open, 'data-n') || '{n}').replace('{n}', fmt(val));
    return open + text + close;
  });
  html = html.replace(/(<(\w+)\b[^>]*\bdata-feat="([^"]+)"[^>]*>)([\s\S]*?)(<\/\2>)/g,
    (all, open, tag, k, inner, close) => open + (get(k) ? yes : no) + close);
  const showTag = (open, show) => open.replace(/\shidden(?=[\s>])/, '').replace(/>$/, show ? '>' : ' hidden>');
  html = html.replace(/<\w+\b[^>]*\bdata-show="([^"]+)"[^>]*>/g, (open, k) => showTag(open, !!get(k)));
  html = html.replace(/<\w+\b[^>]*\bdata-plus="([^"]+)"[^>]*>/g, (open, k) => showTag(open, !!v.pro[k] && !v.free[k]));
  return html;
}
