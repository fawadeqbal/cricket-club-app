import 'dart:convert';

import 'package:cricket_club/data/fees.dart';
import 'package:cricket_club/models/models.dart';
import 'package:flutter_test/flutter_test.dart';

/// Thursday 10 December 2026.
final today = DateTime(2026, 12, 10, 9, 56);

var _n = 0;
MoneyEntry pay(Member m, String category, int amount, DateTime date, {bool voided = false}) => MoneyEntry(
      id: 'e${_n++}',
      direction: Direction.inflow,
      amount: amount,
      partyType: PartyType.member,
      memberId: m.id,
      partyName: m.name,
      category: category,
      date: date,
      voided: voided,
    );

Member weekly(int amount, {DateTime? joined, int admission = 0}) => Member(
      id: 'w',
      name: 'Bilal Khan',
      joinedOn: joined ?? DateTime(2026, 11, 19),
      admissionFee: admission,
      plans: [FeePlan(FeePeriod.weekly, amount)],
    );

void main() {
  group('monthly fee, as before', () {
    final m = Member(id: 'm', name: 'Usman Butt', monthlyFee: 1000, joinedOn: DateTime(2026, 1, 1));

    test('owes this month and last month when neither is paid', () {
      final st = feeStatus(m, [], today);
      expect(st.monthsOwed, 2);
      expect(st.owed, 2000);
      expect(st.overdue, isTrue);
    });

    test('owes this month only when last month is paid', () {
      final st = feeStatus(m, [pay(m, kMonthlyFee, 1000, DateTime(2026, 11, 3))], today);
      expect(st.monthsOwed, 1);
      expect(st.owed, 1000);
      expect(st.overdue, isFalse);
    });

    test('nothing owed once this month is paid', () {
      final st = feeStatus(m, [pay(m, kMonthlyFee, 1000, DateTime(2026, 12, 2))], today);
      expect(st.owed, 0);
      expect(st.paidThisMonth, isTrue);
    });

    test('a voided payment does not count', () {
      final st = feeStatus(m, [pay(m, kMonthlyFee, 1000, DateTime(2026, 12, 2), voided: true)], today);
      expect(st.paidThisMonth, isFalse);
    });

    test('joined this month: only this month', () {
      final n = Member(id: 'n', name: 'New', monthlyFee: 1000, joinedOn: DateTime(2026, 12, 5));
      expect(feeStatus(n, [], today).monthsOwed, 1);
    });

    test('no fee owes nothing', () {
      final n = Member(id: 'n', name: 'Zain', monthlyFee: 0);
      expect(n.latestPlan.period, FeePeriod.none);
      expect(feeStatus(n, [], today).owed, 0);
    });
  });

  group('admission first', () {
    test('while admission is unpaid only admission is owed', () {
      final m = weekly(300, joined: DateTime(2026, 12, 10), admission: 2000);
      final st = feeStatus(m, [], today);
      expect(st.admissionOwed, 2000);
      expect(st.feesBegin, isNull);
      expect(st.weeksOwed, 0);
      expect(st.owed, 2000);
      expect(st.overdue, isFalse);
    });

    test('a part payment leaves the rest of admission owed', () {
      final m = weekly(300, joined: DateTime(2026, 12, 1), admission: 2000);
      final st = feeStatus(m, [pay(m, kAdmissionFee, 500, DateTime(2026, 12, 1))], today);
      expect(st.admissionOwed, 1500);
      expect(st.feesBegin, isNull);
    });

    test('the weekly fee starts on the day admission is paid in full', () {
      final m = weekly(300, joined: DateTime(2026, 11, 1), admission: 2000);
      final st = feeStatus(m, [
        pay(m, kAdmissionFee, 1000, DateTime(2026, 11, 5)),
        pay(m, kAdmissionFee, 1000, DateTime(2026, 11, 19)),
      ], today);
      expect(st.admissionOwed, 0);
      expect(st.feesBegin, DateTime(2026, 11, 19));
      // 19 Nov, 26 Nov, 3 Dec and 10 Dec have started.
      expect(st.weeksOwed, 4);
      expect(st.weeklyOwed, 1200);
    });

    test('waived admission starts the fee from the day it was waived', () {
      final m = Member(
        id: 'a',
        name: 'Ali Raza',
        joinedOn: DateTime(2026, 11, 1),
        admissionFee: 2000,
        admissionWaived: true,
        plans: [FeePlan(FeePeriod.weekly, 300, from: DateTime(2026, 12, 10))],
      );
      final st = feeStatus(m, [], today);
      expect(st.admissionOwed, 0);
      expect(st.weeksOwed, 1);
      expect(st.nextDue, DateTime(2026, 12, 10));
    });
  });

  group('weekly fee', () {
    test('behind: owes 3 weeks, paid till the end of the first week', () {
      final m = weekly(300);
      final st = feeStatus(m, [pay(m, kWeeklyFee, 300, DateTime(2026, 11, 19))], today);
      expect(st.weeksOwed, 3);
      expect(st.weeklyOwed, 900);
      expect(st.paidTill, DateTime(2026, 11, 25));
      expect(st.weeksOwedSince, DateTime(2026, 11, 26));
      expect(st.nextDue, DateTime(2026, 11, 26));
      expect(st.overdue, isTrue);
    });

    test('one payment can cover several weeks, including weeks ahead', () {
      final m = weekly(300, joined: DateTime(2026, 11, 5));
      final st = feeStatus(m, [
        pay(m, kWeeklyFee, 1200, DateTime(2026, 11, 5)),
        pay(m, kWeeklyFee, 600, DateTime(2026, 12, 3)),
      ], today);
      expect(st.owed, 0);
      expect(st.paidTill, DateTime(2026, 12, 16));
      expect(st.nextDue, DateTime(2026, 12, 17));

      final ahead = feeStatus(m, [pay(m, kWeeklyFee, 2400, DateTime(2026, 11, 5))], today);
      expect(ahead.paidTill, DateTime(2026, 12, 30));
      expect(ahead.nextDue, DateTime(2026, 12, 31));
    });

    test('a part payment covers whole weeks and leaves the rest owed', () {
      final m = weekly(300, joined: DateTime(2026, 12, 3));
      final st = feeStatus(m, [pay(m, kWeeklyFee, 450, DateTime(2026, 12, 3))], today);
      expect(st.weeksOwed, 1);
      expect(st.weeklyOwed, 150);
      expect(st.paidTill, DateTime(2026, 12, 9));
    });

    test('a new amount from the next week', () {
      final m = weekly(300, joined: DateTime(2026, 11, 19));
      m.plans.add(FeePlan(FeePeriod.weekly, 400, from: DateTime(2026, 12, 3)));
      final st = feeStatus(m, [], today);
      // 19 Nov and 26 Nov at 300, 3 Dec and 10 Dec at 400.
      expect(st.weeksOwed, 4);
      expect(st.weeklyOwed, 1400);
    });
  });

  group('changing the plan', () {
    Member usman() => Member(id: 'u', name: 'Usman Butt', monthlyFee: 1000, joinedOn: DateTime(2026, 1, 1));

    test('monthly to weekly after December: December stays monthly', () {
      final m = usman();
      final paidDec = [pay(m, kMonthlyFee, 1000, DateTime(2026, 11, 2)), pay(m, kMonthlyFee, 1000, DateTime(2026, 12, 2))];
      final st = feeStatus(m, paidDec, today);
      expect(defaultChangeStart(st, FeePeriod.weekly), DateTime(2027, 1, 1));
      applyPlan(m, FeePlan(FeePeriod.weekly, 300, from: DateTime(2027, 1, 1)), st);
      expect(m.plans.length, 2);

      final now = feeStatus(m, paidDec, today);
      expect(now.current.period, FeePeriod.monthly);
      expect(now.upcoming!.period, FeePeriod.weekly);
      expect(now.upcomingStart, DateTime(2027, 1, 1));
      expect(now.owed, 0);

      // 10 January: two weeks (1 Jan and 8 Jan), December was paid.
      final jan = feeStatus(m, paidDec, DateTime(2027, 1, 10));
      expect(jan.current.period, FeePeriod.weekly);
      expect(jan.monthsOwed, 0);
      expect(jan.weeksOwed, 2);
      expect(jan.weeklyOwed, 600);

      // December unpaid: still owed as a monthly fee in January.
      final unpaid = feeStatus(m, [paidDec.first], DateTime(2027, 1, 10));
      expect(unpaid.monthsOwed, 1);
      expect(unpaid.monthlyOwed, 1000);
    });

    test('monthly to weekly from today: this month is not charged monthly', () {
      final m = usman();
      final st = feeStatus(m, [], today);
      applyPlan(m, FeePlan(FeePeriod.weekly, 300, from: today), st);
      final now = feeStatus(m, [], today);
      // December no longer monthly; November still is.
      expect(now.monthsOwed, 1);
      expect(now.weeksOwed, 1);
      expect(now.owed, 1300);
    });

    test('a raise from next month keeps this month at the old amount', () {
      final m = usman();
      applyPlan(m, FeePlan(FeePeriod.monthly, 1200, from: DateTime(2027, 1, 1)), feeStatus(m, [], today));
      expect(feeStatus(m, [], today).monthlyOwed, 2000);
      final jan = feeStatus(m, [pay(m, kMonthlyFee, 1000, DateTime(2026, 12, 3))], DateTime(2027, 1, 5));
      expect(jan.monthlyOwed, 1200);
    });

    test('a raise this month charges the new amount this month', () {
      final m = usman();
      applyPlan(m, FeePlan(FeePeriod.monthly, 1200, from: today), feeStatus(m, [], today));
      final st = feeStatus(m, [pay(m, kMonthlyFee, 1000, DateTime(2026, 11, 3))], today);
      expect(st.monthlyOwed, 1200);
    });

    test('no fee: anything already owed stays owed', () {
      final m = weekly(300);
      final st = feeStatus(m, [], today);
      final from = defaultChangeStart(st, FeePeriod.none);
      expect(from, DateTime(2026, 12, 17));
      applyPlan(m, FeePlan(FeePeriod.none, 0, from: from), st);
      final after = feeStatus(m, [], DateTime(2027, 1, 20));
      expect(after.weeksOwed, 4);
      expect(after.current.period, FeePeriod.none);
    });

    test('weekly to monthly waits for the 1st', () {
      final st = feeStatus(weekly(300), [], today);
      expect(defaultChangeStart(st, FeePeriod.monthly), DateTime(2027, 1, 1));
      expect(defaultChangeStart(st, FeePeriod.weekly), DateTime(2026, 12, 17));
    });

    test('a new change replaces a scheduled one, and can be cancelled', () {
      final m = usman();
      applyPlan(m, FeePlan(FeePeriod.weekly, 300, from: DateTime(2027, 1, 1)), feeStatus(m, [], today));
      applyPlan(m, FeePlan(FeePeriod.monthly, 1500, from: DateTime(2027, 1, 1)), feeStatus(m, [], today));
      expect(m.plans.map((p) => p.amount), [1000, 1500]);
      cancelUpcoming(m, feeStatus(m, [], today));
      expect(m.plans.map((p) => p.amount), [1000]);
    });

    test('saving the same plan adds nothing to the history', () {
      final m = usman();
      applyPlan(m, FeePlan(FeePeriod.monthly, 1000, from: DateTime(2027, 1, 1)), feeStatus(m, [], today));
      expect(m.plans.length, 1);
    });

    test('before admission is paid the plan is simply replaced', () {
      final m = weekly(300, joined: today, admission: 2000);
      applyPlan(m, FeePlan(FeePeriod.monthly, 1000, from: DateTime(2027, 1, 1)), feeStatus(m, [], today));
      expect(m.plans.length, 1);
      expect(m.plans.single.period, FeePeriod.monthly);
      expect(m.plans.single.from, isNull);
    });
  });

  test('payment preview says what a payment covers', () {
    final m = weekly(300);
    final entries = [pay(m, kWeeklyFee, 300, DateTime(2026, 11, 19))];
    final after = afterPaying(m, entries, kWeeklyFee, 900, today);
    expect(after.owed, 0);
    expect(after.paidTill, DateTime(2026, 12, 16));
  });

  test('members round-trip through json, and old rows still read', () {
    final m = Member(
      id: 'x',
      name: 'Hamza Malik',
      admissionFee: 2000,
      plans: [FeePlan(FeePeriod.monthly, 1000), FeePlan(FeePeriod.weekly, 300, from: DateTime(2027, 1, 1))],
    );
    final j = jsonDecode(jsonEncode(m.toJson())) as Map<String, dynamic>;
    expect(j['fee_period'], 'weekly');
    expect(j['monthly_fee'], 300);
    final back = Member.fromJson(j);
    expect(back.plans.length, 2);
    expect(back.plans.last.from, DateTime(2027, 1, 1));
    expect(back.admissionFee, 2000);

    final old = Member.fromJson({'id': 'o', 'name': 'Old', 'monthly_fee': 0, 'joined_on': '2026-01-01'});
    expect(old.latestPlan.period, FeePeriod.none);
    final oldPaying = Member.fromJson({'id': 'o', 'name': 'Old', 'monthly_fee': 800, 'joined_on': '2026-01-01'});
    expect(oldPaying.latestPlan.period, FeePeriod.monthly);
    expect(oldPaying.latestPlan.amount, 800);
    expect(oldPaying.admissionFee, 0);
  });
}
