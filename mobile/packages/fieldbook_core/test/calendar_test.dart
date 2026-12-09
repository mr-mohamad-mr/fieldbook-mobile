import 'package:fieldbook_core/fieldbook_core.dart';
import 'package:test/test.dart';

Job job(String id, DateTime start, int minutes,
        {JobStatus st = JobStatus.scheduled}) =>
    Job(
        id: id,
        customerId: 'c',
        serviceId: 's',
        status: st,
        startsAt: start,
        endsAt: start.add(Duration(minutes: minutes)),
        version: 1);

void main() {
  final d = DateTime.utc(2026, 12, 10);

  test(
      'dayKey applies the offset (Tehran +03:30 pushes late UTC into the next day)',
      () {
    const tehran = Duration(hours: 3, minutes: 30);
    expect(dayKey(DateTime.utc(2026, 12, 10, 20, 29), tehran),
        DateTime.utc(2026, 12, 10));
    expect(dayKey(DateTime.utc(2026, 12, 10, 20, 30), tehran),
        DateTime.utc(2026, 12, 11));
    expect(dayKey(DateTime.utc(2026, 12, 10, 1), const Duration(hours: -5)),
        DateTime.utc(2026, 12, 9));
  });

  test('groupByDay sorts days and jobs', () {
    final g = groupByDay([
      job('c', d.add(const Duration(days: 1, hours: 8)), 30),
      job('b', d.add(const Duration(hours: 11)), 30),
      job('a', d.add(const Duration(hours: 9)), 30),
    ]);
    expect(g.keys.toList(), [d, d.add(const Duration(days: 1))]);
    expect(g[d]!.map((j) => j.id), ['a', 'b']);
  });

  test(
      'groupByDay on empty input', () => expect(groupByDay(const []), isEmpty));

  test('conflictsFor is half-open and skips terminal and excluded jobs', () {
    final a = job('a', d.add(const Duration(hours: 9)), 60);
    final cancelled =
        job('x', d.add(const Duration(hours: 9)), 60, st: JobStatus.cancelled);
    final nineThirty = d.add(const Duration(hours: 9, minutes: 30));
    expect(
        conflictsFor(nineThirty, nineThirty.add(const Duration(hours: 1)),
            [a, cancelled]).map((j) => j.id),
        ['a']);
    expect(
        conflictsFor(d.add(const Duration(hours: 10)),
            d.add(const Duration(hours: 11)), [a]),
        isEmpty);
    expect(
        conflictsFor(d.add(const Duration(hours: 8)),
            d.add(const Duration(hours: 9)), [a]),
        isEmpty);
    expect(
        conflictsFor(nineThirty, nineThirty.add(const Duration(hours: 1)), [a],
            excludeId: 'a'),
        isEmpty);
  });

  test('overlappingPairs finds each clashing pair once', () {
    final a = job('a', d.add(const Duration(hours: 9)), 120);
    final b = job('b', d.add(const Duration(hours: 10)), 60);
    final c = job('c', d.add(const Duration(hours: 10, minutes: 30)), 60);
    final e = job('e', d.add(const Duration(hours: 15)), 60);
    final pairs = overlappingPairs([e, c, b, a])
        .map((p) => '${p.$1.id}${p.$2.id}')
        .toSet();
    expect(pairs, {'ab', 'ac', 'bc'});
  });

  test('freeSlots fills the working day when empty', () {
    final s = freeSlots(d, const [], const Duration(hours: 2));
    expect(s.first.start, DateTime.utc(2026, 12, 10, 9));
    expect(s.last.end, DateTime.utc(2026, 12, 10, 17));
    expect(s, hasLength(13));
  });

  test('freeSlots skips booked time', () {
    final s = freeSlots(d, [job('a', d.add(const Duration(hours: 10)), 60)],
        const Duration(hours: 1));
    final starts = s.map((x) => x.start.hour * 60 + x.start.minute).toList();
    expect(starts, isNot(contains(9 * 60 + 30)));
    expect(starts, isNot(contains(10 * 60)));
    expect(starts, isNot(contains(10 * 60 + 30)));
    expect(starts, contains(9 * 60));
    expect(starts, contains(11 * 60));
  });

  test('freeSlots honours the offset', () {
    const tehran = Duration(hours: 3, minutes: 30);
    final s = freeSlots(d, const [], const Duration(hours: 1),
        utcOffset: tehran, workStartHour: 9, workEndHour: 10);
    expect(s.single.start, DateTime.utc(2026, 12, 10, 5, 30));
  });

  test('freeSlots is empty when the duration exceeds the day', () {
    expect(freeSlots(d, const [], const Duration(hours: 9)), isEmpty);
  });

  test('TimeSlot equality', () {
    expect(TimeSlot(d, d), TimeSlot(d, d));
    expect(TimeSlot(d, d) == TimeSlot(d, d.add(const Duration(minutes: 1))),
        isFalse);
  });
}
