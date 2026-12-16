import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';

import '../../config/app_theme.dart';
import '../../models/ai_chat.dart';
import '../../models/student.dart';
import '../../services/ai_chat_repository.dart';
import '../../services/auth_repository.dart';

class AiTutorScreen extends StatefulWidget {
  const AiTutorScreen({
    super.key,
    required this.student,
    required this.repository,
    this.initialPrompt,
    this.initialPromptRequestId = 0,
    this.isGuest = false,
    this.isLimitedAccess = false,
    this.dailyQuestionLimit = 3,
    this.onCreateAccount,
    this.onUnlockAccess,
  });

  final Student student;
  final AiChatRepository? repository;
  final String? initialPrompt;
  final int initialPromptRequestId;
  final bool isGuest;
  final bool isLimitedAccess;
  final int dailyQuestionLimit;
  final VoidCallback? onCreateAccount;
  final VoidCallback? onUnlockAccess;

  @override
  State<AiTutorScreen> createState() => _AiTutorScreenState();
}

class _AiTutorScreenState extends State<AiTutorScreen> {
  final _messageController = TextEditingController();
  final _scrollController = ScrollController();
  List<AiChatConversation> _conversations = [];
  List<AiChatMessage> _messages = [];
  String? _selectedConversationId;
  String? _error;
  bool _loading = true;
  bool _sending = false;
  bool _syncing = false;
  bool _showConversations = false;
  bool _showLatestButton = false;
  bool _paidLimitReached = false;
  bool _guestLimitReached = false;
  final Set<String> _deletingConversationIds = {};
  String? _pendingInitialPrompt;

  String get _userId => widget.student.localUserKey;
  AiChatConversation? get _selectedConversation {
    for (final conversation in _conversations) {
      if (conversation.id == _selectedConversationId) return conversation;
    }
    return null;
  }

  @override
  void initState() {
    super.initState();
    _pendingInitialPrompt = widget.initialPrompt?.trim();
    _scrollController.addListener(_handleScroll);
    unawaited(_loadConversations());
  }

  @override
  void didUpdateWidget(covariant AiTutorScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialPromptRequestId != oldWidget.initialPromptRequestId) {
      _pendingInitialPrompt = widget.initialPrompt?.trim();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _sendPendingInitialPrompt();
      });
    }
  }

  @override
  void dispose() {
    _messageController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _loadConversations({String? preferredId}) async {
    final repository = widget.repository;
    if (repository == null || _userId.isEmpty) {
      setState(() {
        _loading = false;
        _error = 'AI chat is unavailable until your account is connected.';
      });
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final conversations = await repository.getConversations(_userId);
      if (!mounted) return;
      final selectedId = preferredId ??
          (_selectedConversationId != null &&
                  conversations
                      .any((item) => item.id == _selectedConversationId)
              ? _selectedConversationId
              : conversations.isNotEmpty
                  ? conversations.first.id
                  : null);
      final messages = selectedId == null
          ? <AiChatMessage>[]
          : await repository.getMessages(
              userId: _userId,
              conversationId: selectedId,
            );
      if (!mounted) return;
      setState(() {
        _conversations = conversations;
        _selectedConversationId = selectedId;
        _messages = messages;
      });
      _scrollToBottom();
    } catch (error) {
      if (mounted) setState(() => _error = _errorText(error));
    } finally {
      if (mounted) {
        setState(() => _loading = false);
        _sendPendingInitialPrompt();
      }
    }
  }

  void _sendPendingInitialPrompt() {
    final prompt = _pendingInitialPrompt;
    if (prompt == null ||
        prompt.isEmpty ||
        _loading ||
        _sending ||
        widget.repository == null) {
      return;
    }
    _pendingInitialPrompt = null;
    setState(() {
      _selectedConversationId = null;
      _messages = [];
      _showLatestButton = false;
    });
    _messageController.text = prompt;
    unawaited(_send());
  }

  Future<void> _selectConversation(AiChatConversation conversation) async {
    if (_selectedConversationId == conversation.id) return;
    setState(() {
      _selectedConversationId = conversation.id;
      _messages = [];
      _showConversations = false;
      _loading = true;
      _error = null;
    });
    try {
      final messages = await widget.repository!.getMessages(
        userId: _userId,
        conversationId: conversation.id,
      );
      if (mounted) {
        setState(() => _messages = messages);
        _scrollToBottom();
      }
    } catch (error) {
      if (mounted) setState(() => _error = _errorText(error));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _newConversation() async {
    final repository = widget.repository;
    if (repository == null) return;
    try {
      final conversation = await repository.createConversation(_userId);
      if (!mounted) return;
      setState(() {
        _conversations = [conversation, ..._conversations];
        _selectedConversationId = conversation.id;
        _messages = [];
        _error = null;
        _showConversations = false;
      });
    } catch (error) {
      if (mounted) setState(() => _error = _errorText(error));
    }
  }

  Future<void> _deleteConversation(AiChatConversation conversation) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Delete chat?'),
        content: Text(
          'Delete "${conversation.title}" and its messages from your chat history?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true || widget.repository == null) return;

    setState(() => _deletingConversationIds.add(conversation.id));
    try {
      await widget.repository!.deleteConversation(
        userId: _userId,
        conversationId: conversation.id,
      );
      if (!mounted) return;
      setState(() {
        _conversations.removeWhere((item) => item.id == conversation.id);
        if (_selectedConversationId == conversation.id) {
          _selectedConversationId = null;
          _messages = [];
          _showLatestButton = false;
        }
      });

      if (!widget.isGuest) {
        try {
          await widget.repository!.syncChats(_userId);
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('Chat deleted.')),
            );
          }
        } catch (error) {
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(
                  'Chat deleted on this device, but sync failed: ${_errorText(error)}',
                ),
              ),
            );
          }
        }
      } else if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Chat deleted from this device.')),
        );
      }
    } catch (error) {
      if (mounted) setState(() => _error = _errorText(error));
    } finally {
      if (mounted) {
        setState(() => _deletingConversationIds.remove(conversation.id));
      }
    }
  }

  Future<void> _send() async {
    final text = _messageController.text.trim();
    final repository = widget.repository;
    if (_sending || text.isEmpty || repository == null) return;
    if (text.length > 4000) {
      setState(() {
        _error =
            'Keep each question or textbook passage under 4,000 characters.';
      });
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      _sending = true;
      _error = null;
      _paidLimitReached = false;
      _guestLimitReached = false;
    });
    _messageController.clear();
    _scrollToBottom();
    try {
      var conversation = _selectedConversation;
      if (conversation == null) {
        final created = await repository.createConversation(_userId);
        if (!mounted) return;
        setState(() {
          _selectedConversationId = created.id;
          _conversations = [created, ..._conversations];
        });
        conversation = created;
      }
      final activeConversation = conversation;
      await repository.sendMessage(
        userId: _userId,
        conversationId: activeConversation.id,
        text: text,
      );
      if (!mounted) return;
      await _loadConversations(preferredId: activeConversation.id);
    } catch (error) {
      if (!mounted) return;
      await _loadConversations(preferredId: _selectedConversationId);
      if (mounted) {
        setState(() {
          _error = _errorText(error);
          _paidLimitReached = error is PaidAccessLimitException;
          _guestLimitReached = error is GuestDailyLimitException;
        });
      }
    } finally {
      if (mounted) {
        setState(() => _sending = false);
        _sendPendingInitialPrompt();
      }
    }
  }

  Future<void> _sync() async {
    final repository = widget.repository;
    if (_syncing || repository == null) return;
    setState(() {
      _syncing = true;
      _error = null;
    });
    try {
      final count = await repository.syncChats(_userId);
      await _loadConversations(preferredId: _selectedConversationId);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content:
              Text('Chat history synced. $count conversation(s) available.'),
        ),
      );
    } catch (error) {
      if (mounted) {
        setState(
            () => _error = 'Could not sync chat history: ${_errorText(error)}');
      }
    } finally {
      if (mounted) setState(() => _syncing = false);
    }
  }

  String _errorText(Object error) =>
      error.toString().replaceFirst(RegExp(r'^Exception: '), '');

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollController.hasClients) {
        _scrollController.animateTo(
          _scrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOut,
        );
      }
    });
  }

  void _handleScroll() {
    if (!_scrollController.hasClients) return;
    final position = _scrollController.position;
    final showButton = position.maxScrollExtent - position.pixels > 120;
    if (showButton != _showLatestButton && mounted) {
      setState(() => _showLatestButton = showButton);
    }
  }

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 760;
    return Scaffold(
      backgroundColor: const Color(0xFFF6F8F6),
      appBar: AppBar(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.white,
        leading: wide
            ? null
            : IconButton(
                tooltip: 'Chat history',
                onPressed: () => setState(
                  () => _showConversations = !_showConversations,
                ),
                icon: const Icon(Icons.menu_rounded),
              ),
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'AI Tutor',
              style: TextStyle(fontWeight: FontWeight.w800, fontSize: 18),
            ),
            Text(
              widget.isGuest || widget.isLimitedAccess
                  ? '${widget.dailyQuestionLimit} free AI questions each day'
                  : 'Ask about exams or textbook passages',
              style: TextStyle(fontSize: 11, color: AppTheme.muted),
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'New chat',
            onPressed: _sending ? null : _newConversation,
            icon: const Icon(Icons.add_comment_outlined),
          ),
          if (!widget.isGuest)
            TextButton.icon(
              onPressed: _syncing ? null : _sync,
              icon: _syncing
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.sync_rounded, size: 19),
              label: Text(_syncing ? 'Syncing' : 'Sync'),
            ),
          const SizedBox(width: 8),
        ],
      ),
      body: widget.repository == null
          ? const _EmptyState(
              icon: Icons.cloud_off_rounded,
              title: 'AI chat unavailable',
              message:
                  'Connect the authenticated chat service to start studying.',
            )
          : wide
              ? Row(
                  children: [
                    SizedBox(width: 290, child: _conversationPanel()),
                    const VerticalDivider(width: 1, thickness: 1),
                    Expanded(child: _chatPanel()),
                  ],
                )
              : Stack(
                  children: [
                    _chatPanel(),
                    if (_showConversations)
                      Positioned.fill(
                        child: Row(
                          children: [
                            SizedBox(
                              width: MediaQuery.sizeOf(context).width * 0.82,
                              child: _conversationPanel(),
                            ),
                            Expanded(
                              child: GestureDetector(
                                onTap: () => setState(
                                  () => _showConversations = false,
                                ),
                                child: Container(
                                  color: Colors.black26,
                                  alignment: Alignment.topRight,
                                  child: const SizedBox.expand(),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
    );
  }

  Widget _conversationPanel() {
    return Container(
      color: Colors.white,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 14, 14, 8),
            child: SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: _newConversation,
                icon: const Icon(Icons.add_rounded),
                label: const Text('New chat'),
                style: FilledButton.styleFrom(
                  backgroundColor: AppTheme.green,
                  padding: const EdgeInsets.symmetric(vertical: 13),
                ),
              ),
            ),
          ),
          const Padding(
            padding: EdgeInsets.fromLTRB(18, 12, 12, 8),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                'YOUR CHATS',
                style: TextStyle(
                  color: AppTheme.muted,
                  fontSize: 10,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 1,
                ),
              ),
            ),
          ),
          Expanded(
            child: _loading && _conversations.isEmpty
                ? const Center(child: CircularProgressIndicator())
                : _conversations.isEmpty
                    ? const Padding(
                        padding: EdgeInsets.all(20),
                        child: Text(
                          'Your conversations will appear here.',
                          style: TextStyle(color: AppTheme.muted, fontSize: 13),
                          textAlign: TextAlign.center,
                        ),
                      )
                    : ListView.builder(
                        itemCount: _conversations.length,
                        itemBuilder: (context, index) {
                          final conversation = _conversations[index];
                          final selected =
                              conversation.id == _selectedConversationId;
                          return Material(
                            color: Colors.transparent,
                            child: ListTile(
                              selected: selected,
                              selectedTileColor: const Color(0xFFEAF4EF),
                              leading: Icon(
                                Icons.chat_bubble_outline_rounded,
                                color:
                                    selected ? AppTheme.green : AppTheme.muted,
                                size: 19,
                              ),
                              title: Text(
                                conversation.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              subtitle: Text(
                                conversation.isSynced
                                    ? 'Synced'
                                    : 'On this device',
                                style: const TextStyle(fontSize: 10),
                              ),
                              trailing: IconButton(
                                key: ValueKey(
                                  'delete-chat-${conversation.id}',
                                ),
                                tooltip: 'Delete chat ${conversation.title}',
                                onPressed: _deletingConversationIds.contains(
                                  conversation.id,
                                )
                                    ? null
                                    : () => _deleteConversation(conversation),
                                icon: _deletingConversationIds.contains(
                                  conversation.id,
                                )
                                    ? const SizedBox(
                                        height: 18,
                                        width: 18,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                        ),
                                      )
                                    : const Icon(
                                        Icons.delete_outline_rounded,
                                        size: 20,
                                      ),
                              ),
                              onTap: () => _selectConversation(conversation),
                            ),
                          );
                        },
                      ),
          ),
        ],
      ),
    );
  }

  Widget _chatPanel() {
    return Column(
      children: [
        if (_error != null)
          Container(
            width: double.infinity,
            margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: const Color(0xFFFFF1ED),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Text(
              _error!,
              style: const TextStyle(color: Color(0xFF9B3D25), fontSize: 13),
            ),
          ),
        if (_paidLimitReached && widget.onUnlockAccess != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
            child: Align(
              alignment: Alignment.centerLeft,
              child: FilledButton.icon(
                onPressed: widget.onUnlockAccess,
                icon: const Icon(Icons.lock_open_rounded),
                label: const Text('Upgrade to Full Access'),
              ),
            ),
          ),
        if (_guestLimitReached && widget.onCreateAccount != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
            child: Align(
              alignment: Alignment.centerLeft,
              child: FilledButton.icon(
                onPressed: widget.onCreateAccount,
                icon: const Icon(Icons.person_add_alt_1_rounded),
                label: const Text('Create an account to continue'),
              ),
            ),
          ),
        Expanded(
          child: _loading
              ? const Center(child: CircularProgressIndicator())
              : _messages.isEmpty
                  ? const _EmptyState(
                      icon: Icons.auto_awesome_rounded,
                      title: 'What would you like to learn?',
                      message:
                          'Ask about an exam question or textbook passage. When no reviewed question matches, the tutor can explain using general subject knowledge.',
                    )
                  : Stack(
                      children: [
                        ListView.builder(
                          key: const ValueKey('chat-messages'),
                          controller: _scrollController,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 18,
                            vertical: 22,
                          ),
                          itemCount: _messages.length + (_sending ? 1 : 0),
                          itemBuilder: (context, index) {
                            if (_sending && index == _messages.length) {
                              return const _TypingIndicator();
                            }
                            return _MessageBubble(message: _messages[index]);
                          },
                        ),
                        if (_showLatestButton)
                          Positioned(
                            right: 18,
                            bottom: 16,
                            child: FloatingActionButton.small(
                              key: const ValueKey('jump-to-latest'),
                              tooltip: 'Go to latest message',
                              onPressed: _scrollToBottom,
                              child: const Icon(Icons.arrow_downward_rounded),
                            ),
                          ),
                      ],
                    ),
        ),
        _composer(),
      ],
    );
  }

  Widget _composer() {
    return Container(
      color: Colors.white,
      padding: EdgeInsets.fromLTRB(
        14,
        12,
        14,
        12 + MediaQuery.paddingOf(context).bottom,
      ),
      child: SafeArea(
        top: false,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Expanded(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 140),
                child: TextField(
                  controller: _messageController,
                  enabled: !_sending,
                  minLines: 1,
                  maxLines: 5,
                  textCapitalization: TextCapitalization.sentences,
                  onSubmitted: (_) => _send(),
                  decoration: InputDecoration(
                    hintText: 'Ask your tutor a question...',
                    filled: true,
                    fillColor: const Color(0xFFF5F7F5),
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 13,
                    ),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(22),
                      borderSide: BorderSide.none,
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 9),
            IconButton.filled(
              tooltip: 'Send message',
              onPressed: _sending ? null : _send,
              icon: _sending
                  ? const SizedBox(
                      width: 19,
                      height: 19,
                      child: CircularProgressIndicator(
                        color: Colors.white,
                        strokeWidth: 2,
                      ),
                    )
                  : const Icon(Icons.arrow_upward_rounded),
              style: IconButton.styleFrom(
                backgroundColor: AppTheme.green,
                foregroundColor: Colors.white,
                minimumSize: const Size(48, 48),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MessageBubble extends StatelessWidget {
  const _MessageBubble({required this.message});

  final AiChatMessage message;

  @override
  Widget build(BuildContext context) {
    final isUser = message.role == AiChatRole.user;
    return Align(
      alignment: isUser ? Alignment.centerRight : Alignment.centerLeft,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: MediaQuery.sizeOf(context).width > 760 ? 620 : 340,
        ),
        child: Container(
          margin: const EdgeInsets.only(bottom: 14),
          padding: const EdgeInsets.all(15),
          decoration: BoxDecoration(
            color: isUser ? AppTheme.green : Colors.white,
            borderRadius: BorderRadius.only(
              topLeft: const Radius.circular(18),
              topRight: const Radius.circular(18),
              bottomLeft: Radius.circular(isUser ? 18 : 5),
              bottomRight: Radius.circular(isUser ? 5 : 18),
            ),
            boxShadow: isUser
                ? null
                : const [
                    BoxShadow(
                      color: Color(0x08000000),
                      blurRadius: 8,
                      offset: Offset(0, 3),
                    ),
                  ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (isUser)
                SelectableText(
                  message.content,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 14,
                    height: 1.48,
                  ),
                )
              else
                MarkdownBody(
                  data: message.content,
                  selectable: true,
                  styleSheet:
                      MarkdownStyleSheet.fromTheme(Theme.of(context)).copyWith(
                    p: const TextStyle(
                      color: AppTheme.ink,
                      fontSize: 14,
                      height: 1.48,
                    ),
                    h1: const TextStyle(
                      color: AppTheme.ink,
                      fontSize: 21,
                      fontWeight: FontWeight.w800,
                    ),
                    h2: const TextStyle(
                      color: AppTheme.ink,
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                    ),
                    h3: const TextStyle(
                      color: AppTheme.ink,
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                    ),
                    listBullet: const TextStyle(
                      color: AppTheme.green,
                      fontSize: 14,
                    ),
                  ),
                ),
              if (!isUser && message.citations.isNotEmpty) ...[
                const SizedBox(height: 12),
                const Text(
                  'SOURCES',
                  style: TextStyle(
                    color: AppTheme.muted,
                    fontSize: 9,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 1,
                  ),
                ),
                const SizedBox(height: 5),
                ...message.citations.map(_citation),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _citation(Map<String, dynamic> citation) {
    final source = citation['source'];
    final sourceData = source is Map ? source : const {};
    final subject = sourceData['subject']?.toString() ?? '';
    final year = sourceData['year']?.toString() ?? '';
    final questionNumber = sourceData['questionNumber'];
    final label = [
      subject,
      year,
      if (questionNumber != null) 'Q$questionNumber',
    ].where((part) => part.isNotEmpty).join(' · ');
    return Padding(
      padding: const EdgeInsets.only(bottom: 3),
      child: Text(
        '${citation['sourceId'] ?? ''}  $label',
        style: const TextStyle(
          color: AppTheme.green,
          fontSize: 11,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

class _TypingIndicator extends StatelessWidget {
  const _TypingIndicator();

  @override
  Widget build(BuildContext context) {
    return const Align(
      alignment: Alignment.centerLeft,
      child: Padding(
        padding: EdgeInsets.only(bottom: 14),
        child: Row(
          children: [
            SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: AppTheme.green,
              ),
            ),
            SizedBox(width: 10),
            Text(
              'Your tutor is thinking...',
              style: TextStyle(color: AppTheme.muted, fontSize: 12),
            ),
          ],
        ),
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({
    required this.icon,
    required this.title,
    required this.message,
  });

  final IconData icon;
  final String title;
  final String message;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(32),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 64,
                height: 64,
                decoration: BoxDecoration(
                  color: const Color(0xFFE8F3ED),
                  borderRadius: BorderRadius.circular(22),
                ),
                child: Icon(icon, size: 30, color: AppTheme.green),
              ),
              const SizedBox(height: 18),
              Text(
                title,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: AppTheme.ink,
                  fontSize: 20,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                message,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: AppTheme.muted,
                  height: 1.5,
                  fontSize: 13,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
