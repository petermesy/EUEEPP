String? normalizeEthiopianPhone(String value) {
  final compact = value.trim().replaceAll(RegExp(r'[\s()-]'), '');
  if (RegExp(r'^09\d{8}$').hasMatch(compact)) {
    return '+251${compact.substring(1)}';
  }
  if (RegExp(r'^9\d{8}$').hasMatch(compact)) {
    return '+251$compact';
  }
  if (RegExp(r'^\+2519\d{8}$').hasMatch(compact)) {
    return compact;
  }
  return null;
}
