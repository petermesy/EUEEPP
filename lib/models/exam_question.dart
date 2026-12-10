class ExamQuestion {
  const ExamQuestion({
    required this.id,
    required this.questionText,
    required this.options,
    required this.reviewStatus,
    required this.sourceYear,
    required this.subject,
    required this.sourceFile,
    this.answer,
    this.explanation,
    this.passage,
    this.instructions,
    this.grade,
    this.topic,
    this.questionNumber,
    this.page,
    this.hasVisuals = false,
    this.images = const [],
  });

  final String id;
  final String questionText;
  final Map<String, String?> options;
  final String reviewStatus;
  final int sourceYear;
  final String subject;
  final String sourceFile;
  final String? answer;
  final String? explanation;
  final String? passage;
  final String? instructions;
  final String? grade;
  final String? topic;
  final int? questionNumber;
  final int? page;
  final bool hasVisuals;
  final List<ExamQuestionImage> images;

  List<ExamQuestionImage> get displayImages {
    final completeQuestionIndex =
        images.indexWhere((image) => image.label == 'complete-question');
    return completeQuestionIndex < 0 ? images : [images[completeQuestionIndex]];
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'questionText': questionText,
        'options': options,
        'reviewStatus': reviewStatus,
        'answer': answer,
        'explanation': explanation,
        'passage': passage,
        'instructions': instructions,
        'hasVisuals': hasVisuals,
        'source': {
          'year': sourceYear,
          'subject': subject,
          'file': sourceFile,
          'grade': grade,
          'topic': topic,
          'questionNumber': questionNumber,
          'page': page,
        },
        'images': images.map((image) => image.toJson()).toList(),
      };

  ExamQuestion copyWith({List<ExamQuestionImage>? images}) => ExamQuestion(
        id: id,
        questionText: questionText,
        options: options,
        reviewStatus: reviewStatus,
        sourceYear: sourceYear,
        subject: subject,
        sourceFile: sourceFile,
        answer: answer,
        explanation: explanation,
        passage: passage,
        instructions: instructions,
        grade: grade,
        topic: topic,
        questionNumber: questionNumber,
        page: page,
        hasVisuals: hasVisuals,
        images: images ?? this.images,
      );

  factory ExamQuestion.fromJson(Map<String, dynamic> json) {
    final rawOptions = json['options'];
    final source = json['source'];
    final rawImages = json['images'];
    if (rawOptions is! Map || source is! Map || rawImages is! List) {
      throw const FormatException('The question result is incomplete.');
    }

    final options = <String, String?>{};
    for (final entry in rawOptions.entries) {
      if (entry.key is String) {
        options[entry.key as String] =
            entry.value is String ? entry.value as String : null;
      }
    }

    return ExamQuestion(
      id: _string(json['id']),
      questionText: _string(json['questionText']),
      options: options,
      reviewStatus: _string(json['reviewStatus']),
      sourceYear: _integer(source['year']) ?? 0,
      subject: _string(source['subject']),
      sourceFile: _string(source['file']),
      answer: _nullableString(json['answer']),
      explanation: _nullableString(json['explanation']),
      passage: _nullableString(json['passage']),
      instructions: _nullableString(json['instructions']),
      grade: _nullableString(source['grade']),
      topic: _nullableString(source['topic']),
      questionNumber: _integer(source['questionNumber']),
      page: _integer(source['page']),
      hasVisuals: json['hasVisuals'] == true,
      images: rawImages
          .whereType<Map>()
          .map(
            (image) =>
                ExamQuestionImage.fromJson(Map<String, dynamic>.from(image)),
          )
          .toList(growable: false),
    );
  }

  static String _string(dynamic value) => value is String ? value : '';

  static String? _nullableString(dynamic value) =>
      value is String ? value : null;

  static int? _integer(dynamic value) => value is int ? value : null;
}

class ExamQuestionImage {
  const ExamQuestionImage({
    required this.url,
    required this.mimeType,
    this.label,
    this.choiceLabel,
    this.localPath,
  });

  final String url;
  final String mimeType;
  final String? label;
  final String? choiceLabel;
  final String? localPath;

  Map<String, dynamic> toJson() => {
        'url': url,
        'mimeType': mimeType,
        'label': label,
        'choiceLabel': choiceLabel,
        'localPath': localPath,
      };

  factory ExamQuestionImage.fromJson(Map<String, dynamic> json) {
    return ExamQuestionImage(
      url: json['url'] is String ? json['url'] as String : '',
      mimeType: json['mimeType'] is String ? json['mimeType'] as String : '',
      label: json['label'] is String ? json['label'] as String : null,
      choiceLabel:
          json['choiceLabel'] is String ? json['choiceLabel'] as String : null,
      localPath:
          json['localPath'] is String ? json['localPath'] as String : null,
    );
  }
}

class QuestionSearchResult {
  const QuestionSearchResult({
    required this.status,
    required this.answer,
    required this.generatedContent,
    required this.items,
  });

  final String status;
  final String answer;
  final bool generatedContent;
  final List<ExamQuestion> items;

  factory QuestionSearchResult.fromJson(Map<String, dynamic> json) {
    final rawItems = json['items'];
    if (rawItems is! List) {
      throw const FormatException('The question search response is invalid.');
    }
    return QuestionSearchResult(
      status:
          json['status'] is String ? json['status'] as String : 'no_results',
      answer: json['answer'] is String ? json['answer'] as String : '',
      generatedContent: json['generatedContent'] == true,
      items: rawItems
          .whereType<Map>()
          .map(
            (item) => ExamQuestion.fromJson(Map<String, dynamic>.from(item)),
          )
          .toList(growable: false),
    );
  }
}

class QuestionAnswerResult {
  const QuestionAnswerResult({
    required this.status,
    required this.answer,
    required this.generatedContent,
    required this.citations,
  });

  final String status;
  final String answer;
  final bool generatedContent;
  final List<QuestionCitation> citations;

  factory QuestionAnswerResult.fromJson(Map<String, dynamic> json) {
    final rawCitations = json['citations'];
    if (rawCitations is! List) {
      throw const FormatException('The AI answer response is invalid.');
    }
    return QuestionAnswerResult(
      status:
          json['status'] is String ? json['status'] as String : 'no_results',
      answer: json['answer'] is String ? json['answer'] as String : '',
      generatedContent: json['generatedContent'] == true,
      citations: rawCitations
          .whereType<Map>()
          .map(
            (citation) =>
                QuestionCitation.fromJson(Map<String, dynamic>.from(citation)),
          )
          .toList(growable: false),
    );
  }
}

class QuestionCitation {
  const QuestionCitation({
    required this.sourceId,
    required this.questionId,
    required this.questionText,
    required this.year,
    required this.subject,
    this.questionNumber,
    this.page,
    this.file,
  });

  final String sourceId;
  final String questionId;
  final String questionText;
  final int year;
  final String subject;
  final int? questionNumber;
  final int? page;
  final String? file;

  factory QuestionCitation.fromJson(Map<String, dynamic> json) {
    final source = json['source'];
    if (source is! Map) {
      throw const FormatException('The AI answer citation is invalid.');
    }
    return QuestionCitation(
      sourceId: json['sourceId'] is String ? json['sourceId'] as String : '',
      questionId:
          json['questionId'] is String ? json['questionId'] as String : '',
      questionText:
          json['questionText'] is String ? json['questionText'] as String : '',
      year: source['year'] is int ? source['year'] as int : 0,
      subject: source['subject'] is String ? source['subject'] as String : '',
      questionNumber: source['questionNumber'] is int
          ? source['questionNumber'] as int
          : null,
      page: source['page'] is int ? source['page'] as int : null,
      file: source['file'] is String ? source['file'] as String : null,
    );
  }

  Map<String, dynamic> toJson() => {
        'sourceId': sourceId,
        'questionId': questionId,
        'questionText': questionText,
        'source': {
          'year': year,
          'subject': subject,
          'questionNumber': questionNumber,
          'page': page,
          'file': file,
        },
      };
}
