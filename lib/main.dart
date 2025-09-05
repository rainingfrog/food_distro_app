import 'package:flutter/material.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'app.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Hive.initFlutter();
  final familiesBox = await Hive.openBox('families');

  // Migrate old records
  for (int i = 0; i < familiesBox.length; i++) {
    final record = familiesBox.getAt(i);
    if (record is Map && record.containsKey('name')) {
      final oldName = (record['name'] ?? '').toString().trim();

      if (oldName.isNotEmpty) {
        final parts = oldName.split(' ');

        String firstName = '';
        String middleName = '';
        String lastName = '';

        if (parts.length == 1) {
          lastName = parts[0];
        } else if (parts.length == 2) {
          firstName = parts[0];
          lastName = parts[1];
        } else if (parts.length >= 3) {
          firstName = parts[0];
          middleName = parts.sublist(1, parts.length - 1).join(' ');
          lastName = parts.last;
        }

        record['firstName'] = firstName;
        record['middleName'] = middleName;
        record['lastName'] = lastName;
        record.remove('name');

        familiesBox.putAt(i, record);
      }
    }
  }

  runApp(FamilyInventoryApp());
}