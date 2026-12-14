class Student {
  const Student({
    this.id = '',
    required this.name,
    required this.phone,
    required this.email,
    this.isGuest = false,
    this.hasPaidAccess = false,
    this.paymentRequired = false,
  });

  final String id;
  final String name;
  final String phone;
  final String email;
  final bool isGuest;
  final bool hasPaidAccess;
  final bool paymentRequired;

  String get localUserKey {
    if (id.isNotEmpty) return id;
    if (email.isNotEmpty) return email.trim().toLowerCase();
    return phone.trim();
  }

  factory Student.fromJson(Map<String, dynamic> json) {
    return Student(
      id: json['id']?.toString() ?? '',
      name: json['name']?.toString() ?? '',
      phone: json['phone']?.toString() ?? '',
      email: json['email']?.toString() ?? '',
      isGuest: json['isGuest'] == true,
      hasPaidAccess: json['hasPaidAccess'] == true,
      paymentRequired: json['paymentRequired'] == true,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'phone': phone,
        'email': email,
        'isGuest': isGuest,
        'hasPaidAccess': hasPaidAccess,
        'paymentRequired': paymentRequired,
      };
}
