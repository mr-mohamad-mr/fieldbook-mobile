import 'package:fieldbook_mobile/util/format.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'formatTime pads',
    () => expect(formatTime(DateTime(2026, 1, 1, 9, 5)), '09:05'),
  );
  test('formatDay uses weekday and month names', () {
    expect(formatDay(DateTime(2026, 12, 9)), 'Wed 9 Dec');
    expect(formatDayLong(DateTime(2026, 12, 9)), 'Wed 9 Dec 2026');
  });
  test(
    'formatRange',
    () => expect(
      formatRange(DateTime(2026, 1, 1, 9), DateTime(2026, 1, 1, 10, 30)),
      '09:00 – 10:30',
    ),
  );
  test('formatMoney', () {
    expect(formatMoney(12345), '123.45');
    expect(formatMoney(5), '0.05');
    expect(formatMoney(0), '0.00');
    expect(formatMoney(-250), '-2.50');
  });
  test('parseMoney accepts common inputs', () {
    expect(parseMoney('12.5'), 1250);
    expect(parseMoney('12'), 1200);
    expect(parseMoney('12,50'), 1250);
    expect(parseMoney(' 0.99 '), 99);
    expect(parseMoney(''), 0);
  });
  test('parseMoney rejects junk', () {
    expect(parseMoney('abc'), isNull);
    expect(parseMoney('-3'), isNull);
    expect(parseMoney('1.234'), isNull);
    expect(parseMoney('1.2.3'), isNull);
  });
  test('formatDuration', () {
    expect(formatDuration(45), '45 min');
    expect(formatDuration(60), '1 h');
    expect(formatDuration(90), '1 h 30 min');
  });
  test('validateEmail', () {
    expect(validateEmail(''), isNull);
    expect(validateEmail(null), isNull);
    expect(validateEmail('a@example.com'), isNull);
    expect(validateEmail('nope'), isNotNull);
    expect(validateEmail('a@b'), isNotNull);
  });
  test('validateRequired', () {
    expect(validateRequired('  ', 'Name'), 'Name is required');
    expect(validateRequired('x'), isNull);
  });
  test('throttledMessage rounds the wait up and handles no header', () {
    const lead = 'Too many failed sign-in attempts.';
    expect(throttledMessage(null), '$lead Try again later.');
    expect(throttledMessage(Duration.zero), '$lead Try again in 1 second.');
    expect(throttledMessage(const Duration(seconds: 30)),
        '$lead Try again in 30 seconds.');
    expect(throttledMessage(const Duration(seconds: 60)),
        '$lead Try again in 1 minute.');
    expect(throttledMessage(const Duration(seconds: 61)),
        '$lead Try again in 2 minutes.');
    expect(throttledMessage(const Duration(minutes: 15)),
        '$lead Try again in 15 minutes.');
  });
}
