import 'crypto.dart';

/// Days since 1970-01-01 in the device's local time. The server hands out one of these per letter.
int dayIndexOf(DateTime t) {
  final local = t.millisecondsSinceEpoch + t.timeZoneOffset.inMilliseconds;
  return (local / Duration.millisecondsPerDay).floor();
}

/// Midday, local time, on the day numbered [day] (see [dayIndexOf]).
DateTime dateOfDay(int day) {
  final d = DateTime.utc(1970).add(Duration(days: day));
  return DateTime(d.year, d.month, d.day, 12);
}

/// A letter saved on this device. Every device downloads all the letters the server holds for the
/// week, then opens one a day from them. Opened letters stay here for good.
class Letter {
  const Letter({
    required this.id,
    required this.receivedAt,
    this.openedAt,
    this.revealDay = 0,
    this.content,
  });

  factory Letter.fromJson(Map<String, dynamic> j) => Letter(
    id: j['id'] as int,
    openedAt: j['openedAt'] == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(j['openedAt'] as int),
    receivedAt: DateTime.fromMillisecondsSinceEpoch(j['receivedAt'] as int),
    revealDay: j['revealDay'] as int? ?? 0,
    content: j['message'] == null
        ? null
        : LetterContent(
            message: j['message'] as String,
            name: j['name'] as String? ?? '',
          ),
  );

  /// The server's id, or a negative number for a letter imported from a file.
  final int id;
  final DateTime receivedAt;

  /// Null until the letter is opened.
  final DateTime? openedAt;

  /// The local day (see [dayIndexOf]) this letter may be opened. At most one letter a day.
  final int revealDay;

  /// Null when the letter could not be decrypted.
  final LetterContent? content;

  bool get opened => openedAt != null;

  Letter markOpened(DateTime at) => Letter(
    id: id,
    receivedAt: receivedAt,
    openedAt: at,
    revealDay: revealDay,
    content: content,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'openedAt': openedAt?.millisecondsSinceEpoch,
    'receivedAt': receivedAt.millisecondsSinceEpoch,
    'revealDay': revealDay,
    'message': content?.message,
    'name': content?.name,
  };
}
