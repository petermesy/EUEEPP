class StudyMaterial {
  const StudyMaterial({
    required this.id,
    required this.title,
    required this.subject,
    required this.grade,
    required this.fileUrl,
    this.examYear,
    this.previewOnly = false,
    this.previewPageLimit,
  });

  final String id;
  final String title;
  final String subject;
  final String grade;
  final String fileUrl;
  final int? examYear;
  final bool previewOnly;
  final int? previewPageLimit;

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'subject': subject,
        'grade': grade,
        'fileUrl': fileUrl,
        'examYear': examYear,
        'previewOnly': previewOnly,
        'previewPageLimit': previewPageLimit,
      };

  factory StudyMaterial.fromJson(Map<String, dynamic> json) {
    final id = json['id'];
    final title = json['title'];
    final subject = json['subject'];
    final grade = json['grade'];
    final fileUrl = json['fileUrl'];
    final examYear = json['examYear'];
    final previewOnly = json['previewOnly'];
    final previewPageLimit = json['previewPageLimit'];
    if ([id, title, subject, grade, fileUrl].any((value) => value is! String)) {
      throw const FormatException('The textbook record is invalid.');
    }
    if (examYear != null && examYear is! int) {
      throw const FormatException('The textbook year is invalid.');
    }
    if (previewOnly != null && previewOnly is! bool) {
      throw const FormatException('The textbook preview flag is invalid.');
    }
    if (previewPageLimit != null &&
        (previewPageLimit is! int || previewPageLimit < 1)) {
      throw const FormatException('The textbook preview limit is invalid.');
    }
    return StudyMaterial(
      id: id as String,
      title: title as String,
      subject: subject as String,
      grade: grade as String,
      fileUrl: fileUrl as String,
      examYear: examYear as int?,
      previewOnly: previewOnly == true,
      previewPageLimit: previewPageLimit as int?,
    );
  }
}
