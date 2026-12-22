import 'dart:convert';
import 'package:path/path.dart' as path;
import 'package:sqflite/sqflite.dart';

import '../models/exam_question.dart';
import '../models/ai_chat.dart';
import '../models/practice_attempt.dart';
import '../models/quiz_session.dart';
import 'question_repository.dart';

class QuestionDatabase {
  QuestionDatabase(this._database);

  final Database _database;

  static Future<QuestionDatabase> open() async {
    final databasePath = await getDatabasesPath();
    final database = await openDatabase(
      path.join(databasePath, 'euee_prep.db'),
      version: 4,
      onCreate: createSchema,
      onUpgrade: upgradeSchema,
    );
    return QuestionDatabase(database);
  }

  static Future<void> createSchema(Database database, int version) async {
    await database.execute('''
      CREATE TABLE questions (
        id TEXT PRIMARY KEY,
        source_file TEXT NOT NULL,
        exam_year INTEGER NOT NULL,
        subject TEXT NOT NULL,
        question_number INTEGER,
        review_status TEXT NOT NULL,
        answer_key TEXT,
        search_text TEXT NOT NULL,
        question_json TEXT NOT NULL
      )
    ''');
    await database.execute(
      'CREATE INDEX questions_year_subject_idx ON questions(exam_year, subject)',
    );
    await database.execute('''
      CREATE TABLE practice_attempts (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        started_at TEXT NOT NULL,
        completed_at TEXT NOT NULL,
        total_questions INTEGER NOT NULL,
        correct_answers INTEGER NOT NULL,
        score_percent REAL NOT NULL
      )
    ''');
    await database.execute('''
      CREATE TABLE practice_attempt_answers (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        attempt_id INTEGER NOT NULL,
        question_id TEXT NOT NULL,
        selected_option TEXT NOT NULL,
        correct_option TEXT NOT NULL,
        is_correct INTEGER NOT NULL,
        FOREIGN KEY (attempt_id) REFERENCES practice_attempts(id) ON DELETE CASCADE
      )
    ''');
    await database.execute('''
      CREATE TABLE app_metadata (
        key TEXT PRIMARY KEY,
        value TEXT NOT NULL
      )
    ''');
    await _createQuizSchema(database);
    await _createAiChatSchema(database);
    await _createAiChatDeletionSchema(database);
  }

  static Future<void> _createAiChatSchema(DatabaseExecutor database) async {
    await database.execute('''
      CREATE TABLE IF NOT EXISTS ai_chat_conversations (
        id TEXT PRIMARY KEY,
        user_id TEXT NOT NULL,
        title TEXT NOT NULL,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        sync_state TEXT NOT NULL DEFAULT 'pending'
      )
    ''');
    await database.execute('''
      CREATE INDEX IF NOT EXISTS ai_chat_user_updated_idx
      ON ai_chat_conversations(user_id, updated_at DESC)
    ''');
    await database.execute('''
      CREATE TABLE IF NOT EXISTS ai_chat_messages (
        id TEXT PRIMARY KEY,
        conversation_id TEXT NOT NULL,
        role TEXT NOT NULL CHECK(role IN ('user', 'assistant')),
        content TEXT NOT NULL,
        citations_json TEXT,
        created_at TEXT NOT NULL,
        sync_state TEXT NOT NULL DEFAULT 'pending',
        FOREIGN KEY (conversation_id)
          REFERENCES ai_chat_conversations(id) ON DELETE CASCADE
      )
    ''');
    await database.execute('''
      CREATE INDEX IF NOT EXISTS ai_chat_messages_conversation_idx
      ON ai_chat_messages(conversation_id, created_at)
    ''');
  }

  static Future<void> _createAiChatDeletionSchema(
    DatabaseExecutor database,
  ) async {
    await database.execute('''
      CREATE TABLE IF NOT EXISTS ai_chat_conversation_deletions (
        user_id TEXT NOT NULL,
        conversation_id TEXT NOT NULL,
        PRIMARY KEY (user_id, conversation_id)
      )
    ''');
  }

  static String _chatTitle(String text) {
    final normalized = text.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (normalized.length <= 48) return normalized;
    return '${normalized.substring(0, 45)}...';
  }

  Future<List<AiChatConversation>> getAiChatConversations(String userId) async {
    final rows = await _database.query(
      'ai_chat_conversations',
      where: 'user_id = ?',
      whereArgs: [userId],
      orderBy: 'updated_at DESC',
    );
    return rows.map(AiChatConversation.fromMap).toList(growable: false);
  }

  Future<void> transferAiChats({
    required String fromUserId,
    required String toUserId,
  }) async {
    if (fromUserId.trim().isEmpty || toUserId.trim().isEmpty) {
      throw ArgumentError('Both chat owners must be provided.');
    }
    await _database.transaction((transaction) async {
      await transaction.update(
        'ai_chat_conversations',
        {'user_id': toUserId},
        where: 'user_id = ?',
        whereArgs: [fromUserId],
      );
      await transaction.update(
        'ai_chat_conversation_deletions',
        {'user_id': toUserId},
        where: 'user_id = ?',
        whereArgs: [fromUserId],
      );
    });
  }

  Future<AiChatConversation> createAiChatConversation({
    required String userId,
    required String title,
    DateTime? createdAt,
  }) async {
    if (userId.trim().isEmpty) {
      throw ArgumentError.value(userId, 'userId', 'Must not be empty.');
    }
    final now = (createdAt ?? DateTime.now()).toUtc();
    final conversation = AiChatConversation(
      id: newChatUuid(),
      userId: userId,
      title: title.trim().isEmpty ? 'New chat' : title.trim(),
      createdAt: now,
      updatedAt: now,
    );
    await _database.insert(
      'ai_chat_conversations',
      conversation.toDatabaseMap(),
    );
    return conversation;
  }

  Future<List<AiChatMessage>> getAiChatMessages({
    required String userId,
    required String conversationId,
  }) async {
    final rows = await _database.rawQuery(
      '''
      SELECT m.* FROM ai_chat_messages m
      JOIN ai_chat_conversations c ON c.id = m.conversation_id
      WHERE c.user_id = ? AND c.id = ?
      ORDER BY m.created_at ASC, m.id ASC
      ''',
      [userId, conversationId],
    );
    return rows.map(AiChatMessage.fromMap).toList(growable: false);
  }

  Future<AiChatMessage> addAiChatMessage({
    required String userId,
    required String conversationId,
    required AiChatRole role,
    required String content,
    List<Map<String, dynamic>> citations = const [],
    DateTime? createdAt,
  }) async {
    if (content.trim().isEmpty) {
      throw ArgumentError.value(content, 'content', 'Must not be empty.');
    }
    final rows = await _database.query(
      'ai_chat_conversations',
      columns: ['id', 'title'],
      where: 'id = ? AND user_id = ?',
      whereArgs: [conversationId, userId],
      limit: 1,
    );
    if (rows.isEmpty) {
      throw StateError('The selected chat does not belong to this account.');
    }
    final now = (createdAt ?? DateTime.now()).toUtc();
    final message = AiChatMessage(
      id: newChatUuid(),
      conversationId: conversationId,
      role: role,
      content: content.trim(),
      createdAt: now,
      citations: citations,
    );
    await _database.transaction((transaction) async {
      await transaction.insert('ai_chat_messages', message.toDatabaseMap());
      await transaction.update(
        'ai_chat_conversations',
        {
          if (role == AiChatRole.user && rows.single['title'] == 'New chat')
            'title': _chatTitle(content),
          'updated_at': now.toIso8601String(),
          'sync_state': 'pending',
        },
        where: 'id = ? AND user_id = ?',
        whereArgs: [conversationId, userId],
      );
    });
    return message;
  }

  Future<void> deleteAiChatConversation({
    required String userId,
    required String conversationId,
  }) async {
    await _database.transaction((transaction) async {
      final conversations = await transaction.query(
        'ai_chat_conversations',
        columns: ['id'],
        where: 'id = ? AND user_id = ?',
        whereArgs: [conversationId, userId],
        limit: 1,
      );
      if (conversations.isEmpty) return;

      await transaction.insert(
        'ai_chat_conversation_deletions',
        {'user_id': userId, 'conversation_id': conversationId},
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      await transaction.delete(
        'ai_chat_messages',
        where: 'conversation_id = ?',
        whereArgs: [conversationId],
      );
      await transaction.delete(
        'ai_chat_conversations',
        where: 'id = ? AND user_id = ?',
        whereArgs: [conversationId, userId],
      );
    });
  }

  Future<void> mergeSyncedAiChats({
    required String userId,
    required List<Map<String, dynamic>> conversations,
  }) async {
    if (userId.trim().isEmpty) {
      throw ArgumentError.value(userId, 'userId', 'Must not be empty.');
    }
    await _database.transaction((transaction) async {
      for (final item in conversations) {
        final conversationMap =
            Map<String, dynamic>.from(item['conversation'] as Map);
        conversationMap['user_id'] = userId;
        conversationMap['sync_state'] = 'synced';
        final incoming = AiChatConversation.fromMap(conversationMap);
        if (incoming.userId != userId) {
          throw const FormatException('Synced chat account does not match.');
        }
        final existing = await transaction.query(
          'ai_chat_conversations',
          where: 'id = ?',
          whereArgs: [incoming.id],
          limit: 1,
        );
        if (existing.isNotEmpty && existing.single['user_id'] != userId) {
          throw const FormatException(
            'A synced chat belongs to a different local account.',
          );
        }
        await transaction.insert(
          'ai_chat_conversations',
          incoming.toDatabaseMap(),
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
        final rawMessages = item['messages'];
        if (rawMessages is! List) {
          throw const FormatException('The synced chat messages are invalid.');
        }
        for (final rawMessage in rawMessages.whereType<Map>()) {
          final messageMap = Map<String, dynamic>.from(rawMessage);
          messageMap['conversation_id'] = incoming.id;
          messageMap['sync_state'] = 'synced';
          final message = AiChatMessage.fromMap(messageMap);
          await transaction.insert(
            'ai_chat_messages',
            message.toDatabaseMap(),
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
        }
      }
    });
  }

  Future<List<Map<String, dynamic>>> pendingAiChats(String userId) async {
    final conversations = await _database.query(
      'ai_chat_conversations',
      where: 'user_id = ?',
      whereArgs: [userId],
      orderBy: 'updated_at ASC',
    );
    final result = <Map<String, dynamic>>[];
    for (final row in conversations) {
      final conversation = AiChatConversation.fromMap(row);
      final messageRows = await _database.query(
        'ai_chat_messages',
        where: 'conversation_id = ?',
        whereArgs: [conversation.id],
        orderBy: 'created_at ASC, id ASC',
      );
      final messages = messageRows.map(AiChatMessage.fromMap).toList();
      if (conversation.isSynced &&
          messages.every((message) => message.isSynced)) {
        continue;
      }
      result.add({
        'conversation': conversation.toSyncMap(),
        'messages': messages.map((message) => message.toSyncMap()).toList(),
      });
    }
    return result;
  }

  Future<void> markAiChatsSynced({
    required String userId,
    required List<String> conversationIds,
  }) async {
    if (conversationIds.isEmpty) return;
    await _database.transaction((transaction) async {
      for (final id in conversationIds) {
        await transaction.update(
          'ai_chat_conversations',
          {'sync_state': 'synced'},
          where: 'id = ? AND user_id = ?',
          whereArgs: [id, userId],
        );
        await transaction.update(
          'ai_chat_messages',
          {'sync_state': 'synced'},
          where: 'conversation_id = ?',
          whereArgs: [id],
        );
      }
    });
  }

  Future<List<String>> pendingAiChatDeletions(String userId) async {
    final rows = await _database.query(
      'ai_chat_conversation_deletions',
      columns: ['conversation_id'],
      where: 'user_id = ?',
      whereArgs: [userId],
      orderBy: 'conversation_id ASC',
    );
    return rows
        .map((row) => row['conversation_id']! as String)
        .toList(growable: false);
  }

  Future<void> markAiChatDeletionsSynced({
    required String userId,
    required List<String> conversationIds,
  }) async {
    if (conversationIds.isEmpty) return;
    await _database.transaction((transaction) async {
      for (final id in conversationIds) {
        await transaction.delete(
          'ai_chat_conversation_deletions',
          where: 'user_id = ? AND conversation_id = ?',
          whereArgs: [userId, id],
        );
      }
    });
  }

  static Future<void> upgradeSchema(
    Database database,
    int oldVersion,
    int newVersion,
  ) async {
    if (oldVersion < 2) {
      await _createQuizSchema(database);
    }
    if (oldVersion < 3) {
      await _createAiChatSchema(database);
    }
    if (oldVersion < 4) {
      await _createAiChatDeletionSchema(database);
    }
  }

  static Future<void> _createQuizSchema(DatabaseExecutor database) async {
    await database.execute('''
      CREATE TABLE exam_duration_configs (
        exam_year INTEGER NOT NULL,
        subject_key TEXT NOT NULL,
        duration_minutes INTEGER NOT NULL CHECK(duration_minutes > 0),
        PRIMARY KEY (exam_year, subject_key)
      )
    ''');
    await database.execute('''
      CREATE TABLE quiz_sessions (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        mode TEXT NOT NULL,
        exam_year INTEGER NOT NULL,
        subject TEXT NOT NULL,
        started_at TEXT NOT NULL,
        duration_seconds INTEGER,
        current_index INTEGER NOT NULL DEFAULT 0,
        status TEXT NOT NULL,
        completed_at TEXT,
        total_questions INTEGER,
        correct_answers INTEGER,
        score_percent REAL
      )
    ''');
    await database.execute('''
      CREATE INDEX quiz_sessions_active_idx
      ON quiz_sessions(exam_year, subject, mode, status, id)
    ''');
    await database.execute('''
      CREATE TABLE quiz_session_questions (
        session_id INTEGER NOT NULL,
        question_id TEXT NOT NULL,
        position INTEGER NOT NULL,
        question_json TEXT NOT NULL,
        PRIMARY KEY (session_id, question_id),
        UNIQUE (session_id, position),
        FOREIGN KEY (session_id) REFERENCES quiz_sessions(id) ON DELETE CASCADE
      )
    ''');
    await database.execute('''
      CREATE TABLE quiz_session_answers (
        session_id INTEGER NOT NULL,
        question_id TEXT NOT NULL,
        selected_option TEXT NOT NULL,
        PRIMARY KEY (session_id, question_id),
        FOREIGN KEY (session_id, question_id)
          REFERENCES quiz_session_questions(session_id, question_id)
          ON DELETE CASCADE
      )
    ''');

    final defaults = <String, int>{
      'english': 120,
      'mathematics': 180,
      'physics': 150,
      'chemistry': 150,
      'aptitude': 120,
      'biology': 150,
    };
    final batch = database.batch();
    for (final entry in defaults.entries) {
      batch.insert(
        'exam_duration_configs',
        {
          'exam_year': 0,
          'subject_key': entry.key,
          'duration_minutes': entry.value,
        },
      );
    }
    await batch.commit(noResult: true);
  }

  Future<void> replaceQuestionBank(
    List<ExamQuestion> questions, {
    required DateTime syncedAt,
    String? syncPolicyVersion,
  }) async {
    await _database.transaction((transaction) async {
      await transaction.delete('questions');
      final batch = transaction.batch();
      for (final question in questions) {
        batch.insert('questions', {
          'id': question.id,
          'source_file': question.sourceFile,
          'exam_year': question.sourceYear,
          'subject': question.subject,
          'question_number': question.questionNumber,
          'review_status': question.reviewStatus,
          'answer_key': question.answer,
          'search_text': _searchableText(question),
          'question_json': jsonEncode(question.toJson()),
        });
      }
      await batch.commit(noResult: true);
      await transaction.insert(
        'app_metadata',
        {'key': 'question_bank_synced_at', 'value': syncedAt.toIso8601String()},
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      if (syncPolicyVersion != null) {
        await transaction.insert(
          'app_metadata',
          {
            'key': 'question_bank_sync_policy_version',
            'value': syncPolicyVersion
          },
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
    });
  }

  Future<int> questionCount() async {
    final result =
        await _database.rawQuery('SELECT COUNT(*) AS count FROM questions');
    return Sqflite.firstIntValue(result) ?? 0;
  }

  Future<List<ExamQuestion>> allQuestions() async {
    final rows = await _database.query(
      'questions',
      columns: ['question_json'],
      orderBy: 'exam_year DESC, question_number ASC',
    );
    return rows
        .map(
          (row) => ExamQuestion.fromJson(
            Map<String, dynamic>.from(
              jsonDecode(row['question_json']! as String) as Map,
            ),
          ),
        )
        .toList(growable: false);
  }

  Future<DateTime?> lastSyncedAt() async {
    final rows = await _database.query(
      'app_metadata',
      columns: ['value'],
      where: 'key = ?',
      whereArgs: ['question_bank_synced_at'],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return DateTime.tryParse(rows.single['value']! as String);
  }

  Future<String?> questionBankSyncPolicyVersion() async {
    final rows = await _database.query(
      'app_metadata',
      columns: ['value'],
      where: 'key = ?',
      whereArgs: ['question_bank_sync_policy_version'],
      limit: 1,
    );
    return rows.isEmpty ? null : rows.single['value']! as String;
  }

  Future<List<QuizCategory>> availableQuizCategories() async {
    final rows = await _database.rawQuery('''
      SELECT exam_year, MIN(subject) AS subject, COUNT(*) AS question_count
      FROM questions
      WHERE review_status = ?
        AND trim(subject) != ''
      GROUP BY exam_year, lower(subject)
      ORDER BY exam_year DESC, subject COLLATE NOCASE ASC
    ''', ['PUBLISHED']);
    return rows
        .map(
          (row) => QuizCategory(
            year: row['exam_year']! as int,
            subject: row['subject']! as String,
            questionCount: row['question_count']! as int,
          ),
        )
        .toList(growable: false);
  }

  Future<int> getQuizDurationMinutes({
    required int year,
    required String subject,
  }) async {
    final subjectKey = _normalizeSubjectKey(subject);
    final rows = await _database.query(
      'exam_duration_configs',
      columns: ['duration_minutes'],
      where: 'subject_key = ? AND exam_year IN (?, 0)',
      whereArgs: [subjectKey, year],
      orderBy: 'exam_year DESC',
      limit: 1,
    );
    if (rows.isEmpty) {
      throw StateError('No exam duration is configured for $subject.');
    }
    return rows.single['duration_minutes']! as int;
  }

  Future<void> configureQuizDuration({
    required int year,
    required String subject,
    required int durationMinutes,
  }) async {
    if (durationMinutes < 1 || durationMinutes > 24 * 60) {
      throw ArgumentError.value(
        durationMinutes,
        'durationMinutes',
        'Must be between 1 and 1440 minutes.',
      );
    }
    await _database.insert(
      'exam_duration_configs',
      {
        'exam_year': year,
        'subject_key': _normalizeSubjectKey(subject),
        'duration_minutes': durationMinutes,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<QuizSession?> findActiveQuizSession({
    required int year,
    required String subject,
    required QuizMode mode,
  }) async {
    final rows = await _database.query(
      'quiz_sessions',
      where: '''
        exam_year = ?
        AND lower(subject) = lower(?)
        AND mode = ?
        AND status = ?
      ''',
      whereArgs: [year, subject, mode.name, 'in_progress'],
      orderBy: 'id DESC',
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return getQuizSession(rows.single['id']! as int);
  }

  Future<QuizSession> startQuizSession({
    required int year,
    required String subject,
    required List<ExamQuestion> questions,
    required QuizMode mode,
    required int durationMinutes,
    DateTime? startedAt,
  }) async {
    if (questions.isEmpty) {
      throw ArgumentError('A quiz must contain at least one question.');
    }
    if (questions.map((question) => question.id).toSet().length !=
        questions.length) {
      throw ArgumentError('A quiz cannot contain duplicate questions.');
    }
    if (mode == QuizMode.examination && durationMinutes < 1) {
      throw ArgumentError('An examination needs a positive duration.');
    }
    final startTime = startedAt ?? DateTime.now();
    return _database.transaction((transaction) async {
      await transaction.update(
        'quiz_sessions',
        {'status': 'abandoned'},
        where: '''
          exam_year = ?
          AND lower(subject) = lower(?)
          AND mode = ?
          AND status = ?
        ''',
        whereArgs: [year, subject, mode.name, 'in_progress'],
      );
      final sessionId = await transaction.insert('quiz_sessions', {
        'mode': mode.name,
        'exam_year': year,
        'subject': subject,
        'started_at': startTime.toIso8601String(),
        'duration_seconds': mode == QuizMode.examination
            ? Duration(minutes: durationMinutes).inSeconds
            : null,
        'current_index': 0,
        'status': 'in_progress',
      });
      final batch = transaction.batch();
      for (var index = 0; index < questions.length; index += 1) {
        final question = questions[index];
        batch.insert('quiz_session_questions', {
          'session_id': sessionId,
          'question_id': question.id,
          'position': index,
          'question_json': jsonEncode(question.toJson()),
        });
      }
      await batch.commit(noResult: true);
      return QuizSession(
        id: sessionId,
        mode: mode,
        year: year,
        subject: subject,
        questionIds: questions.map((question) => question.id).toList(),
        startedAt: startTime,
        duration: mode == QuizMode.examination
            ? Duration(minutes: durationMinutes)
            : null,
        currentIndex: 0,
        selectedOptions: const {},
        status: 'in_progress',
      );
    });
  }

  Future<QuizSession> getQuizSession(int sessionId) async {
    final sessions = await _database.query(
      'quiz_sessions',
      where: 'id = ?',
      whereArgs: [sessionId],
      limit: 1,
    );
    if (sessions.isEmpty) {
      throw StateError('The saved quiz session could not be found.');
    }
    final session = sessions.single;
    final questionRows = await _database.query(
      'quiz_session_questions',
      columns: ['question_id'],
      where: 'session_id = ?',
      whereArgs: [sessionId],
      orderBy: 'position ASC',
    );
    final answerRows = await _database.query(
      'quiz_session_answers',
      columns: ['question_id', 'selected_option'],
      where: 'session_id = ?',
      whereArgs: [sessionId],
    );
    return QuizSession(
      id: sessionId,
      mode: QuizMode.values.byName(session['mode']! as String),
      year: session['exam_year']! as int,
      subject: session['subject']! as String,
      questionIds: questionRows
          .map((row) => row['question_id']! as String)
          .toList(growable: false),
      startedAt: DateTime.parse(session['started_at']! as String),
      duration: session['duration_seconds'] == null
          ? null
          : Duration(seconds: session['duration_seconds']! as int),
      currentIndex: session['current_index']! as int,
      selectedOptions: {
        for (final row in answerRows)
          row['question_id']! as String: row['selected_option']! as String,
      },
      status: session['status']! as String,
      completedAt: session['completed_at'] == null
          ? null
          : DateTime.parse(session['completed_at']! as String),
    );
  }

  Future<List<ExamQuestion>> getSessionQuestions(QuizSession session) async {
    final rows = await _database.query(
      'quiz_session_questions',
      columns: ['question_json'],
      where: 'session_id = ?',
      whereArgs: [session.id],
      orderBy: 'position ASC',
    );
    if (rows.length != session.questionIds.length) {
      throw StateError('The saved quiz question set is incomplete.');
    }
    return rows
        .map(
          (row) => ExamQuestion.fromJson(
            Map<String, dynamic>.from(
              jsonDecode(row['question_json']! as String) as Map,
            ),
          ),
        )
        .toList(growable: false);
  }

  Future<void> saveQuizProgress({
    required int sessionId,
    required int currentIndex,
    required Map<String, String> selectedOptions,
  }) async {
    await _database.transaction((transaction) async {
      final changed = await transaction.update(
        'quiz_sessions',
        {'current_index': currentIndex},
        where: 'id = ? AND status = ?',
        whereArgs: [sessionId, 'in_progress'],
      );
      if (changed != 1) {
        throw StateError('This quiz session is no longer in progress.');
      }
      final batch = transaction.batch();
      for (final entry in selectedOptions.entries) {
        batch.insert(
          'quiz_session_answers',
          {
            'session_id': sessionId,
            'question_id': entry.key,
            'selected_option': entry.value,
          },
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
      await batch.commit(noResult: true);
    });
  }

  Future<PracticeAttemptResult> completeQuizSession({
    required int sessionId,
    required List<ExamQuestion> questions,
    DateTime? completedAt,
  }) async {
    if (questions.isEmpty) {
      throw ArgumentError('A completed quiz must contain questions.');
    }
    return _database.transaction((transaction) async {
      final sessionRows = await transaction.query(
        'quiz_sessions',
        where: 'id = ?',
        whereArgs: [sessionId],
        limit: 1,
      );
      if (sessionRows.isEmpty) {
        throw StateError('The saved quiz session could not be found.');
      }
      final session = sessionRows.single;
      final storedQuestionRows = await transaction.query(
        'quiz_session_questions',
        columns: ['question_id'],
        where: 'session_id = ?',
        whereArgs: [sessionId],
        orderBy: 'position ASC',
      );
      final expectedIds =
          storedQuestionRows.map((row) => row['question_id']).toList();
      if (expectedIds.length != questions.length ||
          !List.generate(questions.length, (index) {
            return questions[index].id == expectedIds[index];
          }).every((matches) => matches)) {
        throw StateError('The quiz question set does not match this session.');
      }

      final answerRows = await transaction.query(
        'quiz_session_answers',
        columns: ['question_id', 'selected_option'],
        where: 'session_id = ?',
        whereArgs: [sessionId],
      );
      final selectedOptions = {
        for (final row in answerRows)
          row['question_id']! as String: row['selected_option']! as String,
      };
      final answers = questions.map((question) {
        final selected = selectedOptions[question.id];
        final selectedOption =
            selected == null ? null : _normalizeOption(selected);
        final correctOption =
            question.answer == null ? null : _normalizeOption(question.answer!);
        if (selected != null && selectedOption == null) {
          throw StateError('A selected answer is invalid.');
        }
        return ScoredQuestionAnswer(
          question: question,
          selectedOption: selectedOption,
          correctOption: correctOption,
          isCorrect: selectedOption == null || correctOption == null
              ? null
              : selectedOption == correctOption,
        );
      }).toList(growable: false);
      final correctAnswers =
          answers.where((answer) => answer.isCorrect == true).length;
      final scorableCount =
          answers.where((answer) => answer.correctOption != null).length;
      final scorePercent =
          scorableCount == 0 ? 0.0 : correctAnswers * 100 / scorableCount;
      final finishedAt = completedAt ?? DateTime.now();

      if (session['status'] != 'completed') {
        await transaction.update(
          'quiz_sessions',
          {
            'status': 'completed',
            'completed_at': finishedAt.toIso8601String(),
            'total_questions': questions.length,
            'correct_answers': correctAnswers,
            'score_percent': scorePercent,
          },
          where: 'id = ? AND status = ?',
          whereArgs: [sessionId, 'in_progress'],
        );
      }
      return PracticeAttemptResult(
        attemptId: sessionId,
        startedAt: DateTime.parse(session['started_at']! as String),
        completedAt: session['completed_at'] == null
            ? finishedAt
            : DateTime.parse(session['completed_at']! as String),
        totalQuestions: questions.length,
        correctAnswers: correctAnswers,
        answers: answers,
      );
    });
  }

  Future<List<ExamQuestion>> getQuizQuestions({
    required int year,
    required String subject,
  }) async {
    final rows = await _database.query(
      'questions',
      columns: ['question_json'],
      where: '''
        review_status = ?
        AND exam_year = ?
        AND lower(subject) = lower(?)
      ''',
      whereArgs: ['PUBLISHED', year, subject],
      orderBy: 'question_number ASC, id ASC',
    );
    return rows
        .map(
          (row) => ExamQuestion.fromJson(
            Map<String, dynamic>.from(
              jsonDecode(row['question_json']! as String) as Map,
            ),
          ),
        )
        .toList(growable: false);
  }

  Future<List<ExamQuestion>> searchQuestions({
    required String query,
    String? subject,
    int? year,
    int limit = 10,
  }) async {
    final terms = query
        .toLowerCase()
        .split(RegExp(r'\s+'))
        .where((term) => term.isNotEmpty)
        .toList();
    if (terms.isEmpty) return const [];
    final where = <String>[
      'review_status = ?',
      ...terms.map((_) => "search_text LIKE ? ESCAPE '!'"),
      if (subject != null) 'lower(subject) = lower(?)',
      if (year != null) 'exam_year = ?',
    ];
    final args = <Object?>[
      'PUBLISHED',
      ...terms.map((term) => '%${_escapeLike(term)}%'),
      if (subject != null) subject,
      if (year != null) year,
    ];
    final rows = await _database.query(
      'questions',
      columns: ['question_json'],
      where: where.join(' AND '),
      whereArgs: args,
      orderBy: 'exam_year DESC, question_number ASC',
      limit: limit,
    );
    return rows
        .map(
          (row) => ExamQuestion.fromJson(
            Map<String, dynamic>.from(
              jsonDecode(row['question_json']! as String) as Map,
            ),
          ),
        )
        .toList(growable: false);
  }

  Future<PracticeAttemptResult> recordAttempt({
    required List<ExamQuestion> questions,
    required Map<String, String> selectedOptions,
    required DateTime startedAt,
  }) async {
    if (questions.isEmpty || selectedOptions.length != questions.length) {
      throw ArgumentError('Answer every question before submitting the quiz.');
    }

    final completedAt = DateTime.now();
    return _database.transaction((transaction) async {
      final scoredAnswers = <ScoredQuestionAnswer>[];
      for (final question in questions) {
        final selected = selectedOptions[question.id];
        if (selected == null || selected.trim().isEmpty) {
          throw ArgumentError(
              'Answer every question before submitting the quiz.');
        }
        final rows = await transaction.query(
          'questions',
          columns: ['review_status', 'answer_key'],
          where: 'id = ?',
          whereArgs: [question.id],
          limit: 1,
        );
        if (rows.isEmpty ||
            rows.single['review_status'] != 'PUBLISHED' ||
            rows.single['answer_key'] == null) {
          throw StateError(
              'A verified answer key is unavailable for this question.');
        }
        final correctOption =
            _normalizeOption(rows.single['answer_key']! as String);
        final selectedOption = _normalizeOption(selected);
        if (correctOption == null || selectedOption == null) {
          throw StateError('The answer key or selected option is invalid.');
        }
        scoredAnswers.add(ScoredQuestionAnswer(
          question: question,
          selectedOption: selectedOption,
          correctOption: correctOption,
          isCorrect: selectedOption == correctOption,
        ));
      }

      final correctAnswers =
          scoredAnswers.where((answer) => answer.isCorrect == true).length;
      final scorePercent = correctAnswers * 100 / scoredAnswers.length;
      final attemptId = await transaction.insert('practice_attempts', {
        'started_at': startedAt.toIso8601String(),
        'completed_at': completedAt.toIso8601String(),
        'total_questions': scoredAnswers.length,
        'correct_answers': correctAnswers,
        'score_percent': scorePercent,
      });
      final batch = transaction.batch();
      for (final answer in scoredAnswers) {
        batch.insert('practice_attempt_answers', {
          'attempt_id': attemptId,
          'question_id': answer.question.id,
          'selected_option': answer.selectedOption,
          'correct_option': answer.correctOption,
          'is_correct': answer.isCorrect == true ? 1 : 0,
        });
      }
      await batch.commit(noResult: true);
      return PracticeAttemptResult(
        attemptId: attemptId,
        startedAt: startedAt,
        completedAt: completedAt,
        totalQuestions: scoredAnswers.length,
        correctAnswers: correctAnswers,
        answers: scoredAnswers,
      );
    });
  }

  Future<void> close() => _database.close();

  static String _searchableText(ExamQuestion question) => [
        question.questionText,
        question.passage,
        question.instructions,
        ...question.options.values,
      ].whereType<String>().join(' ').toLowerCase();

  static String _escapeLike(String value) =>
      value.replaceAll('!', '!!').replaceAll('%', '!%').replaceAll('_', '!_');

  static String? _normalizeOption(String value) {
    final normalized = value.trim().toUpperCase();
    final match = RegExp(r'^([A-Z])(?:[.)\s:]|$)').firstMatch(normalized);
    if (match != null) return match.group(1);
    return RegExp(r'^[A-Z]$').hasMatch(normalized) ? normalized : null;
  }

  static String _normalizeSubjectKey(String subject) {
    final normalized = subject.toLowerCase().replaceAll(
          RegExp(r'[^a-z0-9]'),
          '',
        );
    return switch (normalized) {
      'math' || 'mathematics' || 'mathimathics' => 'mathematics',
      'english' => 'english',
      'biology' => 'biology',
      'physics' => 'physics',
      'chemistry' => 'chemistry',
      'aptitude' => 'aptitude',
      _ => normalized,
    };
  }
}
