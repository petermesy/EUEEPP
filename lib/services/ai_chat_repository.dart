import '../models/ai_chat.dart';

abstract interface class AiChatRepository {
  Future<List<AiChatConversation>> getConversations(String userId);

  Future<AiChatConversation> createConversation(String userId);

  Future<List<AiChatMessage>> getMessages({
    required String userId,
    required String conversationId,
  });

  Future<AiChatMessage> sendMessage({
    required String userId,
    required String conversationId,
    required String text,
  });

  Future<void> deleteConversation({
    required String userId,
    required String conversationId,
  });

  Future<int> syncChats(String userId);
}
