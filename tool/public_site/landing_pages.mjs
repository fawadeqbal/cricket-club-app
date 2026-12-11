// Search landing pages: one page per thing people type into Google when they
// look for an app like this ("cricket scoring app", "cricket tournament app",
// "کرکٹ اسکورنگ ایپ"...). Each one is written in English and Urdu and built
// into <slug>/ and ur/<slug>/ with the shared layout, FAQ schema, hreflang,
// sitemap entry and a footer link.
//
// Keep every claim true to the app: if a feature or plan changes, change the
// copy here too. Give each page its own angle; near-identical pages with only
// a keyword swapped are treated as spam by Google.
//
// Text may use {{ck}}, {{i:name}} and {{href:key}} like any page in web_site/.
// Download buttons carry data-b="<slug>_hero" / "<slug>_bottom" for the site's
// button counter.

export const UPDATED = '2026-12-12';

export const LANDING = [
  {
    key: 'scoring',
    slug: 'cricket-scoring-app',
    img: ['img/s-scoring.jpg', 'img/s-stats.jpg'],
    en: {
      nav: 'Cricket scoring app',
      title: 'Free Cricket Scoring App for Android · Club Manager',
      description: 'A free digital cricket scorebook: score matches ball by ball on your phone. Proper scorecards, extras, run outs and super overs, works with no signal, and fans follow live on a link. In English and Urdu.',
      keywords: 'cricket scoring app, cricket scorer app, free cricket scoring app, digital cricket scorebook, live cricket score tracker, cricket team scoring app, cricket score app Android, ball by ball scoring, cricket scorecard app Pakistan',
      eyebrow: 'Cricket scoring app',
      h1: 'The free cricket scoring app anyone at the ground can use',
      lede: 'A digital cricket scorebook that replaces the paper one. Tap what happens on big buttons and Club Manager keeps the strike, overs, extras and partnerships, with a proper scorecard at the end. Fans follow every ball on a link.',
      imgAlt: ['Scoring Lions vs Eagles at 136/2, with the batters, this over and the run keypad', 'Player stats built from every scored match'],
      blocks: [
        { h: 'Ball-by-ball scoring that gets the scorecard right', p: 'Hand the phone to whoever is free. The app follows the MCC Laws, so totals, strike and overs are always right, and undo fixes any ball without breaking the card.', ticks: ['Wides, no balls, free hits, byes, leg byes, run outs and penalty runs', 'Playing XI, toss, captain and keeper, with a prompt for the next batter and bowler', 'Super overs, retirements and "last man bats" for tape-ball cricket', 'T20, T10, 50 overs or any number of overs you choose'] },
        { h: 'No signal at the ground? Keep scoring', p: 'Every ball is saved on the phone first. When the signal comes back, the score catches up and the live score tracker link moves on by itself, so the whole team follows along.', ticks: ['Works fully offline', 'Live score link for WhatsApp, no app needed to watch', 'Scorecard as a PDF for the group (Pro)', 'Every run and wicket goes into each player\'s record'] },
      ],
      faqs: [
        ['Is Club Manager a free cricket scoring app?', 'Yes. Scoring, scorecards and live links are free. Small clubs can use the Free plan for good; Pro adds things like Facebook Live, unlimited matches and career stats.'],
        ['Does the scoring app work without internet?', 'Yes. Scoring works with no signal and syncs when the phone is back online.'],
        ['Which cricket rules does it follow?', 'The MCC Laws: wides, no balls, free hits, byes, run outs, retirements and penalty runs. You can also allow "last man bats" for tape-ball matches.'],
        ['Can people watch the score without the app?', 'Yes. Every match has a web link. Share it on WhatsApp and anyone can follow the live score, scorecard and commentary in a browser.'],
        ['Is there an iPhone version?', 'The app is for Android. People on iPhone can still follow live scores and tournaments through the web links.'],
      ],
      related: ['tournament', 'live', 'tapeball'],
    },
    ur: {
      nav: 'کرکٹ اسکورنگ ایپ',
      title: 'مفت کرکٹ اسکورنگ ایپ · Club Manager',
      description: 'اپنے فون پر کرکٹ میچ گیند بہ گیند اسکور کریں، بالکل مفت۔ اصلی اسکور کارڈ، ایکسٹرا، رن آؤٹ اور سپر اوور، سگنل کے بغیر بھی، اور مداح لنک پر لائیو اسکور دیکھیں۔',
      keywords: 'کرکٹ اسکورنگ ایپ, کرکٹ اسکور ایپ, مفت اسکورنگ ایپ, cricket scoring app urdu',
      eyebrow: 'کرکٹ اسکورنگ ایپ',
      h1: 'مفت کرکٹ اسکورنگ ایپ جسے گراؤنڈ پر ہر کوئی چلا سکے',
      lede: 'کاغذ کی اسکور بک چھوڑیں۔ بڑے بٹنوں پر ٹیپ کریں اور ایپ اسٹرائیک، اوورز، ایکسٹرا اور شراکت کا حساب خود رکھتی ہے، اور آخر میں پورا اسکور کارڈ تیار۔ مداح ہر گیند لنک پر دیکھتے ہیں۔',
      imgAlt: ['اسکورنگ اسکرین: لائنز 136/2، بیٹسمین، یہ اوور اور رنز کے بٹن', 'ہر میچ سے بنے کھلاڑیوں کے اعداد و شمار'],
      blocks: [
        { h: 'گیند بہ گیند اسکورنگ، ہمیشہ درست اسکور کارڈ', p: 'جو فارغ ہو اسے فون دے دیں۔ ایپ ایم سی سی کے قوانین پر چلتی ہے، اس لیے ٹوٹل، اسٹرائیک اور اوورز ہمیشہ درست رہتے ہیں، اور غلطی ہو تو کسی بھی گیند کو واپس کر سکتے ہیں۔', ticks: ['وائیڈ، نو بال، فری ہٹ، بائی، لیگ بائی، رن آؤٹ اور پینلٹی رنز', 'پلیئنگ الیون، ٹاس، کپتان اور وکٹ کیپر', 'سپر اوور، ریٹائرمنٹ اور ٹیپ بال کے لیے "آخری کھلاڑی بیٹنگ"', 'ٹی 20، ٹی 10، 50 اوور یا جتنے اوور آپ چاہیں'] },
        { h: 'گراؤنڈ پر سگنل نہیں؟ اسکورنگ جاری رکھیں', p: 'ہر گیند پہلے فون پر محفوظ ہوتی ہے۔ سگنل واپس آتے ہی اسکور اپ ڈیٹ ہو جاتا ہے اور لائیو لنک خود آگے بڑھتا ہے۔', ticks: ['انٹرنیٹ کے بغیر مکمل اسکورنگ', 'واٹس ایپ کے لیے لائیو اسکور لنک، دیکھنے کے لیے ایپ ضروری نہیں', 'گروپ کے لیے اسکور کارڈ کی PDF (پرو)', 'ہر رن اور وکٹ کھلاڑی کے ریکارڈ میں'] },
      ],
      faqs: [
        ['کیا یہ کرکٹ اسکورنگ ایپ مفت ہے؟', 'جی ہاں۔ اسکورنگ، اسکور کارڈ اور لائیو لنک مفت ہیں۔ چھوٹے کلب ہمیشہ مفت پلان پر رہ سکتے ہیں؛ پرو میں فیس بک لائیو، لامحدود میچ اور کیریئر ریکارڈ جیسی چیزیں شامل ہیں۔'],
        ['کیا ایپ انٹرنیٹ کے بغیر چلتی ہے؟', 'جی ہاں۔ سگنل کے بغیر اسکورنگ ہوتی رہتی ہے اور انٹرنیٹ آتے ہی سب اپ ڈیٹ ہو جاتا ہے۔'],
        ['ایپ کرکٹ کے کون سے قوانین مانتی ہے؟', 'ایم سی سی کے قوانین: وائیڈ، نو بال، فری ہٹ، بائی، رن آؤٹ، ریٹائرمنٹ اور پینلٹی رنز۔ ٹیپ بال میچوں کے لیے "آخری کھلاڑی بیٹنگ" بھی آن کر سکتے ہیں۔'],
        ['کیا لوگ ایپ کے بغیر اسکور دیکھ سکتے ہیں؟', 'جی ہاں۔ ہر میچ کا ایک ویب لنک ہوتا ہے۔ واٹس ایپ پر بھیجیں اور کوئی بھی براؤزر میں لائیو اسکور، اسکور کارڈ اور کمنٹری دیکھ سکتا ہے۔'],
      ],
      related: ['tournament', 'live', 'urdu'],
    },
  },
  {
    key: 'club',
    slug: 'cricket-club-management-app',
    img: ['img/s-dues.jpg', 'img/s-member.jpg'],
    en: {
      nav: 'Cricket club management app',
      title: 'Cricket Club Management App · Fees, Members, Matches',
      description: 'Run your cricket club from one app: members and roles, monthly fees with WhatsApp reminders, club money, availability for the next match, scoring and player records. Free for small clubs in Pakistan.',
      keywords: 'cricket club management app, cricket club app, club fee collection app, cricket team management app, cricket club software Pakistan',
      eyebrow: 'Cricket club app',
      h1: 'The cricket club app for captains, treasurers and scorers',
      lede: 'Members, fees, matches and records in one place instead of a notebook, a scorebook and a busy WhatsApp group. Built for clubs in Pakistan, in English and Urdu.',
      imgAlt: ['Dues screen: money collected this month and members who still owe', 'A member\'s page with their dues and match record'],
      blocks: [
        { h: 'Fees without the awkward chase', p: 'Set a monthly, weekly or admission fee for each member. See who paid and who owes, and send everyone who owes a polite WhatsApp reminder in one tap.', ticks: ['Payments by cash, JazzCash, Easypaisa or bank, recorded in seconds', 'Cash in hand, donations and match expenses', 'Nothing is ever deleted: a mistake is cancelled with a reason', 'Season statements as PDF and Excel (Pro)'] },
        { h: 'Members, roles and who is playing', p: 'Share one invite code in the WhatsApp group and members join by themselves. Players tap I\'m in for the next match, so the captain knows the XI before Saturday.', ticks: ['Owner, admin, treasurer, scorer and member roles', 'Availability for every match, with the weather at start time', 'Squads saved once, pick the XI in seconds', 'Money stays private: never shown on public pages'] },
      ],
      faqs: [
        ['What does a cricket club management app do?', 'It keeps your members, fees, matches and player records in one app, so the captain, treasurer and scorer don\'t need notebooks and spreadsheets.'],
        ['How do members join our club?', 'Share your club\'s invite code in the WhatsApp group. Members install the app, enter the code and see their own dues.'],
        ['Can members pay fees by JazzCash or Easypaisa?', 'Members pay the club the way they always do, and the treasurer records it as cash, JazzCash, Easypaisa or bank in a few taps.'],
        ['Who can see the club\'s money?', 'Only the club\'s own members, by role. Money is never shown on public match or tournament pages.'],
      ],
      related: ['scoring', 'tournament', 'urdu'],
    },
    ur: {
      nav: 'کرکٹ کلب مینجمنٹ ایپ',
      title: 'کرکٹ کلب مینجمنٹ ایپ · فیس، ممبران، میچ',
      description: 'اپنا کرکٹ کلب ایک ایپ سے چلائیں: ممبران اور ذمہ داریاں، ماہانہ فیس اور واٹس ایپ یاد دہانی، کلب کا حساب، اگلے میچ کی دستیابی، اسکورنگ اور کھلاڑیوں کا ریکارڈ۔',
      keywords: 'کرکٹ کلب ایپ, کلب فیس ایپ, کرکٹ ٹیم مینجمنٹ ایپ, cricket club app urdu',
      eyebrow: 'کرکٹ کلب ایپ',
      h1: 'کپتان، خزانچی اور اسکورر کے لیے کرکٹ کلب ایپ',
      lede: 'ممبران، فیس، میچ اور ریکارڈ ایک جگہ، کاپی، اسکور بک اور مصروف واٹس ایپ گروپ کے بجائے۔ پاکستان کے کلبوں کے لیے، اردو اور انگریزی میں۔',
      imgAlt: ['واجبات کی اسکرین: اس مہینے جمع رقم اور باقی ممبران', 'ممبر کا صفحہ، واجبات اور میچ ریکارڈ'],
      blocks: [
        { h: 'فیس، بغیر بار بار تقاضے کے', p: 'ہر ممبر کے لیے ماہانہ، ہفتہ وار یا داخلہ فیس رکھیں۔ دیکھیں کس نے دی اور کس کی باقی ہے، اور ایک ٹیپ میں سب کو واٹس ایپ پر نرم یاد دہانی بھیجیں۔', ticks: ['نقد، جاز کیش، ایزی پیسہ یا بینک، سیکنڈوں میں درج', 'ہاتھ میں رقم، چندہ اور میچ کے اخراجات', 'کچھ ڈیلیٹ نہیں ہوتا: غلطی وجہ کے ساتھ منسوخ ہوتی ہے', 'سیزن کے گوشوارے PDF اور Excel میں (پرو)'] },
        { h: 'ممبران، ذمہ داریاں اور کون کھیل رہا ہے', p: 'واٹس ایپ گروپ میں ایک انوائٹ کوڈ بھیجیں اور ممبران خود شامل ہو جائیں۔ کھلاڑی اگلے میچ کے لیے "میں آ رہا ہوں" دباتے ہیں، تو کپتان کو ہفتے سے پہلے ٹیم معلوم ہوتی ہے۔', ticks: ['مالک، ایڈمن، خزانچی، اسکورر اور ممبر', 'ہر میچ کی دستیابی، شروع کے وقت کا موسم', 'اسکواڈ ایک بار محفوظ، الیون سیکنڈوں میں', 'حساب پرائیویٹ: پبلک صفحات پر کبھی نہیں'] },
      ],
      faqs: [
        ['ممبران کلب میں کیسے شامل ہوتے ہیں؟', 'کلب کا انوائٹ کوڈ واٹس ایپ گروپ میں بھیجیں۔ ممبران ایپ انسٹال کر کے کوڈ ڈالتے ہیں اور اپنے واجبات دیکھتے ہیں۔'],
        ['کیا فیس جاز کیش یا ایزی پیسہ سے آ سکتی ہے؟', 'ممبران کلب کو جیسے پہلے دیتے تھے ویسے ہی دیں، اور خزانچی اسے نقد، جاز کیش، ایزی پیسہ یا بینک کے طور پر چند ٹیپ میں درج کرتا ہے۔'],
        ['کلب کا حساب کون دیکھ سکتا ہے؟', 'صرف کلب کے اپنے ممبران، اپنی ذمہ داری کے مطابق۔ حساب کبھی پبلک میچ یا ٹورنامنٹ صفحات پر نہیں دکھتا۔'],
      ],
      related: ['scoring', 'tournament', 'urdu'],
    },
  },
  {
    key: 'tournament',
    slug: 'cricket-tournament-app',
    img: ['img/s-tournament.jpg', 'img/s-stats.jpg'],
    en: {
      nav: 'Cricket tournament app',
      title: 'Cricket Tournament App · Fixtures, Points Table, NRR',
      description: 'Organise a cricket tournament from your phone. Fixtures made for you, results straight from the scorer, a points table with net run rate, groups and knockouts, and a live tournament page for fans.',
      keywords: 'cricket tournament app, cricket tournament organizer, cricket fixtures maker, points table with net run rate, cricket tournament management app Pakistan',
      eyebrow: 'Cricket tournament app',
      h1: 'Run a cricket tournament from your phone',
      lede: 'Type in the team names and pick a format. Club Manager makes the fixtures, takes each result straight from the scorer and keeps the points table and net run rate up to date by itself.',
      imgAlt: ['Creating a tournament: teams, groups and who goes through', 'A player\'s stats page, built from tournament and club matches'],
      blocks: [
        { h: 'Fixtures, points table and NRR without Excel at midnight', p: 'No more fixture lists on paper. The app plans every match, warns you when two matches share a ground, and works out points and net run rate after every game.', ticks: ['League fixtures made for you', 'Points table with net run rate, updated after every match', 'Groups, semi-finals and a final (Pro)', 'Player of the tournament, most runs and most wickets'] },
        { h: 'A live tournament page for every team\'s fans', p: 'Every tournament gets its own link with fixtures, live scores, the points table and the leaders. Share it once in each team\'s WhatsApp group.', ticks: ['Live scores of the matches being played', 'Fixtures and results for every team', 'Works on any phone, no app needed', 'The score shows in the WhatsApp preview'] },
      ],
      faqs: [
        ['How do I make cricket tournament fixtures?', 'Create a tournament, type in the team names and choose a format. The app makes all the fixtures for you and warns you if two matches share a ground.'],
        ['Does the points table calculate net run rate?', 'Yes. Points and net run rate update by themselves after every match, using the scorecards from the scorer.'],
        ['Can I run groups and knockouts?', 'Yes. Groups, semi-finals and a final are part of Pro. League tournaments work on Free too.'],
        ['How do fans follow the tournament?', 'Share the tournament link. Anyone can see fixtures, live scores, the points table and leaders in a browser.'],
      ],
      related: ['scoring', 'live', 'club'],
    },
    ur: {
      nav: 'کرکٹ ٹورنامنٹ ایپ',
      title: 'کرکٹ ٹورنامنٹ ایپ · فکسچر، پوائنٹس ٹیبل، نیٹ رن ریٹ',
      description: 'اپنے فون سے کرکٹ ٹورنامنٹ چلائیں۔ فکسچر خود بنتے ہیں، نتیجہ سیدھا اسکورر سے، نیٹ رن ریٹ کے ساتھ پوائنٹس ٹیبل، گروپ اور ناک آؤٹ، اور مداحوں کے لیے لائیو ٹورنامنٹ صفحہ۔',
      keywords: 'کرکٹ ٹورنامنٹ ایپ, پوائنٹس ٹیبل, نیٹ رن ریٹ, فکسچر, cricket tournament app urdu',
      eyebrow: 'کرکٹ ٹورنامنٹ ایپ',
      h1: 'اپنے فون سے کرکٹ ٹورنامنٹ چلائیں',
      lede: 'ٹیموں کے نام لکھیں اور فارمیٹ چنیں۔ ایپ فکسچر بناتی ہے، ہر نتیجہ سیدھا اسکورر سے لیتی ہے اور پوائنٹس ٹیبل اور نیٹ رن ریٹ خود اپ ڈیٹ رکھتی ہے۔',
      imgAlt: ['ٹورنامنٹ اسکرین: فکسچر اور پوائنٹس ٹیبل', 'کھلاڑی کے اعداد و شمار، ٹورنامنٹ اور کلب میچوں سے'],
      blocks: [
        { h: 'فکسچر، پوائنٹس ٹیبل اور نیٹ رن ریٹ، آدھی رات کو Excel کے بغیر', p: 'کاغذ پر فکسچر کی ضرورت نہیں۔ ایپ ہر میچ پلان کرتی ہے، ایک ہی گراؤنڈ پر دو میچ ہوں تو بتاتی ہے، اور ہر میچ کے بعد پوائنٹس اور نیٹ رن ریٹ نکالتی ہے۔', ticks: ['لیگ کے فکسچر خود تیار', 'نیٹ رن ریٹ کے ساتھ پوائنٹس ٹیبل', 'گروپ، سیمی فائنل اور فائنل (پرو)', 'ٹورنامنٹ کا بہترین کھلاڑی، زیادہ رنز اور وکٹیں'] },
        { h: 'ہر ٹیم کے مداحوں کے لیے لائیو ٹورنامنٹ صفحہ', p: 'ہر ٹورنامنٹ کا اپنا لنک ہوتا ہے جس میں فکسچر، لائیو اسکور، پوائنٹس ٹیبل اور ٹاپ کھلاڑی ہوتے ہیں۔ ہر ٹیم کے واٹس ایپ گروپ میں ایک بار بھیج دیں۔', ticks: ['جاری میچوں کا لائیو اسکور', 'ہر ٹیم کے فکسچر اور نتائج', 'کسی بھی فون پر، ایپ کے بغیر', 'واٹس ایپ پری ویو میں اسکور'] },
      ],
      faqs: [
        ['کرکٹ ٹورنامنٹ کے فکسچر کیسے بنائیں؟', 'ٹورنامنٹ بنائیں، ٹیموں کے نام لکھیں اور فارمیٹ چنیں۔ ایپ سارے فکسچر خود بناتی ہے اور ایک گراؤنڈ پر دو میچ ہوں تو بتاتی ہے۔'],
        ['کیا پوائنٹس ٹیبل نیٹ رن ریٹ نکالتا ہے؟', 'جی ہاں۔ ہر میچ کے بعد پوائنٹس اور نیٹ رن ریٹ خود اپ ڈیٹ ہوتے ہیں۔'],
        ['کیا گروپ اور ناک آؤٹ بن سکتے ہیں؟', 'جی ہاں۔ گروپ، سیمی فائنل اور فائنل پرو میں ہیں۔ لیگ ٹورنامنٹ مفت پلان پر بھی چلتے ہیں۔'],
      ],
      related: ['scoring', 'live', 'club'],
    },
  },
  {
    key: 'live',
    slug: 'cricket-live-streaming-app',
    img: ['img/fb-live.jpg', 'img/s-scoring.jpg'],
    en: {
      nav: 'Live stream cricket with score',
      title: 'Live Stream Cricket on Facebook with the Score on Screen',
      description: 'Go live on Facebook from your phone with a TV-style score strip that updates every ball. Batting and bowling cards, the chase, fan polls and comments on screen. For club and tape-ball cricket in Pakistan.',
      keywords: 'live stream cricket match, cricket live streaming app, facebook live cricket score overlay, live cricket score on video, stream local cricket match',
      eyebrow: 'Cricket live streaming',
      h1: 'Live stream your cricket match with the score on screen',
      lede: 'Point a phone at the pitch and go live on your club\'s Facebook page, profile or group. The score strip updates every ball from the scorer, like a TV broadcast.',
      imgAlt: ['A club match live on Facebook with the score strip at the bottom', 'The scoring screen that drives the live score strip'],
      blocks: [
        { h: 'TV-style graphics, driven by the scorer', p: 'Nobody has to type the score into the stream. Every ball the scorer taps shows on the video at once, and the scorer can show cards between overs.', ticks: ['Score strip that updates every ball', 'Batting and bowling cards, the chase and win chances', 'Fan polls, comments and big moments on screen', 'Film with the scoring phone or a second phone'] },
        { h: 'Fans abroad watch every match', p: 'Family in Dubai or the UK watch the video on Facebook, and anyone can follow the score on the match link even without the video.', ticks: ['Facebook page, profile or group', 'Live score link for people with slow internet', 'Scorecard and commentary on the match page', 'Part of Pro, free to try for 7 days'] },
      ],
      faqs: [
        ['How do I live stream a cricket match with the score?', 'Connect your club\'s Facebook page, profile or group in the app, then tap Go live while scoring. The score strip on the video updates every ball.'],
        ['Do I need a camera or a computer?', 'No. A phone is enough: film with the scoring phone, or use a second phone as the camera.'],
        ['Is live streaming free?', 'Facebook Live is part of Pro. Every Pro feature is free to try for the trial period.'],
        ['Can fans with slow internet follow the match?', 'Yes. The match link shows the live score, scorecard and commentary, and it uses very little data.'],
      ],
      related: ['scoring', 'tournament', 'tapeball'],
    },
    ur: {
      nav: 'اسکور کے ساتھ لائیو اسٹریم',
      title: 'فیس بک پر کرکٹ میچ لائیو، اسکرین پر اسکور کے ساتھ',
      description: 'اپنے فون سے فیس بک پر لائیو جائیں، ٹی وی جیسی اسکور پٹی کے ساتھ جو ہر گیند پر اپ ڈیٹ ہو۔ بیٹنگ اور باؤلنگ کارڈ، ہدف کا تعاقب، مداحوں کے پول اور کمنٹس اسکرین پر۔',
      keywords: 'کرکٹ لائیو اسٹریم, فیس بک لائیو کرکٹ, لائیو اسکور ویڈیو, cricket live stream urdu',
      eyebrow: 'کرکٹ لائیو اسٹریمنگ',
      h1: 'اپنا کرکٹ میچ اسکرین پر اسکور کے ساتھ لائیو دکھائیں',
      lede: 'فون پچ کی طرف کریں اور کلب کے فیس بک پیج، پروفائل یا گروپ پر لائیو جائیں۔ اسکور کی پٹی اسکورر سے ہر گیند پر اپ ڈیٹ ہوتی ہے، بالکل ٹی وی کی طرح۔',
      imgAlt: ['فیس بک پر لائیو کلب میچ، نیچے اسکور کی پٹی', 'اسکورنگ اسکرین جو لائیو اسکور چلاتی ہے'],
      blocks: [
        { h: 'ٹی وی جیسے گرافکس، اسکورر کے ہاتھ میں', p: 'کسی کو اسٹریم میں اسکور لکھنا نہیں پڑتا۔ اسکورر جو گیند ٹیپ کرے وہ فوراً ویڈیو پر دکھتی ہے، اور اوورز کے درمیان کارڈ بھی دکھا سکتا ہے۔', ticks: ['ہر گیند پر اپ ڈیٹ ہونے والی اسکور پٹی', 'بیٹنگ اور باؤلنگ کارڈ، ہدف اور جیت کے امکانات', 'مداحوں کے پول، کمنٹس اور بڑے لمحات اسکرین پر', 'اسکورنگ والے فون یا دوسرے فون سے فلم بنائیں'] },
        { h: 'بیرونِ ملک مداح ہر میچ دیکھیں', p: 'دبئی یا برطانیہ میں گھر والے فیس بک پر ویڈیو دیکھتے ہیں، اور ویڈیو کے بغیر بھی میچ لنک پر اسکور دیکھ سکتے ہیں۔', ticks: ['فیس بک پیج، پروفائل یا گروپ', 'کمزور انٹرنیٹ والوں کے لیے لائیو اسکور لنک', 'میچ صفحے پر اسکور کارڈ اور کمنٹری', 'پرو کا حصہ، 7 دن مفت آزمائیں'] },
      ],
      faqs: [
        ['اسکور کے ساتھ کرکٹ میچ لائیو کیسے کریں؟', 'ایپ میں کلب کا فیس بک پیج، پروفائل یا گروپ جوڑیں، پھر اسکورنگ کے دوران "لائیو جائیں" دبائیں۔ ویڈیو پر اسکور ہر گیند پر بدلتا ہے۔'],
        ['کیا کیمرہ یا کمپیوٹر چاہیے؟', 'نہیں۔ فون کافی ہے: اسکورنگ والے فون سے یا دوسرے فون کو کیمرہ بنا کر۔'],
        ['کیا لائیو اسٹریمنگ مفت ہے؟', 'فیس بک لائیو پرو کا حصہ ہے۔ آزمائشی مدت میں پرو کے سب فیچر مفت آزمائیں۔'],
      ],
      related: ['scoring', 'tournament', 'urdu'],
    },
  },
  {
    key: 'tapeball',
    slug: 'tape-ball-cricket-scoring',
    img: ['img/scoring.jpg', 'img/s-tournament.jpg'],
    en: {
      nav: 'Tape ball cricket scoring',
      title: 'Tape Ball Cricket Scoring App · Last Man Bats, Short Overs',
      description: 'Score tape-ball and street cricket properly: short matches, last man bats, super overs and a live score link for the mohalla WhatsApp group. Free, in Urdu and English.',
      keywords: 'tape ball cricket scoring app, tape ball cricket app, street cricket scoring, last man bats cricket app, gully cricket scorer',
      eyebrow: 'Tape ball cricket',
      h1: 'Scoring made for tape-ball cricket',
      lede: 'Night matches, 6 or 8 overs a side and the last man batting on his own: tape-ball cricket has its own rules, and Club Manager scores them properly.',
      imgAlt: ['Scoring screen with the run keypad', 'A tournament with fixtures and the points table'],
      blocks: [
        { h: 'Your rules, scored properly', p: 'Pick the number of overs, allow the last man to bat alone, and settle a tie with a super over. The scorecard and every player\'s record stay right.', ticks: ['Any number of overs, from short games to full matches', '"Last man bats" for tape-ball matches', 'Super overs to settle a tie', 'Undo any ball if someone taps the wrong button'] },
        { h: 'From the mohalla to the night tournament', p: 'Run a weekly tape-ball league or a Ramzan night tournament with fixtures and a points table, and send the live score link to the whole mohalla group.', ticks: ['Fixtures and points table with net run rate', 'Live score link for WhatsApp', 'Works on the ground with no signal', 'Free for small clubs'] },
      ],
      faqs: [
        ['Can I score tape-ball cricket with last man batting?', 'Yes. Turn on "last man bats" in the match settings and the last batter can carry on alone.'],
        ['Can I choose short matches like 6 or 8 overs?', 'Yes. Set any number of overs for a match or a tournament.'],
        ['Can I run a night tournament?', 'Yes. Create a tournament, add the teams and the app makes the fixtures and keeps the points table.'],
      ],
      related: ['scoring', 'tournament', 'urdu'],
    },
    ur: {
      nav: 'ٹیپ بال کرکٹ اسکورنگ',
      title: 'ٹیپ بال کرکٹ اسکورنگ ایپ · آخری کھلاڑی بیٹنگ، کم اوور',
      description: 'ٹیپ بال اور گلی کرکٹ کا درست اسکور رکھیں: کم اوورز کے میچ، آخری کھلاڑی کی بیٹنگ، سپر اوور اور محلے کے واٹس ایپ گروپ کے لیے لائیو اسکور لنک۔ مفت، اردو اور انگریزی میں۔',
      keywords: 'ٹیپ بال کرکٹ, ٹیپ بال اسکورنگ ایپ, گلی کرکٹ, tape ball cricket app urdu',
      eyebrow: 'ٹیپ بال کرکٹ',
      h1: 'ٹیپ بال کرکٹ کے لیے بنی اسکورنگ',
      lede: 'رات کے میچ، 6 یا 8 اوور کی اننگز اور آخری کھلاڑی اکیلا بیٹنگ کرتا ہوا: ٹیپ بال کے اپنے قوانین ہیں، اور ایپ انہیں درست اسکور کرتی ہے۔',
      imgAlt: ['اسکورنگ اسکرین اور رنز کے بٹن', 'فکسچر اور پوائنٹس ٹیبل کے ساتھ ٹورنامنٹ'],
      blocks: [
        { h: 'آپ کے قوانین، درست اسکور', p: 'اوورز کی تعداد چنیں، آخری کھلاڑی کو اکیلے بیٹنگ کی اجازت دیں اور ٹائی کا فیصلہ سپر اوور سے کریں۔ اسکور کارڈ اور ہر کھلاڑی کا ریکارڈ درست رہتا ہے۔', ticks: ['جتنے اوور چاہیں، چھوٹے میچ سے پورے میچ تک', 'ٹیپ بال کے لیے "آخری کھلاڑی بیٹنگ"', 'ٹائی پر سپر اوور', 'غلط بٹن دب جائے تو کوئی بھی گیند واپس'] },
        { h: 'محلے سے رات کے ٹورنامنٹ تک', p: 'ہفتہ وار ٹیپ بال لیگ یا رمضان نائٹ ٹورنامنٹ فکسچر اور پوائنٹس ٹیبل کے ساتھ چلائیں، اور پورے محلے کے گروپ میں لائیو اسکور لنک بھیجیں۔', ticks: ['فکسچر اور نیٹ رن ریٹ کے ساتھ پوائنٹس ٹیبل', 'واٹس ایپ کے لیے لائیو اسکور لنک', 'سگنل کے بغیر گراؤنڈ پر بھی', 'چھوٹے کلبوں کے لیے مفت'] },
      ],
      faqs: [
        ['کیا آخری کھلاڑی کی بیٹنگ کے ساتھ ٹیپ بال اسکور ہو سکتا ہے؟', 'جی ہاں۔ میچ کی سیٹنگ میں "آخری کھلاڑی بیٹنگ" آن کریں اور آخری بیٹسمین اکیلا کھیل سکتا ہے۔'],
        ['کیا 6 یا 8 اوور کے میچ بن سکتے ہیں؟', 'جی ہاں۔ میچ یا ٹورنامنٹ کے لیے جتنے اوور چاہیں رکھیں۔'],
        ['کیا رات کا ٹورنامنٹ چلا سکتے ہیں؟', 'جی ہاں۔ ٹورنامنٹ بنائیں، ٹیمیں شامل کریں اور ایپ فکسچر بنا کر پوائنٹس ٹیبل رکھتی ہے۔'],
      ],
      related: ['scoring', 'tournament', 'club'],
    },
  },
  {
    key: 'urdu',
    slug: 'urdu-cricket-app',
    img: ['img/home-urdu.jpg', 'img/s-home-ur.jpg'],
    en: {
      nav: 'Cricket app in Urdu',
      title: 'Cricket Scoring and Club App in Urdu · Club Manager',
      description: 'A cricket app fully in Urdu: scoring, scorecards, fees, reminders and statements, with screens that read right to left. Switch between Urdu and English in one tap.',
      keywords: 'cricket app in Urdu, Urdu cricket scoring app, Urdu cricket club app, cricket scorer Urdu, Pakistani cricket app',
      eyebrow: 'Urdu cricket app',
      h1: 'A cricket app that speaks Urdu',
      lede: 'Not every scorer or treasurer wants to read English. Switch the whole of Club Manager to Urdu in one tap: screens read right to left, and reminders and statements go out in Urdu too.',
      imgAlt: ['Club home screen in Urdu', 'Another club screen in Urdu'],
      blocks: [
        { h: 'The whole app, in proper Urdu', p: 'Scoring buttons, scorecards, dues, statements and WhatsApp reminders are all in Urdu, written in Nastaliq and laid out right to left.', ticks: ['One tap to switch between Urdu and English', 'Each person picks their own language', 'WhatsApp reminders and statements in Urdu', 'Player names stay as they were typed'] },
        { h: 'Made for clubs in Pakistan', p: 'Payments by JazzCash and Easypaisa, prices in rupees, tape-ball rules and live links that work on slow internet.', ticks: ['Fees in PKR, by cash, JazzCash, Easypaisa or bank', 'Tape-ball and hard-ball cricket', 'Free for small clubs', 'Website in Urdu too'] },
      ],
      faqs: [
        ['Is the app available in Urdu?', 'Yes. Switch the whole app to Urdu in one tap. Screens flip right to left, and statements and reminders go out in Urdu too.'],
        ['Can one member use Urdu and another English?', 'Yes. The language is set on each phone, so everyone reads the app in the language they like.'],
        ['Is there an Urdu website?', 'Yes. Every main page of this site is also in Urdu.'],
      ],
      related: ['scoring', 'club', 'tapeball'],
    },
    ur: {
      nav: 'اردو کرکٹ ایپ',
      title: 'اردو میں کرکٹ اسکورنگ اور کلب ایپ · Club Manager',
      description: 'مکمل اردو میں کرکٹ ایپ: اسکورنگ، اسکور کارڈ، فیس، یاد دہانیاں اور گوشوارے، دائیں سے بائیں اسکرینوں کے ساتھ۔ ایک ٹیپ میں اردو اور انگریزی بدلیں۔',
      keywords: 'اردو کرکٹ ایپ, اردو اسکورنگ ایپ, کرکٹ ایپ اردو میں, پاکستانی کرکٹ ایپ',
      eyebrow: 'اردو کرکٹ ایپ',
      h1: 'کرکٹ ایپ، اپنی زبان اردو میں',
      lede: 'ہر اسکورر یا خزانچی انگریزی نہیں پڑھنا چاہتا۔ ایک ٹیپ میں پوری ایپ اردو میں کریں: اسکرینیں دائیں سے بائیں، اور یاد دہانیاں اور گوشوارے بھی اردو میں۔',
      imgAlt: ['اردو میں کلب کی ہوم اسکرین', 'اردو میں کلب کی ایک اور اسکرین'],
      blocks: [
        { h: 'پوری ایپ، درست اردو میں', p: 'اسکورنگ کے بٹن، اسکور کارڈ، واجبات، گوشوارے اور واٹس ایپ یاد دہانیاں سب اردو میں، نستعلیق میں اور دائیں سے بائیں۔', ticks: ['ایک ٹیپ میں اردو یا انگریزی', 'ہر شخص اپنی زبان خود چنے', 'واٹس ایپ یاد دہانیاں اور گوشوارے اردو میں', 'کھلاڑیوں کے نام ویسے ہی جیسے لکھے گئے'] },
        { h: 'پاکستان کے کلبوں کے لیے', p: 'جاز کیش اور ایزی پیسہ سے ادائیگی، روپوں میں قیمتیں، ٹیپ بال کے قوانین اور کمزور انٹرنیٹ پر چلنے والے لائیو لنک۔', ticks: ['فیس روپوں میں: نقد، جاز کیش، ایزی پیسہ یا بینک', 'ٹیپ بال اور ہارڈ بال کرکٹ', 'چھوٹے کلبوں کے لیے مفت', 'ویب سائٹ بھی اردو میں'] },
      ],
      faqs: [
        ['کیا ایپ اردو میں ہے؟', 'جی ہاں۔ ایک ٹیپ میں پوری ایپ اردو میں ہو جاتی ہے۔ اسکرینیں دائیں سے بائیں ہو جاتی ہیں اور گوشوارے اور یاد دہانیاں بھی اردو میں جاتی ہیں۔'],
        ['کیا ایک ممبر اردو اور دوسرا انگریزی استعمال کر سکتا ہے؟', 'جی ہاں۔ زبان ہر فون پر الگ ہوتی ہے، اس لیے ہر کوئی اپنی پسند کی زبان میں پڑھتا ہے۔'],
      ],
      related: ['scoring', 'club', 'tournament'],
    },
  },
];

const W = {
  en: { dl: 'Download free for Android', more: 'See all features', faq: 'Questions', related: 'Also see', ctaH: 'Try it at your next match', ctaP: 'Free to download. No card, no sign-up fee.', pricing: 'See pricing' },
  ur: { dl: 'اینڈرائیڈ کے لیے مفت ڈاؤن لوڈ کریں', more: 'تمام فیچرز دیکھیں', faq: 'سوالات', related: 'یہ بھی دیکھیں', ctaH: 'اگلے میچ میں آزمائیں', ctaP: 'ڈاؤن لوڈ مفت ہے۔ نہ کارڈ، نہ سائن اپ فیس۔', pricing: 'قیمتیں دیکھیں' },
};

const byKey = Object.fromEntries(LANDING.map((p) => [p.key, p]));

// The paths every landing page lives at, for hreflang and the header's
// language link: { 'cricket-scoring-app': ['cricket-scoring-app/', 'ur/cricket-scoring-app/'], ... }
export const LANDING_BOTH = Object.fromEntries(LANDING.map((p) => [p.slug, [`${p.slug}/`, `ur/${p.slug}/`]]));

// Source for one landing page in the same format as web_site/**/index.html.
export function landingSource(p, lang, esc) {
  const c = p[lang];
  const w = W[lang];
  const pre = lang === 'en' ? '' : 'ur/';
  const id = p.slug.replace(/-/g, '_');
  const settings = {
    lang, page: p.slug, path: `${pre}${p.slug}/`, title: c.title, description: c.description,
    keywords: c.keywords, updated: UPDATED, crumb: c.nav,
  };
  const ticks = (t) => `<ul class="ticks">\n${t.map((x) => `<li>{{ck}}${esc(x)}</li>`).join('\n')}\n</ul>`;
  const blocks = c.blocks.map((b, i) => `<div class="split${i % 2 ? ' rev' : ''}">
<div class="split-copy">
<h2 class="h2">${esc(b.h)}</h2>
<p class="lede">${esc(b.p)}</p>
${ticks(b.ticks)}
</div>
<div class="split-media"><div class="device"><img src="${p.img[i % p.img.length]}" width="540" height="1170" loading="lazy" alt="${esc(c.imgAlt[i % c.imgAlt.length])}"></div></div>
</div>`).join('\n\n');
  const faqs = c.faqs.map(([q, a]) => `<details><summary>${esc(q)}<span class="pm">{{i:plus}}</span></summary><div><p>${esc(a)}</p></div></details>`).join('\n');
  const related = c.related.map((k) => byKey[k]).filter(Boolean)
    .map((r) => `<a class="chip" href="${pre}${r.slug}/">${esc(r[lang].nav)}</a>`).join('\n');
  return `<!--page ${JSON.stringify(settings)}-->
<main id="main">
<section class="phead">
<div class="wrap">
<span class="eyebrow">${esc(c.eyebrow)}</span>
<h1 class="h1">${esc(c.h1)}</h1>
<p class="lede">${esc(c.lede)}</p>
<div class="ctas">
<a class="btn btn-primary btn-lg" href="download/" data-b="${id}_hero">{{i:download}}${w.dl}</a>
<a class="btn btn-secondary btn-lg" href="{{href:features}}">${w.more}</a>
</div>
</div>
</section>

<section class="sec sec-tight">
<div class="wrap">
${blocks}
</div>
</section>

<section class="sec sec-soft">
<div class="wrap faq-wrap">
<div class="sec-head"><h2 class="h2">${w.faq}</h2></div>
<div class="faq">
${faqs}
</div>
</div>
</section>

<section class="sec sec-tight">
<div class="wrap">
<div class="sec-head center">
<h2 class="h3">${w.related}</h2>
<nav class="chips" aria-label="${w.related}">
${related}
</nav>
</div>
</div>
</section>

<section class="sec">
<div class="wrap">
<div class="cta">
<div><h2 class="h2">${w.ctaH}</h2><p>${w.ctaP}</p></div>
<div class="cta-actions"><a class="btn btn-white btn-lg" href="download/" data-b="${id}_bottom">{{i:download}}${w.dl}</a><a class="btn btn-ghost btn-lg" href="{{href:pricing}}">${w.pricing}</a></div>
</div>
</div>
</section>
</main>
`;
}
