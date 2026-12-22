const freeAccountPracticeAttemptsPerDay = 3;

class GuestAccessSettings {
  const GuestAccessSettings({
    required this.enabled,
    required this.aiQuestionsPerDay,
    required this.sampleExercisesPerDay,
    required this.practiceQuestionLimit,
    required this.textbookPreviewCount,
    required this.textbookPreviewPages,
    this.installationId,
  });

  const GuestAccessSettings.defaults()
      : enabled = true,
        aiQuestionsPerDay = 3,
        sampleExercisesPerDay = 1,
        practiceQuestionLimit = 10,
        textbookPreviewCount = 1,
        textbookPreviewPages = 5,
        installationId = null;

  final String? installationId;
  final bool enabled;
  final int aiQuestionsPerDay;
  final int sampleExercisesPerDay;
  final int practiceQuestionLimit;
  final int textbookPreviewCount;
  final int textbookPreviewPages;

  factory GuestAccessSettings.fromJson(Map<String, dynamic> json) {
    final settings = GuestAccessSettings(
      enabled: json['enabled'] as bool,
      aiQuestionsPerDay: json['aiQuestionsPerDay'] as int,
      sampleExercisesPerDay: json['sampleExercisesPerDay'] as int,
      practiceQuestionLimit: json['practiceQuestionLimit'] as int,
      textbookPreviewCount: json['textbookPreviewCount'] as int,
      textbookPreviewPages: json['textbookPreviewPages'] as int,
      installationId: json['installationId'] as String?,
    );
    if (settings.aiQuestionsPerDay < 0 ||
        settings.sampleExercisesPerDay < 0 ||
        settings.practiceQuestionLimit < 1 ||
        settings.textbookPreviewCount < 0 ||
        settings.textbookPreviewPages < 1) {
      throw const FormatException('Guest access settings are invalid.');
    }
    return settings;
  }

  Map<String, dynamic> toJson() => {
        'enabled': enabled,
        'aiQuestionsPerDay': aiQuestionsPerDay,
        'sampleExercisesPerDay': sampleExercisesPerDay,
        'practiceQuestionLimit': practiceQuestionLimit,
        'textbookPreviewCount': textbookPreviewCount,
        'textbookPreviewPages': textbookPreviewPages,
      };

  GuestAccessSettings withInstallationId(String id) => GuestAccessSettings(
        enabled: enabled,
        aiQuestionsPerDay: aiQuestionsPerDay,
        sampleExercisesPerDay: sampleExercisesPerDay,
        practiceQuestionLimit: practiceQuestionLimit,
        textbookPreviewCount: textbookPreviewCount,
        textbookPreviewPages: textbookPreviewPages,
        installationId: id,
      );
}
