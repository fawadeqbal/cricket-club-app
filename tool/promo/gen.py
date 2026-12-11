# Social post images (Instagram / Facebook feed 1080x1350, Stories / Reels /
# TikTok / Shorts covers 1080x1920) built from the real app screenshots in
# test/shots/. Writes one HTML page per post into build/promo/; render.cjs
# turns them into PNGs.
#   python3 tool/promo/gen.py && node tool/promo/render.cjs
# Keep every line on a post true to the screen it shows.
import os
ROOT=os.path.abspath(os.path.join(os.path.dirname(__file__),'..','..'))
S=os.path.join(ROOT,'test','shots')+'/'
ICON=os.path.join(ROOT,'web_site','img','app-icon.png')
OUT=os.path.join(ROOT,'build','promo')
os.makedirs(OUT,exist_ok=True)
CSS='''
*{box-sizing:border-box;margin:0}
body{font-family:Inter,sans-serif;-webkit-font-smoothing:antialiased;width:W;height:H;overflow:hidden;color:#fff;
 background:radial-gradient(80% 55% at 15% 0%,rgba(36,140,104,.6) 0%,rgba(36,140,104,0) 60%),radial-gradient(60% 40% at 100% 100%,rgba(246,196,83,.18) 0%,rgba(246,196,83,0) 70%),#0B3D2E;position:relative}
.light{color:#101B17;background:radial-gradient(80% 50% at 50% 100%,#DCEFE6 0%,rgba(220,239,230,0) 70%),#F6F8F7}
.pad{position:absolute;inset:72px 72px auto 72px}
.eyebrow{display:inline-flex;align-items:center;gap:12px;font-weight:700;font-size:26px;letter-spacing:.08em;text-transform:uppercase;color:#F6C453}
.light .eyebrow{color:#157A5C}
h1{font-size:82px;line-height:1.02;font-weight:800;letter-spacing:-.035em;margin-top:22px}
h1 em{font-style:normal;color:#F6C453}
.light h1 em{color:#157A5C}
.sub{font-size:34px;line-height:1.35;color:#B9D8CA;margin-top:22px;max-width:880px}
.light .sub{color:#5C6B65}
.ph{position:absolute;border-radius:64px;padding:14px;background:linear-gradient(150deg,#3A4440 0%,#111815 22%,#0A0F0D 60%,#2A3330 100%);
 box-shadow:inset 0 0 0 2px rgba(255,255,255,.14),inset 0 0 0 6px #070B09,0 70px 120px -40px rgba(0,0,0,.7),0 30px 50px -30px rgba(0,0,0,.6)}
.ph::before,.ph::after{content:"";position:absolute;right:-5px;width:5px;border-radius:0 4px 4px 0;background:linear-gradient(90deg,#1A2220,#3B4642)}
.ph::before{top:20%;height:9%}.ph::after{top:33%;height:15%}
.scr{position:relative;border-radius:51px;overflow:hidden;background:#000}
.scr img{display:block;width:100%;aspect-ratio:1080/2340;object-fit:cover;object-position:top}
.scr::before{content:"";position:absolute;z-index:2;top:14px;left:50%;width:17px;height:17px;margin-left:-8.5px;border-radius:50%;background:radial-gradient(circle at 35% 35%,#2B3A44 0 18%,#05080A 40%);box-shadow:0 0 0 3px rgba(0,0,0,.55)}
.scr::after{content:"";position:absolute;inset:0;background:linear-gradient(118deg,rgba(255,255,255,.16) 0%,rgba(255,255,255,.04) 26%,rgba(255,255,255,0) 40%)}
.wide{border-radius:44px;padding:12px}.wide::before,.wide::after{display:none}
.wide .scr{border-radius:34px}.wide .scr img{aspect-ratio:16/9}
.wide .scr::before{top:50%;left:14px;margin:-8.5px 0 0}
.chip{position:absolute;z-index:5;display:flex;align-items:center;gap:18px;padding:22px 28px;border-radius:26px;background:#fff;color:#34433D;font-size:26px;line-height:1.3;box-shadow:0 24px 50px -14px rgba(0,0,0,.45)}
.chip b{display:block;color:#101B17;font-size:30px}
.live{display:inline-flex;align-items:center;gap:10px;height:40px;padding:0 14px;border-radius:10px;background:#E5484D;color:#fff;font-weight:800;font-size:20px;letter-spacing:.06em}
.live::before{content:"";width:10px;height:10px;border-radius:50%;background:#fff}
.foot{position:absolute;left:0;right:0;bottom:0;padding:110px 72px 60px;display:flex;align-items:center;gap:22px;z-index:6;background:linear-gradient(180deg,rgba(11,61,46,0) 0%,#0B3D2E 46%)}
.light .foot{background:linear-gradient(180deg,rgba(246,248,247,0) 0%,#F6F8F7 46%)}
.foot img{width:84px;height:84px;border-radius:20px}
.foot b{display:block;font-size:34px;letter-spacing:-.01em}
.foot span{font-size:25px;color:#B9D8CA}
.light .foot span{color:#5C6B65}
.foot .cta{margin-left:auto;padding:22px 34px;border-radius:18px;background:#F6C453;color:#0B3D2E;font-weight:800;font-size:28px}
.light .foot .cta{background:#0F5C46;color:#fff}
.wa{position:absolute;z-index:5;width:560px;border-radius:30px;overflow:hidden;background:#EFEAE2;box-shadow:0 30px 60px -16px rgba(0,0,0,.5);color:#111}
.wa-h{display:flex;align-items:center;gap:16px;padding:20px 24px;background:#0B3D2E;color:#fff;font-size:24px}
.wa-h i{width:52px;height:52px;border-radius:50%;background:#21956F;display:grid;place-items:center;font-style:normal;font-weight:700}
.wa-h small{display:block;font-size:19px;color:#B9D8CA}
.msg{margin:18px;padding:14px;border-radius:18px;background:#D9FDD3;font-size:23px;line-height:1.4}
.pv{border-radius:12px;background:#0B3D2E;color:#fff;padding:16px 18px;margin-bottom:10px}
.pv .t{display:flex;align-items:center;gap:10px;font-size:18px;color:#B9D8CA}
.pv .live{height:28px;font-size:15px;padding:0 9px}
.pv .s{font-size:36px;font-weight:800;margin-top:6px}.pv .s span{font-size:22px;color:#B9D8CA;font-weight:500}
.pv .n{font-size:20px;color:#F6C453}
.url{color:#1F5FD1}
.in{background:#fff}
.who{display:block;font-weight:700;color:#C2410C;font-size:19px}
.tag{display:inline-block;padding:6px 14px;border-radius:999px;background:#FDF1CF;color:#6E4B00;font-weight:800;font-size:20px;letter-spacing:.05em;vertical-align:middle}
'''
def phone(src,left,top,width,rot=0,z=1,dim=False,wide=False):
    f='filter:brightness(.9) saturate(.9);' if dim else ''
    return f'<div class="ph{" wide" if wide else ""}" style="left:{left}px;top:{top}px;width:{width}px;transform:rotate({rot}deg);z-index:{z};{f}"><div class="scr"><img src="file://{src}"></div></div>'
def foot(cta='Download free'):
    return f'<div class="foot"><img src="file://{ICON}"><div><b>Club Manager</b><span>Free for Android · cricket.fawadiqbal.dev</span></div><div class="cta">{cta}</div></div>'
def page(name,w,h,body,light=False):
    html=f'<!doctype html><html><head><meta charset="utf-8"><style>{CSS.replace("W",str(w)+"px",1).replace("H",str(h)+"px",1)}</style></head><body class="{"light" if light else ""}">{body}</body></html>'
    open(os.path.join(OUT,f'{name}.html'),'w').write(html)
    print(name,w,h)

WA='''<div class="wa" style="{pos}"><div class="wa-h"><i>LC</i><div>Lions CC Members<small>Imran, Bilal, Hamza and 28 others</small></div></div>
<div class="msg"><div class="pv"><div class="t"><span class="live">LIVE</span>Lahore Winter Cup</div><div class="s">Eagles 152/7 <span>(17.4)</span></div><div class="n">Need 35 from 14 balls</div></div>Lions vs Eagles, follow live<br><span class="url">cricket.fawadiqbal.dev/m/K7Q2</span></div>
<div class="msg in"><span class="who">Bilal's father</span>Watching from Dubai. What a chase!</div></div>'''

# ---------- feed posts 1080x1350
page('feed-1-score-kya-hai',1080,1350,'<div class="pad"><span class="eyebrow">Live score link</span><h1>"Bhai, score<br>kya hai?"</h1><p class="sub">Share one link. Family and fans follow every ball, with no app to install.</p></div>'
 + phone(S+'scorecard_live.png',96,560,380,-4,1) + WA.format(pos='right:64px;top:640px') + foot())
page('feed-2-your-stats',1080,1350,'<div class="pad"><span class="eyebrow">Player stats</span><h1>How many runs did<br>you score <em>last season?</em></h1><p class="sub">Every scored match builds every player\'s record by itself.</p></div>'
 + phone(S+'leaderboards.png',560,600,350,6,1,True) + phone(S+'stats_player_batting.png',170,560,390,-3,2)
 + '<div class="chip" style="left:560px;top:1040px"><div><b>Average 34.0</b>Strike rate 134.2</div></div>' + foot())
page('feed-3-tv-on-a-tripod',1080,1350,'<div class="pad"><span class="eyebrow">Facebook Live <span class="tag">PRO</span></span><h1>Your match on Facebook.<br><em>The score on screen.</em></h1><p class="sub">One phone on a tripod. The score strip updates every ball.</p></div>'
 + phone(S+'phone_gfx_chase.png',90,600,900,0,2,wide=True) + phone(S+'phone_gfx_wicket.png',300,880,700,0,1,dim=True,wide=True)
 + '<div class="chip" style="left:90px;top:1040px"><span class="live">LIVE</span><div><b>Need 70 from 36</b>Chase tracker between overs</div></div>' + foot())
page('feed-4-midnight-points-table',1080,1350,'<div class="pad"><span class="eyebrow">Tournaments</span><h1>No more points tables<br><em>at midnight.</em></h1><p class="sub">Fixtures, net run rate, knockouts and awards, done for you.</p></div>'
 + phone(S+'tournament_awards.png',560,600,350,6,1,True) + phone(S+'tournament.png',170,560,390,-3,2) + foot())
page('feed-5-fees',1080,1350,'<div class="pad"><span class="eyebrow">Club money</span><h1>Fees, without the<br><em>awkward chase.</em></h1><p class="sub">See who owes on one screen. Remind them on WhatsApp in one tap.</p></div>'
 + phone(S+'dues_all_kinds.png',330,560,420,0,2)
 + '<div class="chip" style="left:64px;top:760px"><div><b>9 of 14 paid</b>PKR 8,900 collected</div></div>'
 + '<div class="chip" style="right:64px;top:1000px"><div><b>Reminder sent</b>5 members on WhatsApp</div></div>' + foot(), light=True)

# ---------- 9:16 covers 1080x1920 (TikTok, Reels, Shorts, Stories)
def cover(name,eyebrow,title,sub,phones,extra=''):
    page(name,1080,1920,f'<div class="pad" style="top:150px"><span class="eyebrow">{eyebrow}</span><h1 style="font-size:104px">{title}</h1><p class="sub" style="font-size:40px">{sub}</p></div>'+phones+extra+foot())
cover('story-1-score-kya-hai','Live score link','"Bhai, score<br>kya hai?"','One link. Everyone follows every ball.',
      phone(S+'scorecard_live.png',150,780,470,-4,1), WA.format(pos='right:60px;top:1080px'))
cover('story-2-tv-on-a-tripod','Facebook Live <span class="tag">PRO</span>','Your gully match,<br><em>but on TV.</em>','A TV-style score strip from one phone on a tripod.',
      phone(S+'phone_gfx_partnership.png',60,820,960,0,2,wide=True)+phone(S+'phone_gfx_batter.png',60,1250,960,0,1,wide=True))
cover('story-3-anyone-can-score','Ball-by-ball scoring','Anyone can score.<br><em>Nobody argues.</em>','Big buttons, MCC Laws, undo for any ball. Works with no signal.',
      phone(S+'state_chase.png',270,760,540,0,2), '<div class="chip" style="left:60px;top:1280px"><span class="live">LIVE</span><div><b>Need 104 from 58</b>Win chance: Lions 73%</div></div>')
