import { jsonEq, liveEvent } from './live-event.js';

// The cards of supabase/tests/live_follow_test.sql (t.card, t.inn, t.ball).
type J = Record<string, unknown>;
const card = (
  status: string,
  innings: unknown[],
  commentary: unknown[] = [],
  live: J | null = null,
  extra: J = {},
): J => ({
  v: 1,
  code: 'a1b2c3d4',
  status,
  bpo: 6,
  summary: {
    a: { name: 'Lions', score: '168/6', overs: '20' },
    b: { name: 'Tigers', score: '145/10', overs: '19.3' },
  },
  innings,
  commentary,
  live,
  ...extra,
});
const inn = (
  team: string,
  score: number,
  wkts: number,
  overs: string,
  balls: number,
) => ({ team, score, wkts, overs, balls, max_overs: 20 });
const ball = (
  over: string,
  label: string,
  kind: string,
  text: string,
  extra: J = {},
) => ({ inn: 1, over, label, kind, text, ...extra });

describe('liveEvent (legacy notify_private.live_event)', () => {
  it('says nothing before the match starts', () => {
    expect(liveEvent(card('upcoming', []), null)).toBeNull();
    expect(liveEvent(null, card('live', []))).toBeNull();
  });

  it('the start buzzes, with the toss', () => {
    expect(
      liveEvent(
        card('live', [], [], null, {
          toss: 'Lions won the toss and chose to bat',
        }),
        card('upcoming', []),
      ),
    ).toMatchObject({
      kind: 'start',
      big: true,
      final: false,
      title: 'Lions vs Tigers has started',
      body: 'Lions won the toss and chose to bat',
    });
  });

  it('a normal ball updates quietly: score, run rate, the last balls, overs bar', () => {
    expect(
      liveEvent(
        card(
          'live',
          [inn('Lions', 7, 0, '0.2', 2)],
          [
            ball('0.2', '6', 'six', 'Hamza to Usman, SIX'),
            ball('0.1', '1', 'run', 'Hamza to Bilal, 1 run'),
          ],
          { crr: '21.00' },
        ),
        card(
          'live',
          [inn('Lions', 1, 0, '0.1', 1)],
          [ball('0.1', '1', 'run', 'Hamza to Bilal, 1 run')],
          { crr: '6.00' },
        ),
      ),
    ).toEqual({
      kind: 'ball',
      big: false,
      final: false,
      title: 'Lions 7/0 (0.2 ov)',
      body: 'Run rate 21.00',
      teams: 'Lions vs Tigers',
      lines: ['0.2  6 · Hamza to Usman, SIX', '0.1  1 · Hamza to Bilal, 1 run'],
      progress: 2,
      max: 120,
    });
  });

  it('a wicket buzzes, says who, and the chase bar counts runs of the target', () => {
    expect(
      liveEvent(
        card(
          'live',
          [inn('Lions', 168, 6, '20', 120), inn('Tigers', 87, 3, '11.2', 68)],
          [
            ball('11.2', 'W', 'wicket', 'Hamza to Bilal, OUT', {
              dis: 'Bilal Khan b Hamza 32 (24b)',
            }),
            { kind: 'fan', name: 'Ali', text: 'wow' },
          ],
          { target: 169, need: 'Tigers need 82 runs from 52 balls' },
        ),
        card(
          'live',
          [inn('Lions', 168, 6, '20', 120), inn('Tigers', 87, 2, '11.1', 67)],
          [],
          { target: 169 },
        ),
      ),
    ).toMatchObject({
      kind: 'wicket',
      big: true,
      title: 'Wicket! Bilal Khan b Hamza 32 (24b)',
      body: 'Tigers 87/3 (11.2 ov) · Tigers need 82 runs from 52 balls',
      progress: 87,
      max: 169,
    });
  });

  it('a wicket without a dismissal line uses the last wicket, then the score', () => {
    const before = card('live', [inn('Lions', 10, 0, '1.1', 7)]);
    expect(
      liveEvent(
        card('live', [inn('Lions', 10, 1, '1.2', 8)], [], {
          last_wicket: 'Bilal 4 (3b), 10/1',
        }),
        before,
      ),
    ).toMatchObject({ title: 'Wicket! Bilal 4 (3b)' });
    expect(
      liveEvent(card('live', [inn('Lions', 10, 1, '1.2', 8)]), before),
    ).toMatchObject({ title: 'Wicket! Lions 10/1 (1.2 ov)' });
  });

  it('a fifty buzzes', () => {
    expect(
      liveEvent(
        card(
          'live',
          [inn('Lions', 120, 2, '12.3', 75)],
          [
            ball('12.3', '4', 'four', 'Ali to Usman, FOUR', {
              ms: ['FIFTY for Usman Tariq, 52 off 30 balls (6 fours, 2 sixes)'],
            }),
          ],
        ),
        card('live', [inn('Lions', 116, 2, '12.2', 74)], []),
      ),
    ).toMatchObject({
      kind: 'milestone',
      big: true,
      title: 'FIFTY for Usman Tariq, 52 off 30 balls (6 fours, 2 sixes)',
    });
  });

  it('the innings break buzzes with the target', () => {
    expect(
      liveEvent(
        card(
          'live',
          [inn('Lions', 168, 6, '20', 120), inn('Tigers', 0, 0, '0', 0)],
          [],
          { target: 169, need: 'Tigers need 169 runs from 120 balls' },
        ),
        card('live', [inn('Lions', 168, 6, '20', 120)], []),
      ),
    ).toMatchObject({
      kind: 'innings',
      big: true,
      title: 'Innings break',
      body: 'Lions 168/6 (20 ov) · Tigers need 169 runs from 120 balls',
    });
  });

  it('the result is final, with both scores and the player of the match', () => {
    const result = card(
      'completed',
      [inn('Lions', 168, 6, '20', 120), inn('Tigers', 145, 10, '19.3', 117)],
      [],
      null,
      { result: 'Lions won by 23 runs', pom: { name: 'Hamza Ali' } },
    );
    expect(
      liveEvent(
        result,
        card(
          'live',
          [inn('Lions', 168, 6, '20', 120), inn('Tigers', 145, 9, '19.2', 116)],
          [],
        ),
      ),
    ).toMatchObject({
      kind: 'result',
      big: true,
      final: true,
      title: 'Lions won by 23 runs',
      body: 'Lions 168/6 (20) · Tigers 145/10 (19.3)',
      lines: ['Player of the match: Hamza Ali'],
      progress: 0,
      max: 0,
    });
    expect(liveEvent(result, result)).toBeNull();
    expect(
      liveEvent(card('completed', [], [], null, { result: '' }), null),
    ).toMatchObject({ title: 'Match over' });
  });

  it('nothing new, nothing sent; a fan comment alone sends nothing', () => {
    const c = card(
      'live',
      [inn('Lions', 7, 0, '0.2', 2)],
      [ball('0.2', '4', 'four', 'y')],
    );
    expect(liveEvent(c, c)).toBeNull();
    expect(
      liveEvent(
        {
          ...c,
          commentary: [
            { kind: 'fan', name: 'Ali', text: 'come on' },
            ball('0.2', '4', 'four', 'y'),
          ],
        },
        c,
      ),
    ).toBeNull();
  });

  it('a number that is not whole fails like the SQL cast', () => {
    expect(() =>
      liveEvent(
        card('live', [{ ...inn('Lions', 7, 0, '0.2', 2), wkts: 'x' }]),
        card('live', []),
      ),
    ).toThrow();
  });

  it('compares cards the way jsonb does', () => {
    expect(jsonEq({ a: 1, b: [1, { c: 2 }] }, { b: [1, { c: 2 }], a: 1 })).toBe(
      true,
    );
    expect(jsonEq({ a: 1 }, { a: 1, b: null })).toBe(false);
    expect(jsonEq(null, undefined)).toBe(false);
    expect(jsonEq([1, 2], [2, 1])).toBe(false);
  });
});
