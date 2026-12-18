const _months = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];
const _weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

String two(int n) => n.toString().padLeft(2, '0');

String formatTime(DateTime t) => '${two(t.hour)}:${two(t.minute)}';

String formatDay(DateTime d) =>
    '${_weekdays[d.weekday - 1]} ${d.day} ${_months[d.month - 1]}';

String formatDayLong(DateTime d) => '${formatDay(d)} ${d.year}';

String formatRange(DateTime start, DateTime end) =>
    '${formatTime(start)} – ${formatTime(end)}';

String formatDateTime(DateTime t) => '${formatDay(t)}, ${formatTime(t)}';

/// 12345 -> "123.45"
String formatMoney(int cents) {
  final sign = cents < 0 ? '-' : '';
  final abs = cents.abs();
  return '$sign${abs ~/ 100}.${two(abs % 100)}';
}

/// "12.5" / "12" / "12,50" -> cents, or null when it is not a valid non-negative amount.
int? parseMoney(String input) {
  final s = input.trim().replaceAll(',', '.');
  if (s.isEmpty) return 0;
  final m = RegExp(r'^(\d+)(?:\.(\d{1,2}))?$').firstMatch(s);
  if (m == null) return null;
  final whole = int.parse(m.group(1)!);
  final frac = (m.group(2) ?? '').padRight(2, '0');
  return whole * 100 + int.parse(frac.isEmpty ? '0' : frac);
}

String formatDuration(int minutes) {
  final h = minutes ~/ 60, m = minutes % 60;
  if (h == 0) return '$m min';
  if (m == 0) return '$h h';
  return '$h h $m min';
}

String? validateEmail(String? v) {
  final s = (v ?? '').trim();
  if (s.isEmpty) return null;
  return RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(s)
      ? null
      : 'Enter a valid email';
}

String? validateRequired(String? v, [String label = 'This field']) =>
    (v ?? '').trim().isEmpty ? '$label is required' : null;

/// Offset of the device's local zone at [t].
Duration localOffset(DateTime t) => t.toLocal().timeZoneOffset;

/// Message for a sign-in the server throttled (HTTP 429), using its
/// Retry-After wait when it sent one.
String throttledMessage(Duration? wait) {
  const lead = 'Too many failed sign-in attempts.';
  if (wait == null) return '$lead Try again later.';
  final seconds = wait.inSeconds;
  if (seconds < 60) {
    final s = seconds < 1 ? 1 : seconds;
    return '$lead Try again in $s second${s == 1 ? '' : 's'}.';
  }
  final minutes = (seconds + 59) ~/ 60; // round up: never promise too early
  return '$lead Try again in $minutes minute${minutes == 1 ? '' : 's'}.';
}
