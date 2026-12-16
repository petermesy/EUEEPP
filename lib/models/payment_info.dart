class PaymentInfo {
  const PaymentInfo({
    required this.status,
    required this.amountEtb,
    required this.botUsername,
    this.reference,
    this.verificationMessage,
  });

  final String status;
  final int amountEtb;
  final String botUsername;
  final String? reference;
  final String? verificationMessage;

  bool get receiptPendingReview => status == 'PENDING_REVIEW';
  bool get verificationInProgress => status == 'VERIFYING';
  bool get approved => status == 'APPROVED';

  factory PaymentInfo.fromJson(Map<String, dynamic> json) {
    final status = json['status'];
    final amount = json['amountEtb'];
    final botUsername = json['botUsername'];
    final reference = json['reference'];
    final verificationMessage = json['verificationMessage'];
    if (status is! String ||
        amount is! int ||
        botUsername is! String ||
        (reference != null && reference is! String) ||
        (verificationMessage != null && verificationMessage is! String)) {
      throw const FormatException('The payment response is invalid.');
    }
    return PaymentInfo(
      status: status,
      amountEtb: amount,
      botUsername: botUsername,
      reference: reference as String?,
      verificationMessage: verificationMessage as String?,
    );
  }
}

class PaymentRequiredException implements Exception {
  const PaymentRequiredException({
    required this.payment,
    required this.message,
  });

  final PaymentInfo payment;
  final String message;

  @override
  String toString() => message;
}
