import 'package:flutter/material.dart';
import 'package:hive/hive.dart';
import '../utils/string_extensions.dart';

class AddFamilyPage extends StatefulWidget {
  final bool isEdit;
  final int? index;
  final Map<String, dynamic>? initialData;

  AddFamilyPage({this.isEdit = false, this.index, this.initialData});

  @override
  _AddFamilyPageState createState() => _AddFamilyPageState();
}

class _AddFamilyPageState extends State<AddFamilyPage> {
  final _formKey = GlobalKey<FormState>();
  late final Map<String, TextEditingController> _fields;

  @override
  void initState() {
    super.initState();
    _fields = Map.fromIterable([
      'lastName', 'firstName', 'middleName',
      'pickupBy', 'additionalNames', 'relationship', 'ages',
      'address', 'county', 'phone', 'under18', 'over18', 'over65', 'bags', 'date',
    ], value: (field) => TextEditingController(text: widget.initialData?[field] ?? ''));
  }

  void _saveFamily(BuildContext context) {
    if (!_formKey.currentState!.validate()) return;

    final Map<String, dynamic> family = {};
    _fields.forEach((key, controller) => family[key] = controller.text.trim());
    family['pickedUp'] = widget.initialData?['pickedUp'] ?? false;
    family['pickupHistory'] = widget.initialData?['pickupHistory'] ?? [];

    final box = Hive.box('families');
    if (widget.isEdit && widget.index != null) {
      box.putAt(widget.index!, family);
    } else {
      box.add(family);
    }

    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(widget.isEdit ? 'Family updated!' : 'Family saved!'),
    ));

    Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(widget.isEdit ? 'Edit Family' : 'Add Family')),
      body: Padding(
        padding: const EdgeInsets.all(16.0),
        child: Form(
          key: _formKey,
          child: ListView(
            children: [
              ..._fields.entries.map((entry) {
                return Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8.0),
                  child: TextFormField(
                    controller: entry.value,
                    decoration: InputDecoration(
                      labelText: entry.key.replaceAllMapped(
                        RegExp(r'([a-z])([A-Z])'),
                            (m) => "${m[1]} ${m[2]}",
                      ).capitalizeWords(),
                    ),
                    validator: (value) => value == null || value.trim().isEmpty ? 'Required' : null,
                  ),
                );
              }).toList(),
              SizedBox(height: 20),
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8.0),
                child: ElevatedButton(
                  onPressed: () => _saveFamily(context),
                  child: Text(widget.isEdit ? 'Update' : 'Save'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
