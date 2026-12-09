import 'models.dart';

/// Calendar day key (year, month, day) in a fixed UTC offset.
DateTime dayKey(DateTime t, Duration utcOffset) {
  final l = t.toUtc().add(utcOffset);
  return DateTime.utc(l.year, l.month, l.day);
}

/// Groups jobs by the day they start, sorted by start time within a day.
Map<DateTime, List<Job>> groupByDay(Iterable<Job> jobs,
    {Duration utcOffset = Duration.zero}) {
  final out = <DateTime, List<Job>>{};
  for (final j in jobs) {
    out.putIfAbsent(dayKey(j.startsAt, utcOffset), () => []).add(j);
  }
  for (final l in out.values) {
    l.sort((a, b) => a.startsAt.compareTo(b.startsAt));
  }
  return Map.fromEntries(
      out.entries.toList()..sort((a, b) => a.key.compareTo(b.key)));
}

/// Active jobs overlapping the half-open slot [start, end).
List<Job> conflictsFor(DateTime start, DateTime end, Iterable<Job> jobs,
        {String? excludeId}) =>
    jobs
        .where((j) =>
            j.status.isActive &&
            j.id != excludeId &&
            j.startsAt.isBefore(end.toUtc()) &&
            start.toUtc().isBefore(j.endsAt))
        .toList();

/// Pairs of active jobs that overlap each other.
List<(Job, Job)> overlappingPairs(Iterable<Job> jobs) {
  final active = jobs.where((j) => j.status.isActive).toList()
    ..sort((a, b) => a.startsAt.compareTo(b.startsAt));
  final out = <(Job, Job)>[];
  for (var i = 0; i < active.length; i++) {
    for (var k = i + 1;
        k < active.length && active[k].startsAt.isBefore(active[i].endsAt);
        k++) {
      out.add((active[i], active[k]));
    }
  }
  return out;
}

class TimeSlot {
  const TimeSlot(this.start, this.end);
  final DateTime start, end;
  @override
  bool operator ==(Object other) =>
      other is TimeSlot && other.start == start && other.end == end;
  @override
  int get hashCode => Object.hash(start, end);
  @override
  String toString() => 'TimeSlot($start - $end)';
}

/// Free slots of [duration] on [day] between [workStartHour] and [workEndHour] (local to
/// [utcOffset]), stepping every [step].
List<TimeSlot> freeSlots(
  DateTime day,
  Iterable<Job> jobs,
  Duration duration, {
  Duration utcOffset = Duration.zero,
  int workStartHour = 9,
  int workEndHour = 17,
  Duration step = const Duration(minutes: 30),
}) {
  final base = DateTime.utc(day.year, day.month, day.day).subtract(utcOffset);
  final open = base.add(Duration(hours: workStartHour));
  final close = base.add(Duration(hours: workEndHour));
  final out = <TimeSlot>[];
  for (var s = open; !s.add(duration).isAfter(close); s = s.add(step)) {
    final e = s.add(duration);
    if (conflictsFor(s, e, jobs).isEmpty) out.add(TimeSlot(s, e));
  }
  return out;
}
