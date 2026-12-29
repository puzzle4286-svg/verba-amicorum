import 'crypto.dart';

/// An opened letter. Once opened it is saved only on this device; the server
/// deletes its copy as soon as the app confirms it has it.
class Letter {
  const Letter({
    required this.id,
    required this.openedAt,
    required this.receivedAt,
    this.content,
  });

  factory Letter.fromJson(Map<String, dynamic> j) => Letter(
    id: j['id'] as int,
    openedAt: DateTime.fromMillisecondsSinceEpoch(j['openedAt'] as int),
    receivedAt: DateTime.fromMillisecondsSinceEpoch(j['receivedAt'] as int),
    content: j['message'] == null
        ? null
        : LetterContent(message: j['message'] as String, name: j['name'] as String? ?? ''),
  );

  final int id;
  final DateTime openedAt;
  final DateTime receivedAt;

  /// Null when the letter could not be decrypted.
  final LetterContent? content;

  Map<String, dynamic> toJson() => {
    'id': id,
    'openedAt': openedAt.millisecondsSinceEpoch,
    'receivedAt': receivedAt.millisecondsSinceEpoch,
    'message': content?.message,
    'name': content?.name,
  };
}
