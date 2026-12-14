import {
  androidTokenOk,
  codeOf,
  day,
  pkTime,
  rs,
  shortIdOf,
  sqlTrim,
  webPushOk,
} from './format.js';

describe('alert text helpers (legacy notify_private)', () => {
  it('rs: rupees with thousands separators', () => {
    expect(rs(999)).toBe('Rs 999');
    expect(rs(1000)).toBe('Rs 1,000');
    expect(rs(1234567)).toBe('Rs 1,234,567');
  });

  it('pk_time: Pakistan clock time, marked left-to-right', () => {
    expect(pkTime(new Date('2027-01-08T10:00:00Z'))).toBe('‎3:00 PM‎');
    expect(pkTime(new Date('2027-01-07T19:05:00Z'))).toBe(
      '‎12:05 AM‎',
    );
    expect(pkTime(new Date('2027-01-08T07:30:00Z'))).toBe(
      '‎12:30 PM‎',
    );
    expect(pkTime(new Date('2027-01-08T05:09:00Z'))).toBe(
      '‎10:09 AM‎',
    );
  });

  it('day: the date in Pakistan', () => {
    expect(day(new Date('2027-01-08T07:00:00Z'))).toBe('8 Jan 2027');
    expect(day(new Date('2027-01-07T20:00:00Z'))).toBe('8 Jan 2027');
    expect(day(new Date('2026-12-31T18:59:00Z'))).toBe('31 Dec 2026');
  });

  it('code_of and short ids', () => {
    expect(codeOf('A1B2-C3D4xyz')).toBe('a1b2c3d4');
    expect(codeOf(null)).toBe('');
    expect(shortIdOf('a1b2c3d4-0000-0000-0000-000000000001')).toBe('a1b2c3d4');
  });

  it('web_push_ok: browsers push services only', () => {
    expect(webPushOk('https://fcm.googleapis.com/fcm/send/abc123:xyz')).toBe(true);
    expect(webPushOk('https://updates.push.services.mozilla.com/wpush/v2/x')).toBe(
      true,
    );
    expect(webPushOk('https://web.push.apple.com/QK0b')).toBe(true);
    expect(webPushOk('https://wns2-par02p.notify.windows.com/w/?token=1')).toBe(
      true,
    );
    expect(webPushOk('https://evil.example/hook')).toBe(false);
    expect(webPushOk('http://fcm.googleapis.com/fcm/send/abc')).toBe(false);
    expect(webPushOk(`https://fcm.googleapis.com/${'a'.repeat(1000)}`)).toBe(
      false,
    );
  });

  it('phone tokens: Firebase-looking, 20 characters or more', () => {
    expect(androidTokenOk('fcmTokenAAAAAAAAAAAAAAAAAAAAAAAAAAA:APA91b-x_y')).toBe(
      true,
    );
    expect(androidTokenOk('short')).toBe(false);
    expect(androidTokenOk('has spaces in it, not a token at all')).toBe(false);
  });

  it('trims spaces like SQL trim()', () => {
    expect(sqlTrim('  a b  ')).toBe('a b');
    expect(sqlTrim('\nx\n')).toBe('\nx\n');
  });
});
