String? validatePhone(String value) {
  final digits = value.replaceAll(RegExp(r'\D'), '');
  if (digits.isEmpty) return 'Enter your phone number';
  if (digits.length < 10) return 'Enter a valid 10-digit number';
  if (digits.length > 10) return 'Enter a valid 10-digit number';
  return null;
}

String? validateOtp(String value) {
  if (value.length != 4) return 'Enter the 4-digit code';
  if (!RegExp(r'^\d{4}$').hasMatch(value)) return 'Code must be numeric';
  return null;
}

String? validateRequired(String value, String field) {
  if (value.trim().isEmpty) return 'Enter $field';
  return null;
}
