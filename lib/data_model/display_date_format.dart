const _weekdays = [
  'Monday',
  'Tuesday',
  'Wednesday',
  'Thursday',
  'Friday',
  'Saturday',
  'Sunday',
];
const _months = [
  'January',
  'February',
  'March',
  'April',
  'May',
  'June',
  'July',
  'August',
  'September',
  'October',
  'November',
  'December',
];

/// Date shown under the clock on this screen. Keep the existing long date in
/// standby and the shorter, year-bearing version while a track is playing.
enum DisplayDateFormat {
  dayMonth,
  monthDay,
  numericDayFirst,
  numericMonthFirst,
  iso;

  // Use a day above 12 so the order is unambiguous in the picker.
  String get example => _date(DateTime(2026, 9, 29), compact: true);

  String format(DateTime date, {required bool compact}) {
    final weekday = _weekdays[date.weekday - 1];
    final prefix = compact ? weekday.substring(0, 3) : '$weekday,';
    return '$prefix ${_date(date, compact: compact)}';
  }

  String _date(DateTime date, {required bool compact}) {
    final name = _months[date.month - 1];
    final day = date.day.toString().padLeft(2, '0');
    final month = date.month.toString().padLeft(2, '0');
    final year = date.year;
    return switch (this) {
      dayMonth =>
        compact
            ? '${date.day} ${name.substring(0, 3)} $year'
            : '${date.day} $name',
      monthDay =>
        compact
            ? '${name.substring(0, 3)} ${date.day}, $year'
            : '$name ${date.day}',
      numericDayFirst => '$day/$month/$year',
      numericMonthFirst => '$month/$day/$year',
      iso => '$year-$month-$day',
    };
  }
}
