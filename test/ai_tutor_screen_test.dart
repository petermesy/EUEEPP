import 'package:campus_eats/models/ai_chat.dart';
import 'package:campus_eats/models/student.dart';
import 'package:campus_eats/screens/ai_tutor/ai_tutor_screen.dart';
import 'package:campus_eats/services/ai_chat_repository.dart';
import 'package:campus_eats/services/auth_repository.dart';
import 'package:flutter/material.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('sends a prompt handed off from Practice after chat loads',
      (tester) async {
    final repository = _FakeAiChatRepository.withLongConversation();
    String? initialPrompt;
    var requestId = 0;
    late StateSetter updateParent;
    await tester.pumpWidget(
      MaterialApp(
        home: StatefulBuilder(
          builder: (context, setState) {
            updateParent = setState;
            return AiTutorScreen(
              student: const Student(
                id: 'student-1',
                name: 'Student',
                phone: '',
                email: '',
              ),
              repository: repository,
              initialPrompt: initialPrompt,
              initialPromptRequestId: requestId,
            );
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Earlier message 29'), findsOneWidget);

    updateParent(() {
      initialPrompt = 'Photosynthesis\nSubject: Biology';
      requestId += 1;
    });
    await tester.pumpAndSettle();

    expect(repository.sentText, 'Photosynthesis\nSubject: Biology');
    expect(
      find.text('Photosynthesis\nSubject: Biology'),
      findsOneWidget,
    );
    expect(find.text('A vector has magnitude and direction.'), findsOneWidget);
    expect(repository.sentConversationId, isNot('older-conversation'));
    expect(repository.conversations, hasLength(2));
    expect(repository.messages['older-conversation'], hasLength(30));
  });

  testWidgets('new chat keeps previous conversation history available',
      (tester) async {
    final repository = _FakeAiChatRepository.withLongConversation();
    await tester.pumpWidget(
      MaterialApp(
        home: AiTutorScreen(
          student: const Student(
            id: 'student-1',
            name: 'Student',
            phone: '',
            email: '',
          ),
          repository: repository,
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('New chat'));
    await tester.pumpAndSettle();

    expect(find.text('What would you like to learn?'), findsOneWidget);
    expect(repository.conversations, hasLength(2));
    expect(repository.conversations.last.title, 'Earlier chat');
    expect(repository.messages['older-conversation'], hasLength(30));
  });

  testWidgets('deletes a selected conversation and its local messages',
      (tester) async {
    final repository = _FakeAiChatRepository.withLongConversation();
    await tester.pumpWidget(
      MaterialApp(
        home: AiTutorScreen(
          student: const Student(
            id: 'student-1',
            name: 'Student',
            phone: '',
            email: '',
          ),
          repository: repository,
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Delete chat Earlier chat'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();

    expect(repository.conversations, isEmpty);
    expect(repository.messages.containsKey('older-conversation'), isFalse);
    expect(find.text('Chat deleted.'), findsOneWidget);
  });

  testWidgets('student starts a chat, receives an answer, and syncs history',
      (tester) async {
    final repository = _FakeAiChatRepository();
    await tester.pumpWidget(
      MaterialApp(
        home: AiTutorScreen(
          student: const Student(
            id: 'student-1',
            name: 'Student',
            phone: '',
            email: '',
          ),
          repository: repository,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('What would you like to learn?'), findsOneWidget);
    await tester.tap(find.text('New chat'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byType(TextField),
      'Explain how vectors work',
    );
    await tester.tap(find.byTooltip('Send message'));
    await tester.pumpAndSettle();

    expect(find.text('Explain how vectors work'), findsOneWidget);
    expect(find.text('A vector has magnitude and direction.'), findsOneWidget);
    expect(repository.userId, 'student-1');

    await tester.tap(find.text('Sync'));
    await tester.pumpAndSettle();
    expect(find.text('Chat history synced. 1 conversation(s) available.'),
        findsOneWidget);
  });

  testWidgets('sends one-word messages and renders formatted tutor replies',
      (tester) async {
    final repository = _FakeAiChatRepository()
      ..assistantResponse =
          '**Answer:**\n\n- Correct choice: A\n- Because it fits.';
    await tester.pumpWidget(
      MaterialApp(
        home: AiTutorScreen(
          student: const Student(
            id: 'student-1',
            name: 'Student',
            phone: '',
            email: '',
          ),
          repository: repository,
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), 'Hi');
    await tester.tap(find.byTooltip('Send message'));
    await tester.pumpAndSettle();

    expect(repository.sentText, 'Hi');
    expect(find.byType(MarkdownBody), findsOneWidget);
    expect(find.textContaining('**'), findsNothing);
  });

  testWidgets('asks students to shorten passages over 4000 characters',
      (tester) async {
    final repository = _FakeAiChatRepository();
    await tester.pumpWidget(
      MaterialApp(
        home: AiTutorScreen(
          student: const Student(
            id: 'student-1',
            name: 'Student',
            phone: '',
            email: '',
          ),
          repository: repository,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(
        find.byType(TextField), List.filled(4001, 'x').join());
    await tester.tap(find.byTooltip('Send message'));
    await tester.pumpAndSettle();

    expect(find.textContaining('under 4,000 characters'), findsOneWidget);
    expect(repository.sentText, isNull);
  });

  testWidgets('offers full access when a registered student reaches the limit',
      (tester) async {
    final repository = _FakeAiChatRepository()
      ..sendError = const PaidAccessLimitException(
        'Unlock full access to continue.',
      );
    var openedUpgrade = false;
    await tester.pumpWidget(
      MaterialApp(
        home: AiTutorScreen(
          student: const Student(
            id: 'student-1',
            name: 'Student',
            phone: '',
            email: '',
          ),
          repository: repository,
          onUnlockAccess: () => openedUpgrade = true,
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), 'Explain this question');
    await tester.tap(find.byTooltip('Send message'));
    await tester.pumpAndSettle();

    expect(find.text('Upgrade to Full Access'), findsOneWidget);
    await tester.tap(find.text('Upgrade to Full Access'));
    expect(openedUpgrade, isTrue);
  });

  testWidgets('can jump to latest message and sending returns to latest',
      (tester) async {
    final repository = _FakeAiChatRepository.withLongConversation();
    await tester.pumpWidget(
      MaterialApp(
        home: AiTutorScreen(
          student: const Student(
            id: 'student-1',
            name: 'Student',
            phone: '',
            email: '',
          ),
          repository: repository,
        ),
      ),
    );
    await tester.pumpAndSettle();

    final messages = find.byKey(const ValueKey('chat-messages'));
    await tester.drag(messages, const Offset(0, 1000));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('jump-to-latest')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('jump-to-latest')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('jump-to-latest')), findsNothing);

    await tester.drag(messages, const Offset(0, 1000));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('jump-to-latest')), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'Explain the latest topic');
    await tester.tap(find.byTooltip('Send message'));
    await tester.pumpAndSettle();
    expect(find.text('A vector has magnitude and direction.'), findsOneWidget);
    expect(find.byKey(const ValueKey('jump-to-latest')), findsNothing);
  });
}

class _FakeAiChatRepository implements AiChatRepository {
  final List<AiChatConversation> conversations = [];
  final Map<String, List<AiChatMessage>> messages = {};
  String? userId;
  String? sentText;
  String? sentConversationId;
  String assistantResponse = 'A vector has magnitude and direction.';
  Object? sendError;
  int _nextId = 0;

  _FakeAiChatRepository();

  _FakeAiChatRepository.withLongConversation() {
    final now = DateTime.utc(2026, 12, 9);
    const conversationId = 'older-conversation';
    conversations.add(AiChatConversation(
      id: conversationId,
      userId: 'student-1',
      title: 'Earlier chat',
      createdAt: now,
      updatedAt: now,
    ));
    messages[conversationId] = List.generate(
      30,
      (index) => AiChatMessage(
        id: 'old-message-$index',
        conversationId: conversationId,
        role: index.isEven ? AiChatRole.user : AiChatRole.assistant,
        content: 'Earlier message $index',
        createdAt: now.add(Duration(seconds: index)),
      ),
    );
  }

  @override
  Future<List<AiChatConversation>> getConversations(String userId) async {
    this.userId = userId;
    return [...conversations];
  }

  @override
  Future<AiChatConversation> createConversation(String userId) async {
    this.userId = userId;
    final now = DateTime.utc(2026, 12, 9);
    final conversation = AiChatConversation(
      id: 'conversation-${_nextId++}',
      userId: userId,
      title: 'New chat',
      createdAt: now,
      updatedAt: now,
    );
    conversations.insert(0, conversation);
    messages[conversation.id] = [];
    return conversation;
  }

  @override
  Future<List<AiChatMessage>> getMessages({
    required String userId,
    required String conversationId,
  }) async {
    this.userId = userId;
    return [...messages[conversationId] ?? []];
  }

  @override
  Future<AiChatMessage> sendMessage({
    required String userId,
    required String conversationId,
    required String text,
  }) async {
    this.userId = userId;
    sentText = text;
    sentConversationId = conversationId;
    if (sendError case final error?) throw error;
    final now = DateTime.utc(2026, 12, 9);
    final conversationMessages = messages[conversationId]!;
    conversationMessages
      ..add(AiChatMessage(
        id: 'message-${_nextId++}',
        conversationId: conversationId,
        role: AiChatRole.user,
        content: text,
        createdAt: now,
      ))
      ..add(AiChatMessage(
        id: 'message-${_nextId++}',
        conversationId: conversationId,
        role: AiChatRole.assistant,
        content: assistantResponse,
        createdAt: now.add(const Duration(seconds: 1)),
      ));
    return conversationMessages.last;
  }

  @override
  Future<void> deleteConversation({
    required String userId,
    required String conversationId,
  }) async {
    conversations
        .removeWhere((conversation) => conversation.id == conversationId);
    messages.remove(conversationId);
  }

  @override
  Future<int> syncChats(String userId) async {
    this.userId = userId;
    return conversations.length;
  }
}
