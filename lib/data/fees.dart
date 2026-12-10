import 'dart:math' as math;

import '../models/models.dart';

/// Ledger categories for member fees.
const kMonthlyFee = 'Monthly fee';
const kWeeklyFee = 'Weekly fee';
const kAdmissionFee = 'Admission fee';
const feeCategories = {kMonthlyFee, kWeeklyFee, kAdmissionFee};

DateTime dayOf(DateTime d) => DateTime(d.year, d.month, d.day);
DateTime addDays(DateTime d, int n) => DateTime(d.year, d.month, d.day + n);
DateTime monthOf(DateTime d) => DateTime(d.year, d.month, 1);
DateTime nextMonthOf(DateTime d) => DateTime(d.year, d.month + 1, 1);

/// Where one member stands with the club's fees on [today].
///
/// The rules:
/// * Admission comes first. While it is unpaid (and not waived) the regular
///   fee has not started and nothing else is owed.
/// * The regular fee begins on the day admission is paid in full, or on the
///   day they joined when there is no admission fee.
/// * Each plan in the timeline runs from its start until the next plan
///   starts. A period (a month, or a week) belongs to the plan it starts in,
///   and the old plan only charges for periods that end before the new one
///   starts, so a change never charges twice for the same days.
/// * Monthly: this month and last month, matched by the date of a
///   "Monthly fee" payment, as before weekly fees existed.
/// * Weekly: weeks run every 7 days from the plan's start. Every "Weekly fee"
///   payment counts towards the oldest unpaid week, so one payment can cover
///   several weeks, including weeks ahead.
class FeeStatus {
  final Member member;
  final DateTime today;

  /// Admission still to pay. The regular fee waits while this is above 0.
  final int admissionOwed;
  final int admissionPaid;
  final DateTime? admissionPaidOn;

  /// The day the regular fee began. Null while admission is unpaid.
  final DateTime? feesBegin;

  /// When each plan in [Member.plans] takes effect. Null while admission is
  /// unpaid.
  final List<DateTime?> starts;

  /// Unpaid months, oldest first: last month and this month at most.
  final List<DateTime> monthsUnpaid;
  final int monthlyOwed;
  int get monthsOwed => monthsUnpaid.length;

  /// Paid this month's monthly fee.
  final bool paidThisMonth;

  final int weeksOwed, weeklyOwed;

  /// The first unpaid week.
  final DateTime? weeksOwedSince;

  /// Weekly: the last day paid for.
  final DateTime? paidTill;

  /// Weekly: the day the next unpaid week starts.
  final DateTime? nextDue;

  FeeStatus._({
    required this.member,
    required this.today,
    required this.admissionOwed,
    required this.admissionPaid,
    required this.admissionPaidOn,
    required this.feesBegin,
    required this.starts,
    required this.monthsUnpaid,
    required this.monthlyOwed,
    required this.paidThisMonth,
    required this.weeksOwed,
    required this.weeklyOwed,
    required this.weeksOwedSince,
    required this.paidTill,
    required this.nextDue,
  });

  int get owed => admissionOwed + monthlyOwed + weeklyOwed;
  bool get owes => owed > 0;
  bool get admissionDue => admissionOwed > 0;
  bool get overdue => monthsOwed > 1 || weeksOwed > 1;

  /// Index in [Member.plans] of the plan in effect today. Before the fee
  /// begins, the first plan (the one that will start).
  int get currentIndex => _currentIndex(starts, today);

  FeePlan get current => member.plans[currentIndex];
  DateTime? get currentStart => starts[currentIndex];

  /// A change the owner scheduled that hasn't started yet.
  int? get upcomingIndex {
    for (var j = currentIndex + 1; j < starts.length; j++) {
      final s = starts[j];
      if (s != null && s.isAfter(today)) return j;
    }
    return null;
  }

  FeePlan? get upcoming => upcomingIndex == null ? null : member.plans[upcomingIndex!];
  DateTime? get upcomingStart => upcomingIndex == null ? null : starts[upcomingIndex!];

  /// The first day of the next week of the plan in effect today, when it is
  /// weekly: when the week the member is in now ends.
  DateTime? get nextWeekStart {
    final s = currentStart;
    if (s == null || current.period != FeePeriod.weekly) return null;
    return _nextWeek(s, today);
  }
}

/// Works out [m]'s fees on [now] from the club's ledger.
FeeStatus feeStatus(Member m, Iterable<MoneyEntry> entries, DateTime now) {
  final today = dayOf(now);
  final mine = entries.where((e) => e.isIn && !e.voided && e.memberId == m.id).toList()
    ..sort((a, b) => a.date.compareTo(b.date));

  // Admission.
  var admissionPaid = 0;
  DateTime? paidOn;
  for (final e in mine.where((e) => e.category == kAdmissionFee)) {
    admissionPaid += e.amount;
    if (paidOn == null && m.admissionFee > 0 && admissionPaid >= m.admissionFee) paidOn = dayOf(e.date);
  }
  final needsAdmission = m.admissionFee > 0 && !m.admissionWaived;
  final admissionOwed = needsAdmission ? math.max(0, m.admissionFee - admissionPaid) : 0;
  final DateTime? begin = !needsAdmission
      ? dayOf(m.joinedOn)
      : admissionOwed == 0
          ? paidOn
          : null;

  // When each plan starts. A plan can't start before the fee begins.
  final starts = <DateTime?>[
    for (final p in m.plans)
      if (begin == null)
        null
      else if (p.from == null || dayOf(p.from!).isBefore(begin))
        begin
      else
        dayOf(p.from!),
  ];
  DateTime? nextStart(int i) {
    for (var j = i + 1; j < starts.length; j++) {
      if (starts[j] != null) return starts[j];
    }
    return null;
  }

  // Monthly: this month and last month.
  int? monthPlan(DateTime month) {
    final end = nextMonthOf(month);
    for (var i = 0; i < m.plans.length; i++) {
      final p = m.plans[i], s = starts[i];
      if (s == null || p.period != FeePeriod.monthly || p.amount <= 0) continue;
      if (!end.isAfter(s)) continue; // the month is over before the plan starts
      final n = nextStart(i);
      if (n != null && end.isAfter(n)) continue; // the next plan starts before it ends
      return i;
    }
    return null;
  }

  bool paidMonth(DateTime month) => mine.any((e) =>
      e.category == kMonthlyFee && e.date.year == month.year && e.date.month == month.month);

  final thisMonth = monthOf(today), lastMonth = DateTime(today.year, today.month - 1, 1);
  final ti = monthPlan(thisMonth), li = monthPlan(lastMonth);
  final paidThis = ti != null && paidMonth(thisMonth);
  final monthsUnpaid = <DateTime>[];
  var monthlyOwed = 0;
  if (!paidThis) {
    if (li != null && !paidMonth(lastMonth)) {
      monthsUnpaid.add(lastMonth);
      monthlyOwed += m.plans[li].amount;
    }
    if (ti != null) {
      monthsUnpaid.add(thisMonth);
      monthlyOwed += m.plans[ti].amount;
    }
  }

  // Weekly: every week that has started, against everything paid.
  final weeks = <(DateTime, int)>[];
  for (var i = 0; i < m.plans.length; i++) {
    final p = m.plans[i], s = starts[i];
    if (s == null || p.period != FeePeriod.weekly || p.amount <= 0) continue;
    final n = nextStart(i);
    for (var b = s; !b.isAfter(today); b = addDays(b, 7)) {
      if (n != null && addDays(b, 7).isAfter(n)) break;
      weeks.add((b, p.amount));
    }
  }
  final weeklyPaid = mine.where((e) => e.category == kWeeklyFee).fold<int>(0, (a, e) => a + e.amount);
  var credit = weeklyPaid;
  DateTime? paidTill, since;
  var weeksOwed = 0;
  for (final (start, amount) in weeks) {
    if (since == null && credit >= amount) {
      credit -= amount;
      paidTill = addDays(start, 6);
    } else {
      since ??= start;
      weeksOwed++;
    }
  }
  final charged = weeks.fold<int>(0, (a, w) => a + w.$2);
  final weeklyOwed = math.max(0, charged - weeklyPaid);

  // Paid ahead: what is left over covers the weeks to come.
  final ci = _currentIndex(starts, today);
  final cur = m.plans[ci], curStart = starts[ci];
  DateTime? nextDue = since;
  if (since == null && cur.period == FeePeriod.weekly && cur.amount > 0 && curStart != null) {
    var b = _nextWeek(curStart, today);
    final n = nextStart(ci);
    while (credit >= cur.amount && (n == null || !addDays(b, 7).isAfter(n))) {
      credit -= cur.amount;
      paidTill = addDays(b, 6);
      b = addDays(b, 7);
    }
    nextDue = b;
  }

  return FeeStatus._(
    member: m,
    today: today,
    admissionOwed: admissionOwed,
    admissionPaid: admissionPaid,
    admissionPaidOn: paidOn,
    feesBegin: begin,
    starts: starts,
    monthsUnpaid: monthsUnpaid,
    monthlyOwed: monthlyOwed,
    paidThisMonth: paidThis,
    weeksOwed: weeksOwed,
    weeklyOwed: weeklyOwed,
    weeksOwedSince: since,
    paidTill: paidTill,
    nextDue: nextDue,
  );
}

int _currentIndex(List<DateTime?> starts, DateTime today) {
  var i = 0;
  for (var j = 0; j < starts.length; j++) {
    final s = starts[j];
    if (s != null && !s.isAfter(today)) i = j;
  }
  return i;
}

/// The first week of a plan started on [start] that begins after [today].
DateTime _nextWeek(DateTime start, DateTime today) {
  if (start.isAfter(today)) return start;
  final weeks = dayOf(today).difference(start).inDays ~/ 7 + 1;
  return addDays(start, weeks * 7);
}

/// The day a change to a [to] plan starts unless the owner picks another:
/// when the period the member is in now ends, so nobody pays twice for the
/// same days. Monthly plans start on the 1st.
DateTime defaultChangeStart(FeeStatus st, FeePeriod to) {
  final cur = st.current;
  if (st.feesBegin == null || !cur.paying) return st.today;
  if (to == FeePeriod.monthly || cur.period == FeePeriod.monthly) return nextMonthOf(st.today);
  return st.nextWeekStart ?? st.today;
}

/// Puts [plan] into [m]'s timeline. Plans that would start on or after it
/// are replaced (a new change replaces a scheduled one). Before the fee has
/// begun there is no history yet, so the plan simply replaces the first one.
void applyPlan(Member m, FeePlan plan, FeeStatus st) {
  final begin = st.feesBegin;
  final from = plan.from == null ? null : dayOf(plan.from!);
  // Not begun yet, or a change from the very first day: one plan.
  if (begin == null || from == null || !from.isAfter(begin)) {
    m.plans = [FeePlan(plan.period, plan.amount, setOn: plan.setOn)];
    return;
  }
  final keep = [
    for (var i = 0; i < m.plans.length; i++)
      if (st.starts[i]!.isBefore(from)) m.plans[i],
  ];
  if (keep.isEmpty) {
    m.plans = [FeePlan(plan.period, plan.amount, setOn: plan.setOn)];
  } else if (keep.last.period == plan.period && keep.last.amount == plan.amount) {
    m.plans = keep; // no change from what they pay then
  } else {
    m.plans = [...keep, FeePlan(plan.period, plan.amount, from: from, setOn: plan.setOn)];
  }
}

/// Drops a change the owner scheduled that hasn't started yet.
void cancelUpcoming(Member m, FeeStatus st) {
  m.plans = [
    for (var i = 0; i < m.plans.length; i++)
      if (i == 0 || st.starts[i] == null || !st.starts[i]!.isAfter(st.today)) m.plans[i],
  ];
}

/// What [m] still owes after paying [amount] more under [category] today:
/// used to say what a payment covers before it is saved.
FeeStatus afterPaying(Member m, Iterable<MoneyEntry> entries, String category, int amount, DateTime now) {
  final extra = MoneyEntry(
    id: '_preview',
    direction: Direction.inflow,
    amount: amount,
    partyType: PartyType.member,
    memberId: m.id,
    partyName: m.name,
    category: category,
    date: now,
  );
  return feeStatus(m, [...entries, extra], now);
}
