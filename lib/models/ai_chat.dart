import 'dart:convert';
import 'dart:math';

enum AiChatRole { user, assistant }

class AiChatConversation {
  const AiChatConversation({
    required this.id,
    required this.userId,
    required this.title,
    required this.createdAt,
    required this.updatedAt,
    this.isSynced = false,
  });

  final String id;
  final String userId;
  final String title;
  final DateTime createdAt;
  final DateTime updatedAt;
  final bool isSynced;

  factory AiChatConversation.fromMap(Map<String, dynamic> map) {
    return AiChatConversation(
      id: _requiredString(map['id'], 'conversation id'),
      userId: map['user_id']?.toString() ?? map['userId']?.toString() ?? '',
      title: map['title']?.toString() ?? 'New chat',
      createdAt: _dateTime(map['created_at'] ?? map['createdAt']),
      updatedAt: _dateTime(map['updated_at'] ?? map['updatedAt']),
      isSynced: map['sync_state'] == 'synced' || map['isSynced'] == true,
    );
  }

  Map<String, Object?> toDatabaseMap() => {
        'id': id,
        'user_id': userId,
        'title': title,
        'created_at': createdAt.toUtc().toIso8601String(),
        'updated_at': updatedAt.toUtc().toIso8601String(),
        'sync_state': isSynced ? 'synced' : 'pending',
      };

  Map<String, Object?> toSyncMap() => {
        'id': id,
        'title': title,
        'createdAt': createdAt.toUtc().toIso8601String(),
        'updatedAt': updatedAt.toUtc().toIso8601String(),
      };
}

class AiChatMessage {
  AiChatMessage({
    required this.id,
    required this.conversationId,
    required this.role,
    required this.content,
    required this.createdAt,
    this.citations = const [],
    this.isSynced = false,
  });

  final String id;
  final String conversationId;
  final AiChatRole role;
  final String content;
  final DateTime createdAt;
  final List<Map<String, dynamic>> citations;
  final bool isSynced;

  factory AiChatMessage.fromMap(Map<String, dynamic> map) {
    final rawRole = map['role']?.toString().toLowerCase();
    final role = AiChatRole.values.where((value) => value.name == rawRole);
    if (role.isEmpty) {
      throw const FormatException('The saved chat message role is invalid.');
    }
    return AiChatMessage(
      id: _requiredString(map['id'], 'message id'),
      conversationId: _requiredString(
        map['conversation_id'] ?? map['conversationId'],
        'conversation id',
      ),
      role: role.first,
      content: _requiredString(map['content'], 'message content'),
      createdAt: _dateTime(map['created_at'] ?? map['createdAt']),
      citations: _citationList(map['citations_json'] ?? map['citations']),
      isSynced: map['sync_state'] == 'synced' || map['isSynced'] == true,
    );
  }

  Map<String, Object?> toDatabaseMap() => {
        'id': id,
        'conversation_id': conversationId,
        'role': role.name,
        'content': content,
        'citations_json': citations.isEmpty ? null : jsonEncode(citations),
        'created_at': createdAt.toUtc().toIso8601String(),
        'sync_state': isSynced ? 'synced' : 'pending',
      };

  Map<String, Object?> toSyncMap() => {
        'id': id,
        'role': role.name,
        'content': content,
        'citations': citations,
        'createdAt': createdAt.toUtc().toIso8601String(),
      };
}

List<Map<String, dynamic>> _citationList(dynamic value) {
  final decoded = value is String ? jsonDecode(value) : value;
  if (decoded is! List) return const [];
  return decoded
      .whereType<Map>()
      .map((citation) => Map<String, dynamic>.from(citation))
      .toList(growable: false);
}

String _requiredString(dynamic value, String field) {
  if (value is String && value.isNotEmpty) return value;
  throw FormatException('The chat $field is missing.');
}

DateTime _dateTime(dynamic value) {
  if (value is DateTime) return value.toUtc();
  if (value is String) {
    final parsed = DateTime.tryParse(value);
    if (parsed != null) return parsed.toUtc();
  }
  throw const FormatException('The saved chat timestamp is invalid.');
}

String newChatUuid() {
  final random = Random.secure();
  final bytes = List<int>.generate(16, (_) => random.nextInt(256));
  bytes[6] = (bytes[6] & 0x0f) | 0x40;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  final hex =
      bytes.map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
      '${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
}
