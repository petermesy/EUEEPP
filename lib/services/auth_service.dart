import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';

import '../config/app_config.dart';
import '../models/practice_attempt.dart';
import '../models/guest_access_settings.dart';
import '../models/payment_info.dart';
import '../models/quiz_session.dart';
import '../models/student.dart';
import 'auth_repository.dart';
import 'question_repository.dart';
import '../models/exam_question.dart';
import '../models/ai_chat.dart';
import '../models/study_material.dart';
import 'ai_chat_repository.dart';
import 'question_database.dart';
import 'offline_textbook_store.dart';
import 'study_material_repository.dart';

class AuthService
    implements
        AuthRepository,
        QuestionRepository,
        AiChatRepository,
        StudyMaterialRepository {
  static const _questionBankSyncPolicyVersion = 'full-bank-v1';

  AuthService({
    Dio? dio,
    FlutterSecureStorage? storage,
    String? baseUrl,
    QuestionDatabase? questionDatabase,
    Dio? imageDio,
    Directory? imageDirectory,
    Dio? textbookDio,
    Directory? textbookDirectory,
  })  : _storage = storage ?? const FlutterSecureStorage(),
        _questionDatabase = questionDatabase,
        _textbookDirectory = textbookDirectory,
        _textbookDio = textbookDio ??
            Dio(BaseOptions(
              connectTimeout: const Duration(seconds: 20),
              receiveTimeout: const Duration(minutes: 3),
              headers: const {'Accept': 'application/pdf'},
            )),
        _imageDio = imageDio ??
            Dio(BaseOptions(
              connectTimeout: const Duration(seconds: 20),
              receiveTimeout: const Duration(seconds: 60),
            )),
        _imageDirectory = imageDirectory,
        _dio = dio ??
            Dio(
              BaseOptions(
                baseUrl: baseUrl ?? AppConfig.apiBaseUrl,
                connectTimeout: const Duration(seconds: 20),
                receiveTimeout: const Duration(seconds: 20),
                headers: const {
                  'Accept': 'application/json',
                  'Content-Type': 'application/json',
                },
              ),
            ) {
    _dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) async {
          final token = options.extra['skipAuth'] == true
              ? null
              : await _storage.read(key: _accessTokenKey);
          if (token != null && token.isNotEmpty) {
            options.headers['Authorization'] = 'Bearer $token';
          } else if (!options.path.startsWith('/auth/')) {
            final guestId = await _storage.read(key: _guestIdKey);
            if (guestId != null && guestId.isNotEmpty) {
              options.headers['X-Guest-ID'] = guestId;
            }
          }
          handler.next(options);
        },
        onError: (error, handler) async {
          if (error.response?.statusCode != 401 ||
              error.requestOptions.extra['skipAuth'] == true ||
              error.requestOptions.extra['retried'] == true ||
              error.requestOptions.path.endsWith('/auth/refresh')) {
            handler.next(error);
            return;
          }

          try {
            final token = await _refreshAccessToken();
            final options = error.requestOptions
              ..headers['Authorization'] = 'Bearer $token'
              ..extra['retried'] = true;
            handler.resolve(await _dio.fetch<dynamic>(options));
          } on DioException catch (refreshError) {
            handler.next(refreshError);
          } catch (refreshError) {
            handler.next(
              DioException(
                requestOptions: error.requestOptions,
                error: refreshError,
              ),
            );
          }
        },
      ),
    );
  }

  static const _accessTokenKey = 'auth_access_token';
  static const _refreshTokenKey = 'auth_refresh_token';
  static const _studentKey = 'auth_student';
  static const _guestIdKey = 'guest_installation_id';
  static const _guestSettingsKey = 'guest_access_settings';

  final Dio _dio;
  final FlutterSecureStorage _storage;
  final QuestionDatabase? _questionDatabase;
  final Directory? _textbookDirectory;
  final Dio _textbookDio;
  final Dio _imageDio;
  final Directory? _imageDirectory;
  Future<String>? _refreshInProgress;

  @override
  Future<Student?> restoreSession() async {
    final accessToken = await _storage.read(key: _accessTokenKey);
    final refreshToken = await _storage.read(key: _refreshTokenKey);
    final studentJson = await _storage.read(key: _studentKey);

    if ((accessToken == null || accessToken.isEmpty) &&
        (refreshToken == null || refreshToken.isEmpty)) {
      return null;
    }

    if (studentJson != null) {
      final cachedStudent = Student.fromJson(
        Map<String, dynamic>.from(jsonDecode(studentJson) as Map),
      );
      if (cachedStudent.id.isNotEmpty) {
        try {
          final response = await _dio.get<dynamic>('/auth/me');
          final currentStudent = Student.fromJson(_payload(response.data));
          await _saveStudent(currentStudent);
          return currentStudent;
        } on DioException catch (error) {
          if (error.response?.statusCode == 401) {
            await _clearSession();
            return null;
          }
          if (_isConnectionFailure(error)) return cachedStudent;
          rethrow;
        }
      }
    }

    try {
      final response = await _dio.get<dynamic>('/auth/me');
      final student = Student.fromJson(_payload(response.data));
      await _saveStudent(student);
      return student;
    } on DioException catch (error) {
      if (error.response?.statusCode == 401) {
        await _clearSession();
        return null;
      }
      rethrow;
    }
  }

  @override
  Future<GuestAccessSettings> startGuestSession() async {
    final guestId = await _ensureGuestInstallationId();
    GuestAccessSettings settings;
    try {
      final response = await _dio.get<dynamic>('/guest/access-settings');
      final data = _payload(response.data);
      settings = GuestAccessSettings.fromJson(data).withInstallationId(guestId);
      await _storage.write(
        key: _guestSettingsKey,
        value: jsonEncode(settings.toJson()),
      );
    } on DioException catch (error) {
      final cached = await _storage.read(key: _guestSettingsKey);
      if (!_isConnectionFailure(error)) rethrow;
      settings = cached == null
          ? const GuestAccessSettings.defaults().withInstallationId(guestId)
          : GuestAccessSettings.fromJson(
              Map<String, dynamic>.from(jsonDecode(cached) as Map),
            ).withInstallationId(guestId);
    }
    if (!settings.enabled) {
      throw const AuthException('Guest access is currently unavailable.');
    }
    return settings;
  }

  @override
  Future<void> consumeGuestSampleExercise() async {
    final accessToken = await _storage.read(key: _accessTokenKey);
    final studentJson =
        accessToken == null ? null : await _storage.read(key: _studentKey);
    final accountStudent = studentJson == null
        ? null
        : Student.fromJson(
            Map<String, dynamic>.from(jsonDecode(studentJson) as Map),
          );
    final guestId =
        accountStudent == null ? await _ensureGuestInstallationId() : null;
    try {
      await _dio.post<dynamic>('/guest/sample-exercise');
    } on DioException catch (error) {
      if (!_isConnectionFailure(error)) {
        final body = error.response?.data;
        throw AuthException(
          body is Map && body['message'] is String
              ? body['message'] as String
              : _messageFor(error),
        );
      }
      if (accountStudent != null &&
          (!accountStudent.paymentRequired || accountStudent.hasPaidAccess)) {
        return;
      }
      final cachedSettings = await _storage.read(key: _guestSettingsKey);
      final settings = cachedSettings == null
          ? const GuestAccessSettings.defaults()
          : GuestAccessSettings.fromJson(
              Map<String, dynamic>.from(jsonDecode(cachedSettings) as Map),
            );
      final today = DateTime.now().toUtc().toIso8601String().substring(0, 10);
      final isLimitedAccount = accountStudent != null;
      final countKey = isLimitedAccount
          ? 'account_sample_exercises_${accountStudent.id}_$today'
          : 'guest_sample_exercises_${guestId}_$today';
      final used = int.tryParse(await _storage.read(key: countKey) ?? '') ?? 0;
      final dailyLimit = isLimitedAccount
          ? freeAccountPracticeAttemptsPerDay
          : settings.sampleExercisesPerDay;
      if (used >= dailyLimit) {
        throw const GuestDailyLimitException(
          "You have used today's free practice-attempt limit. Unlock full access or try again tomorrow.",
        );
      }
      await _storage.write(key: countKey, value: '${used + 1}');
    }
  }

  @override
  Future<Student> login({
    required String phone,
    required String password,
  }) async {
    final response = await _post('/auth/login', {
      'phone': phone,
      'password': password,
    });
    final data = _payload(response.data);
    final student = _studentFrom(data, phone: phone);
    await _saveTokens(data);
    await _saveStudent(student);
    await _moveGuestChatsToAccount(student.id);
    return student;
  }

  @override
  Future<PaymentInfo> getPaymentRequest() async {
    try {
      final response = await _dio.get<dynamic>('/auth/payment-request');
      final data = _payload(response.data);
      final payment = data['payment'];
      if (payment is! Map) {
        throw const FormatException('The payment response is invalid.');
      }
      return PaymentInfo.fromJson(Map<String, dynamic>.from(payment));
    } on DioException catch (error) {
      final body = error.response?.data;
      throw AuthException(
        body is Map && body['message'] is String
            ? body['message'] as String
            : _messageFor(error),
      );
    }
  }

  @override
  Future<PaymentInfo> submitPaymentVerification({
    required String bank,
    required String reference,
  }) async {
    try {
      final response = await _dio.post<dynamic>(
        '/auth/payment-verification',
        data: {'bank': bank, 'reference': reference},
      );
      final data = _payload(response.data);
      final payment = data['payment'];
      if (payment is! Map) {
        throw const FormatException(
            'The payment verification response is invalid.');
      }
      return PaymentInfo.fromJson(Map<String, dynamic>.from(payment));
    } on DioException catch (error) {
      final body = error.response?.data;
      throw AuthException(
        body is Map && body['message'] is String
            ? body['message'] as String
            : _messageFor(error),
      );
    }
  }

  @override
  Future<void> register({
    required String name,
    required String phone,
    required String email,
    required String address,
    required String school,
    required String password,
  }) async {
    await _post('/auth/register', {
      'name': name,
      'phone': phone,
      'email': email,
      'address': address,
      'school': school,
      'password': password,
    });
  }

  @override
  Future<Student?> verifyEmail({
    required String email,
    required String otp,
  }) async {
    final response = await _post('/auth/verify-email', {
      'email': email,
      'otp': otp,
    });
    final data = _payload(response.data);
    if (data['paymentRequired'] == true) {
      await _clearSession();
      final payment = data['payment'];
      if (payment is! Map) {
        throw const AuthException('The payment response is invalid.');
      }
      throw PaymentRequiredException(
        payment: PaymentInfo.fromJson(Map<String, dynamic>.from(payment)),
        message: 'Your payment is awaiting approval.',
      );
    }
    if (data['approvalRequired'] == true) {
      await _clearSession();
      return null;
    }
    await _saveTokens(data);
    final student = _studentFrom(data, email: email);
    await _saveStudent(student);
    await _moveGuestChatsToAccount(student.id);
    return student;
  }

  @override
  Future<void> resendEmailOtp({required String email}) async {
    await _post('/auth/resend-email-otp', {'email': email});
  }

  @override
  Future<QuestionSearchResult> searchQuestions({
    required String query,
    String? subject,
    int? year,
  }) async {
    final database = _requireQuestionDatabase();
    final items = await database.searchQuestions(
      query: query,
      subject: subject,
      year: year,
    );
    return QuestionSearchResult(
      status: items.isEmpty ? 'no_results' : 'retrieved',
      answer: items.isEmpty
          ? 'No matching downloaded question was found. Connect to the internet to sync the question bank.'
          : 'Found ${items.length} matching reviewed question${items.length == 1 ? '' : 's'}.',
      generatedContent: false,
      items: items,
    );
  }

  @override
  Future<QuestionAnswerResult> askQuestion({
    required String query,
    String? subject,
    int? year,
    List<Map<String, dynamic>> history = const [],
  }) async {
    final response = await _post('/questions/ask', {
      'query': query,
      if (subject != null) 'subject': subject,
      if (year != null) 'year': year,
      if (history.isNotEmpty) 'history': history,
    });
    return QuestionAnswerResult.fromJson(_payload(response.data));
  }

  @override
  Future<List<StudyMaterial>> getTextbooks() async {
    final offlineStore = await _offlineTextbookStore();
    final accessToken = await _storage.read(key: _accessTokenKey);
    final isGuest = (accessToken == null || accessToken.isEmpty) &&
        await _storage.read(key: _guestIdKey) != null;
    try {
      final response = await _dio.get<dynamic>('/library/textbooks');
      final data = _payload(response.data);
      final items = data['items'];
      if (items is! List) {
        throw const FormatException(
            'The textbook catalog response is invalid.');
      }
      final previewOnly = data['preview'] == true;
      final previewPageLimit = data['previewPageLimit'];
      if (previewPageLimit != null &&
          (previewPageLimit is! int || previewPageLimit < 1)) {
        throw const FormatException(
          'The textbook preview page limit is invalid.',
        );
      }
      final onlineBooks = [
        for (final item in items)
          if (item is Map)
            _studyMaterialFrom(
              Map<String, dynamic>.from(item),
              previewOnly: previewOnly,
              previewPageLimit: previewPageLimit as int?,
            )
          else
            throw const FormatException('A textbook record is invalid.'),
      ];
      final booksById = {for (final book in onlineBooks) book.id: book};
      if (!isGuest && data['preview'] != true) {
        for (final book in await offlineStore.getDownloadedTextbooks()) {
          booksById.putIfAbsent(book.id, () => book);
        }
      }
      return booksById.values.toList(growable: false);
    } on DioException catch (error) {
      final canUseOfflineCatalog = (error.response?.statusCode ?? 0) >= 500 ||
          (error.response == null &&
              {
                DioExceptionType.connectionTimeout,
                DioExceptionType.sendTimeout,
                DioExceptionType.receiveTimeout,
                DioExceptionType.connectionError,
              }.contains(error.type));
      final offlineBooks = canUseOfflineCatalog && !isGuest
          ? await offlineStore.getDownloadedTextbooks()
          : const <StudyMaterial>[];
      if (offlineBooks.isNotEmpty) return offlineBooks;
      rethrow;
    }
  }

  @override
  Future<bool> isTextbookDownloaded(String textbookId) async =>
      (await _offlineTextbookStore()).contains(textbookId);

  @override
  Future<void> downloadTextbook(
    StudyMaterial textbook, {
    void Function(int received, int? total)? onProgress,
  }) async {
    final response = await _textbookDio.get<List<int>>(
      textbook.fileUrl,
      options: Options(responseType: ResponseType.bytes),
      onReceiveProgress: onProgress,
    );
    final bytes = response.data;
    if (bytes == null) {
      throw const FormatException('The textbook download was empty.');
    }
    await (await _offlineTextbookStore()).save(
      textbook,
      Uint8List.fromList(bytes),
    );
  }

  @override
  Future<Uint8List?> getDownloadedTextbook(String textbookId) async =>
      (await _offlineTextbookStore()).read(textbookId);

  @override
  Future<void> removeDownloadedTextbook(String textbookId) async =>
      (await _offlineTextbookStore()).remove(textbookId);

  Future<OfflineTextbookStore> _offlineTextbookStore() async {
    final directory = _textbookDirectory ??
        Directory(path.join(
          (await getApplicationSupportDirectory()).path,
          'textbooks',
        ));
    return OfflineTextbookStore(directory: directory);
  }

  @override
  Future<List<AiChatConversation>> getConversations(String userId) =>
      _requireQuestionDatabase().getAiChatConversations(userId);

  @override
  Future<AiChatConversation> createConversation(String userId) =>
      _requireQuestionDatabase().createAiChatConversation(
        userId: userId,
        title: 'New chat',
      );

  @override
  Future<List<AiChatMessage>> getMessages({
    required String userId,
    required String conversationId,
  }) =>
      _requireQuestionDatabase().getAiChatMessages(
        userId: userId,
        conversationId: conversationId,
      );

  @override
  Future<AiChatMessage> sendMessage({
    required String userId,
    required String conversationId,
    required String text,
  }) async {
    final database = _requireQuestionDatabase();
    final previousMessages = await database.getAiChatMessages(
      userId: userId,
      conversationId: conversationId,
    );
    final recentMessages = previousMessages.length <= 12
        ? previousMessages
        : previousMessages.sublist(previousMessages.length - 12);
    final history = recentMessages
        .map((message) => <String, dynamic>{
              'role': message.role.name,
              'content': message.content.length <= 4000
                  ? message.content
                  : message.content.substring(0, 4000),
              'citations': message.citations,
            })
        .toList(growable: false);
    await database.addAiChatMessage(
      userId: userId,
      conversationId: conversationId,
      role: AiChatRole.user,
      content: text,
    );
    final answer = await askQuestion(query: text, history: history);
    return database.addAiChatMessage(
      userId: userId,
      conversationId: conversationId,
      role: AiChatRole.assistant,
      content: answer.answer,
      citations: answer.citations.map((citation) => citation.toJson()).toList(),
    );
  }

  @override
  Future<void> deleteConversation({
    required String userId,
    required String conversationId,
  }) =>
      _requireQuestionDatabase().deleteAiChatConversation(
        userId: userId,
        conversationId: conversationId,
      );

  @override
  Future<int> syncChats(String userId) async {
    final database = _requireQuestionDatabase();
    final pending = await database.pendingAiChats(userId);
    final pendingDeletions = await database.pendingAiChatDeletions(userId);
    final pendingIds = pending
        .map((chat) => (chat['conversation'] as Map<String, Object?>)['id']!)
        .cast<String>()
        .toList(growable: false);
    final response = await _dio.post<dynamic>(
      '/questions/chats/sync',
      data: {
        'chats': pending,
        'deletedConversationIds': pendingDeletions,
      },
    );
    final data = _payload(response.data);
    final rawChats = data['chats'];
    if (rawChats is! List) {
      throw const FormatException('The chat sync response is invalid.');
    }
    final chats = rawChats.whereType<Map>().map((rawChat) {
      final chat = Map<String, dynamic>.from(rawChat);
      final conversation =
          Map<String, dynamic>.from(chat['conversation'] as Map);
      conversation['userId'] = userId;
      conversation['isSynced'] = true;
      final messages =
          (chat['messages'] as List).whereType<Map>().map((rawMessage) {
        final message = Map<String, dynamic>.from(rawMessage);
        message['conversationId'] = conversation['id'];
        message['isSynced'] = true;
        return message;
      }).toList(growable: false);
      return {'conversation': conversation, 'messages': messages};
    }).toList(growable: false);
    await database.mergeSyncedAiChats(userId: userId, conversations: chats);
    await database.markAiChatsSynced(
      userId: userId,
      conversationIds: pendingIds,
    );
    await database.markAiChatDeletionsSynced(
      userId: userId,
      conversationIds: pendingDeletions,
    );
    return chats.length;
  }

  @override
  Future<int> cachedQuestionCount() =>
      _requireQuestionDatabase().questionCount();

  @override
  Future<List<QuizCategory>> availableQuizCategories() =>
      _requireQuestionDatabase().availableQuizCategories();

  @override
  Future<int> getQuizDurationMinutes({
    required int year,
    required String subject,
  }) =>
      _requireQuestionDatabase().getQuizDurationMinutes(
        year: year,
        subject: subject,
      );

  @override
  Future<void> configureQuizDuration({
    required int year,
    required String subject,
    required int durationMinutes,
  }) =>
      _requireQuestionDatabase().configureQuizDuration(
        year: year,
        subject: subject,
        durationMinutes: durationMinutes,
      );

  @override
  Future<QuizSession?> findActiveQuizSession({
    required int year,
    required String subject,
    required QuizMode mode,
  }) =>
      _requireQuestionDatabase().findActiveQuizSession(
        year: year,
        subject: subject,
        mode: mode,
      );

  @override
  Future<QuizSession> startQuizSession({
    required int year,
    required String subject,
    required List<ExamQuestion> questions,
    required QuizMode mode,
    required int durationMinutes,
    DateTime? startedAt,
  }) =>
      _requireQuestionDatabase().startQuizSession(
        year: year,
        subject: subject,
        questions: questions,
        mode: mode,
        durationMinutes: durationMinutes,
        startedAt: startedAt,
      );

  @override
  Future<QuizSession> getQuizSession(int sessionId) =>
      _requireQuestionDatabase().getQuizSession(sessionId);

  @override
  Future<List<ExamQuestion>> getSessionQuestions(QuizSession session) =>
      _requireQuestionDatabase().getSessionQuestions(session);

  @override
  Future<void> saveQuizProgress({
    required int sessionId,
    required int currentIndex,
    required Map<String, String> selectedOptions,
  }) =>
      _requireQuestionDatabase().saveQuizProgress(
        sessionId: sessionId,
        currentIndex: currentIndex,
        selectedOptions: selectedOptions,
      );

  @override
  Future<PracticeAttemptResult> completeQuizSession({
    required int sessionId,
    required List<ExamQuestion> questions,
    DateTime? completedAt,
  }) =>
      _requireQuestionDatabase().completeQuizSession(
        sessionId: sessionId,
        questions: questions,
        completedAt: completedAt,
      );

  @override
  Future<List<ExamQuestion>> getQuizQuestions({
    required int year,
    required String subject,
  }) =>
      _requireQuestionDatabase().getQuizQuestions(
        year: year,
        subject: subject,
      );

  @override
  Future<QuestionBankSyncResult> syncQuestionBank({
    bool force = false,
  }) async {
    final database = _requireQuestionDatabase();
    final cachedCount = await database.questionCount();
    final lastSync = await database.lastSyncedAt();
    final syncPolicyVersion = await database.questionBankSyncPolicyVersion();
    final now = DateTime.now();
    if (!force &&
        syncPolicyVersion == _questionBankSyncPolicyVersion &&
        cachedCount > 0 &&
        lastSync != null &&
        now.difference(lastSync) < const Duration(hours: 24)) {
      return QuestionBankSyncResult(
        questionCount: cachedCount,
        usedOfflineCache: false,
      );
    }

    final cachedQuestions = await database.allQuestions();
    try {
      final questions = <ExamQuestion>[];
      String? cursor;
      do {
        final response = await _dio.get<dynamic>(
          '/questions/library',
          queryParameters: {
            'limit': 100,
            if (cursor != null) 'cursor': cursor,
          },
        );
        final data = _payload(response.data);
        final rawItems = data['items'];
        if (rawItems is! List) {
          throw const FormatException(
            'The downloaded question-library page is invalid.',
          );
        }
        questions.addAll(
          rawItems.whereType<Map>().map((item) => ExamQuestion.fromJson(
                Map<String, dynamic>.from(item),
              )),
        );
        cursor =
            data['nextCursor'] is String ? data['nextCursor'] as String : null;
      } while (cursor != null);

      final questionsWithReusedImages =
          await _reuseCachedImageFiles(questions, cachedQuestions);
      final questionsWithLocalImages =
          await _downloadQuestionImages(questionsWithReusedImages);
      await database.replaceQuestionBank(
        questionsWithLocalImages,
        syncedAt: now,
        syncPolicyVersion: _questionBankSyncPolicyVersion,
      );
      return QuestionBankSyncResult(
        questionCount: questionsWithLocalImages.length,
        usedOfflineCache: false,
      );
    } on DioException catch (error) {
      if (_isConnectionFailure(error) && cachedCount > 0) {
        return QuestionBankSyncResult(
          questionCount: cachedCount,
          usedOfflineCache: true,
        );
      }
      throw AuthException(_messageFor(error));
    }
  }

  @override
  Future<PracticeAttemptResult> submitAttempt({
    required List<ExamQuestion> questions,
    required Map<String, String> selectedOptions,
    required DateTime startedAt,
  }) {
    return _requireQuestionDatabase().recordAttempt(
      questions: questions,
      selectedOptions: selectedOptions,
      startedAt: startedAt,
    );
  }

  @override
  Future<void> logout() async {
    Object? failure;
    try {
      await _post('/auth/logout', {});
    } catch (error) {
      failure = error;
    } finally {
      await _clearSession();
    }
    if (failure != null) throw failure;
  }

  @override
  Future<void> requestPasswordReset({required String phone}) async {
    await _post('/auth/forgot-password', {'phone': phone});
  }

  @override
  Future<void> verifyPasswordResetOtp({
    required String phone,
    required String otp,
  }) async {
    await _post('/auth/verify-reset-otp', {
      'phone': phone,
      'otp': otp,
    });
  }

  @override
  Future<void> resetPassword({
    required String phone,
    required String otp,
    required String password,
  }) async {
    await _post('/auth/reset-password', {
      'phone': phone,
      'otp': otp,
      'password': password,
    });
  }

  Future<Response<dynamic>> _post(
    String path,
    Map<String, dynamic> data,
  ) async {
    try {
      final response = await _dio.post<dynamic>(
        path,
        data: data,
        options: Options(
          extra: {
            'skipAuth': path.startsWith('/auth/') && path != '/auth/logout',
          },
        ),
      );
      final body = response.data;
      if (body is Map && body['success'] == false) {
        throw AuthException(
          body['message']?.toString() ?? 'The request could not be completed.',
        );
      }
      return response;
    } on DioException catch (error) {
      final body = error.response?.data;
      if (body is Map && body['code'] == 'PAID_ACCESS_LIMIT') {
        throw PaidAccessLimitException(
          body['message'] is String
              ? body['message'] as String
              : 'Unlock full access to continue.',
        );
      }
      if (body is Map && body['code'] == 'GUEST_DAILY_LIMIT') {
        throw GuestDailyLimitException(
          body['message'] is String
              ? body['message'] as String
              : "You have used today's guest limit. Create an account to continue.",
        );
      }
      if (body is Map && body['code'] == 'PAYMENT_REQUIRED') {
        final payment = body['payment'];
        if (payment is! Map) {
          throw const AuthException('The payment response is invalid.');
        }
        throw PaymentRequiredException(
          payment: PaymentInfo.fromJson(Map<String, dynamic>.from(payment)),
          message: body['message'] is String
              ? body['message'] as String
              : 'Submit your payment to request account approval.',
        );
      }
      throw AuthException(_messageFor(error));
    }
  }

  Future<String> _refreshAccessToken() {
    return _refreshInProgress ??= _performRefresh().whenComplete(() {
      _refreshInProgress = null;
    });
  }

  Future<String> _ensureGuestInstallationId() async {
    final existing = await _storage.read(key: _guestIdKey);
    if (existing != null && existing.isNotEmpty) return existing;
    final random = Random.secure();
    final bytes = List<int>.generate(16, (_) => random.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    final hex =
        bytes.map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();
    final guestId = '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
        '${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
    await _storage.write(key: _guestIdKey, value: guestId);
    return guestId;
  }

  Future<void> _moveGuestChatsToAccount(String accountId) async {
    final guestId = await _storage.read(key: _guestIdKey);
    final questionDatabase = _questionDatabase;
    if (guestId == null || accountId.isEmpty || questionDatabase == null) {
      return;
    }
    await questionDatabase.transferAiChats(
      fromUserId: 'guest:$guestId',
      toUserId: accountId,
    );
  }

  Future<String> _performRefresh() async {
    final refreshToken = await _storage.read(key: _refreshTokenKey);
    if (refreshToken == null || refreshToken.isEmpty) {
      throw const AuthException(
        'Your session has expired. Please sign in again.',
      );
    }
    late final Response<dynamic> response;
    try {
      response = await _dio.fetch<dynamic>(
        RequestOptions(
          path: '/auth/refresh',
          method: 'POST',
          baseUrl: _dio.options.baseUrl,
          data: {'refreshToken': refreshToken},
          extra: {'skipAuth': true},
          headers: const {
            'Accept': 'application/json',
            'Content-Type': 'application/json',
          },
        ),
      );
    } on DioException catch (error) {
      if (error.response?.statusCode == 401) {
        await _clearSession();
      }
      rethrow;
    }
    final data = _payload(response.data);
    final accessToken = _stringValue(data['accessToken'] ?? data['token']);
    if (accessToken == null || accessToken.isEmpty) {
      throw const AuthException('The server returned an invalid session.');
    }
    await _storage.write(key: _accessTokenKey, value: accessToken);
    final nextRefreshToken = _stringValue(data['refreshToken']);
    if (nextRefreshToken != null) {
      await _storage.write(key: _refreshTokenKey, value: nextRefreshToken);
    }
    return accessToken;
  }

  Future<void> _saveTokens(Map<String, dynamic> data) async {
    final accessToken = _stringValue(data['accessToken'] ?? data['token']);
    final refreshToken = _stringValue(data['refreshToken']);
    if (accessToken == null || accessToken.isEmpty) {
      throw const AuthException(
        'The server did not return an access token. Please try again later.',
      );
    }
    await _storage.write(key: _accessTokenKey, value: accessToken);
    if (refreshToken != null && refreshToken.isNotEmpty) {
      await _storage.write(key: _refreshTokenKey, value: refreshToken);
    }
  }

  Future<void> _saveStudent(Student student) async {
    await _storage.write(
      key: _studentKey,
      value: jsonEncode(student.toJson()),
    );
  }

  Future<void> _clearSession() async {
    await _storage.delete(key: _accessTokenKey);
    await _storage.delete(key: _refreshTokenKey);
    await _storage.delete(key: _studentKey);
  }

  QuestionDatabase _requireQuestionDatabase() {
    final database = _questionDatabase;
    if (database == null) {
      throw StateError('The local question database has not been configured.');
    }
    return database;
  }

  Future<List<ExamQuestion>> _downloadQuestionImages(
    List<ExamQuestion> questions,
  ) async {
    final imageDirectory = _imageDirectory ??
        Directory(path.join(
          (await getApplicationSupportDirectory()).path,
          'question_images',
        ));
    await imageDirectory.create(recursive: true);

    final updatedImages = questions
        .map((question) => List<ExamQuestionImage>.of(question.images))
        .toList();
    final pending = <_QuestionImageDownload>[];
    var fileIndex = 0;
    for (var questionIndex = 0;
        questionIndex < questions.length;
        questionIndex += 1) {
      for (var imageIndex = 0;
          imageIndex < questions[questionIndex].images.length;
          imageIndex += 1) {
        final image = questions[questionIndex].images[imageIndex];
        final existingPath = image.localPath;
        if (existingPath != null && await File(existingPath).exists()) {
          continue;
        }

        final uri = Uri.tryParse(image.url);
        if (uri == null ||
            uri.scheme != 'https' ||
            uri.host != 'res.cloudinary.com') {
          throw const FormatException(
            'A question image URL is not a trusted Cloudinary HTTPS URL.',
          );
        }
        final extension = path.extension(uri.path);
        if (!const {'.png', '.jpg', '.jpeg', '.webp'}.contains(extension)) {
          throw const FormatException(
            'A downloaded question image has an unsupported file type.',
          );
        }
        final targetPath = path.join(
          imageDirectory.path,
          '${fileIndex++}_${image.url.hashCode.abs().toRadixString(16)}$extension',
        );
        pending.add(_QuestionImageDownload(
          questionIndex: questionIndex,
          imageIndex: imageIndex,
          image: image,
          targetPath: targetPath,
        ));
      }
    }

    for (var start = 0; start < pending.length; start += 8) {
      final batch = pending.skip(start).take(8);
      await Future.wait(batch.map((download) async {
        await _imageDio.download(download.image.url, download.targetPath);
        updatedImages[download.questionIndex][download.imageIndex] =
            ExamQuestionImage(
          url: download.image.url,
          mimeType: download.image.mimeType,
          label: download.image.label,
          choiceLabel: download.image.choiceLabel,
          localPath: download.targetPath,
        );
      }));
    }

    return [
      for (var index = 0; index < questions.length; index += 1)
        questions[index].copyWith(images: updatedImages[index]),
    ];
  }

  Future<List<ExamQuestion>> _reuseCachedImageFiles(
    List<ExamQuestion> questions,
    List<ExamQuestion> cachedQuestions,
  ) async {
    final pathsByUrl = <String, String>{};
    for (final question in cachedQuestions) {
      for (final image in question.images) {
        final localPath = image.localPath;
        if (localPath != null) pathsByUrl[image.url] = localPath;
      }
    }
    return [
      for (final question in questions)
        question.copyWith(
          images: [
            for (final image in question.images)
              ExamQuestionImage(
                url: image.url,
                mimeType: image.mimeType,
                label: image.label,
                choiceLabel: image.choiceLabel,
                localPath: pathsByUrl[image.url],
              ),
          ],
        ),
    ];
  }

  static Map<String, dynamic> _payload(dynamic body) {
    if (body is! Map) {
      throw const AuthException('The server returned an invalid response.');
    }
    final root = Map<String, dynamic>.from(body);
    final data = root['data'];
    if (data is Map) return Map<String, dynamic>.from(data);
    return root;
  }

  static Student _studentFrom(
    Map<String, dynamic> data, {
    String? phone,
    String? email,
  }) {
    final user = data['user'];
    final source = user is Map ? Map<String, dynamic>.from(user) : data;
    final student = Student.fromJson(source);
    return Student(
      id: student.id,
      name: student.name.isEmpty ? 'Student' : student.name,
      phone: student.phone.isEmpty ? phone ?? '' : student.phone,
      email: student.email.isEmpty ? email ?? '' : student.email,
      hasPaidAccess: student.hasPaidAccess,
      paymentRequired: student.paymentRequired,
    );
  }

  static StudyMaterial _studyMaterialFrom(
    Map<String, dynamic> data, {
    required bool previewOnly,
    required int? previewPageLimit,
  }) {
    final material = StudyMaterial.fromJson(data);
    return StudyMaterial(
      id: material.id,
      title: material.title,
      subject: material.subject,
      grade: material.grade,
      fileUrl: material.fileUrl,
      examYear: material.examYear,
      previewOnly: previewOnly,
      previewPageLimit: previewPageLimit,
    );
  }

  static String? _stringValue(dynamic value) => value is String ? value : null;

  static bool _isConnectionFailure(DioException error) =>
      error.type == DioExceptionType.connectionError ||
      error.type == DioExceptionType.connectionTimeout ||
      error.type == DioExceptionType.sendTimeout ||
      error.type == DioExceptionType.receiveTimeout;

  static String _messageFor(DioException error) {
    final body = error.response?.data;
    if (body is Map && body['message'] is String) {
      return body['message'] as String;
    }
    if (_isConnectionFailure(error)) {
      return 'Unable to connect. Check your internet connection and try again.';
    }
    return 'Unable to complete the request. Please try again.';
  }
}

class _QuestionImageDownload {
  const _QuestionImageDownload({
    required this.questionIndex,
    required this.imageIndex,
    required this.image,
    required this.targetPath,
  });

  final int questionIndex;
  final int imageIndex;
  final ExamQuestionImage image;
  final String targetPath;
}

class AuthException implements Exception {
  const AuthException(this.message);

  final String message;

  @override
  String toString() => message;
}
