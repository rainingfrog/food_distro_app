String formatFullName(Map family) {
  final lastName = (family['lastName'] ?? '').toString().trim();
  final firstName = (family['firstName'] ?? '').toString().trim();
  final middleName = (family['middleName'] ?? '').toString().trim();

  if (lastName.isEmpty && firstName.isEmpty && middleName.isEmpty) {
    return 'Unknown';
  }

  final buffer = StringBuffer();

  if (lastName.isNotEmpty) buffer.write(lastName);
  if (firstName.isNotEmpty) buffer.write(', $firstName');
  if (middleName.isNotEmpty) buffer.write(' $middleName');

  return buffer.toString().trim();
}