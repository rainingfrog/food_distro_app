import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:csv/csv.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:hive_flutter/adapters.dart';

import 'add_family_page.dart';
import '../utils/bag_calculator.dart';
import '../utils/name_formatter.dart';

// ===== CSV helper for compute() (string conversion only) =====
String convertToCsv(List<List<String>> csvData) {
  return const ListToCsvConverter().convert(csvData);
}

class FamilyListPage extends StatefulWidget {
  final bool exportOnly;

  const FamilyListPage({this.exportOnly = false, super.key});

  @override
  State<FamilyListPage> createState() => _FamilyListPageState();
}

class _FamilyListPageState extends State<FamilyListPage> {
  bool _sortAscending = true;
  final _searchController = TextEditingController();
  String _searchQuery = '';
  final Map<int, bool> _selectedForDelete = {};
  bool _selectAll = false;
  bool _isExporting = false;

  // Select-all for Picked Up column
  bool _selectAllPickedUp = false;

  // ---- Cached visible rows + loading + debounce ----
  // Each visible row = {'index': int, 'record': Map}
  List<Map<String, dynamic>> _visible = [];
  bool _isLoading = false;
  Timer? _searchDebounce;

  // Horizontal scroll controller for Scrollbar + SingleChildScrollView
  final _hScroll = ScrollController();

  // PaginatedDataTable rows-per-page must match one of availableRowsPerPage
  int _rowsPerPage = PaginatedDataTable.defaultRowsPerPage; // 10 by default
  final List<int> _rowsPerPageOptions = const [5, 10, 25, 50];

  // Listen to Hive changes once
  late final ValueListenable _familiesListenable;

  int _toInt(dynamic v) {
    if (v == null) return 0;
    final s = v.toString().trim(); // <- trim fixes "1 " etc.
    return int.tryParse(s) ?? 0;
  }

  @override
  void initState() {
    super.initState();
    _familiesListenable = Hive.box('families').listenable();
    _familiesListenable.addListener(_onFamiliesChanged);

    // prime once after first frame
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _refreshVisible(Hive.box('families'));
    });
  }

  @override
  void dispose() {
    _hScroll.dispose();
    _searchDebounce?.cancel();
    _familiesListenable.removeListener(_onFamiliesChanged);
    super.dispose();
  }

  void _onFamiliesChanged() {
    if (mounted && !_isLoading) {
      _refreshVisible(Hive.box('families'));
    }
  }

  // Recompute visible list when data/search/sort changes
  Future<void> _refreshVisible(Box box) async {
    setState(() => _isLoading = true);

    final entries = box.values.toList().asMap().entries;

    // filter
    final qWords = _searchQuery.split(' ').where((w) => w.isNotEmpty).toList();
    bool matches(Map m) {
      final last = (m['lastName'] ?? '').toString().toLowerCase();
      final first = (m['firstName'] ?? '').toString().toLowerCase();
      final middle = (m['middleName'] ?? '').toString().toLowerCase();
      final full = '$last $first $middle';
      return qWords.every((w) => full.contains(w));
    }

    final filtered = <Map<String, dynamic>>[];
    for (final e in entries) {
      final m = e.value as Map;
      if (qWords.isEmpty || matches(m)) {
        filtered.add({'index': e.key, 'record': m});
      }
    }

    // sort
    int cmp(Map<String, dynamic> a, Map<String, dynamic> b, String k) {
      return ((a['record'] as Map)[k] ?? '')
          .toString()
          .toLowerCase()
          .compareTo(((b['record'] as Map)[k] ?? '').toString().toLowerCase());
    }

    filtered.sort((a, b) {
      var r = cmp(a, b, 'lastName');
      if (r == 0) r = cmp(a, b, 'firstName');
      if (r == 0) r = cmp(a, b, 'middleName');
      return _sortAscending ? r : -r;
    });

    if (!mounted) return;
    setState(() {
      _visible = filtered;
      _isLoading = false;
    });
  }

  void _onSearchChanged(String v, Box box) {
    _searchDebounce?.cancel();
    _searchQuery = v.trim().toLowerCase();
    _searchDebounce = Timer(const Duration(milliseconds: 200), () {
      if (mounted) _refreshVisible(box);
    });
  }

// ========== EXPORT (isolate wrapper for full gen+write) ==========
  Future<String> _exportCSVIsolate() async {
    final box = Hive.box('families');

    // Only export families that have picked up
    final families = box.values
        .where((f) => f is Map && f['pickedUp'] == true)
        .cast<Map>()
        .toList();

    if (families.isEmpty) {
      throw Exception('No families have picked up.');
    }

    // Do the heavy work off the UI thread
    return compute(_generateAndWriteCsv, families);
  }

// ========== (legacy) Export with compute() for string only ==========
  Future<void> _exportCSV() async {
    final box = Hive.box('families');
    final families = box.values
        .where((f) => f is Map && f['pickedUp'] == true)
        .cast<Map>()
        .toList();

    if (families.isEmpty) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('No data to export.')),
      );
      return;
    }

    int _toInt(dynamic v) {
      if (v == null) return 0;
      return int.tryParse(v.toString()) ?? 0;
    }

    final headers = [
      'lastName',
      'firstName',
      'middleName',
      'pickupBy',
      'additionalNames',
      'relationship',
      'ages',
      'address',
      'county',
      'phone',
      'under18',
      'over18',
      'over65',
      'bags',
      'date'
    ];

    final List<List<String>> csvData = [];

    final totalFamilies = families.length;
    var totalBags = 0;

    final now = DateTime.now();
    final formattedDate =
        '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';

    // Tally total bags using fresh calculations
    for (final family in families) {
      final under18 = _toInt(family['under18']);
      final over18  = _toInt(family['over18']);
      final over65  = _toInt(family['over65']);
      final bagCounts = calculateBags(over18 + over65, under18);
      totalBags += (bagCounts['brown'] ?? 0) + (bagCounts['white'] ?? 0);
    }

    csvData.add(['Total Families:', '$totalFamilies', 'Total Bags:', '$totalBags']);
    csvData.add([]);
    csvData.add(headers);

    // Rows
    for (final family in families) {
      final under18 = _toInt(family['under18']);
      final over18  = _toInt(family['over18']);
      final over65  = _toInt(family['over65']);

      final bagCounts = calculateBags(over18 + over65, under18);
      final familyBags = (bagCounts['brown'] ?? 0) + (bagCounts['white'] ?? 0);

      csvData.add([
        family['lastName']?.toString() ?? '',
        family['firstName']?.toString() ?? '',
        family['middleName']?.toString() ?? '',
        family['pickupBy']?.toString() ?? '',
        family['additionalNames']?.toString() ?? '',
        family['relationship']?.toString() ?? '',
        family['ages']?.toString() ?? '',
        family['address']?.toString() ?? '',
        family['county']?.toString() ?? '',
        family['phone']?.toString() ?? '',
        '$under18',
        '$over18',
        '$over65',
        '$familyBags',
        formattedDate,
      ]);
    }

    final csvString = await compute(convertToCsv, csvData);

    try {
      final downloadsDir = Directory('/storage/emulated/0/Download');
      final fileName = 'family_export_${DateTime.now().millisecondsSinceEpoch}.csv';
      final file = File('${downloadsDir.path}/$fileName');
      await file.writeAsString(csvString);

      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Exported to Downloads as $fileName')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Failed to save CSV: $e')),
      );
    }
  }

  void _togglePickedUp(Box box, int index, Map family) {
    setState(() {
      family['pickedUp'] = !(family['pickedUp'] ?? false);
      box.putAt(index, family);
    });
  }

  Future<void> _editFamily(int index, Map family) async {
    final updated = await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => AddFamilyPage(
          isEdit: true,
          index: index,
          initialData: Map<String, dynamic>.from(family),
        ),
      ),
    );
    if (updated == true) {
      // Rebuild + re-filter + re-sort the visible rows
      await _refreshVisible(Hive.box('families'));
    }
  }

  Future<void> _deleteFamily(int index) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete Family'),
        content: const Text('Are you sure you want to delete this family?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete', style: TextStyle(color: Colors.red)),
          ),
        ],
      ),
    );

    if (confirmed ?? false) {
      Hive.box('families').deleteAt(index);
      setState(() {});
      _refreshVisible(Hive.box('families'));
    }
  }

  Future<void> _importCSV() async {
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['csv', 'txt', 'xlsx'],
      );

      if (result == null || result.files.single.path == null) return;
      final path = result.files.single.path!;
      if (kDebugMode) print('Picked file: $path');

      final bytes = await File(path).readAsBytes();
      if (!mounted) return;

      // xlsx ZIP signature?
      if (bytes.length >= 4 &&
          bytes[0] == 0x50 &&
          bytes[1] == 0x4B &&
          bytes[2] == 0x03 &&
          bytes[3] == 0x04) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'The selected file looks like an Excel (.xlsx). Please save/export as CSV (UTF-8) and try again.',
            ),
          ),
        );
        return;
      }

      // decode tolerant
      String content;
      try {
        content = utf8.decode(bytes);
      } catch (e) {
        if (kDebugMode) print('utf8.decode failed: $e — trying allowMalformed');
        try {
          content = utf8.decode(bytes, allowMalformed: true);
        } catch (e2) {
          if (kDebugMode) print('utf8 allowMalformed failed: $e2 — falling back to latin1');
          content = latin1.decode(bytes);
        }
      }

      if (content.startsWith('\uFEFF')) content = content.substring(1);

      final rows = const CsvToListConverter().convert(content);
      if (rows.isEmpty || rows.length == 1) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('CSV has no data rows.')),
        );
        return;
      }

      String normalizeHeader(String h) {
        final key = h.trim().toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');
        switch (key) {
          case 'lastname':
          case 'last':
            return 'lastName';
          case 'firstname':
          case 'first':
            return 'firstName';
          case 'middlename':
          case 'middle':
            return 'middleName';
          case 'pickupby':
          case 'pickup':
            return 'pickupBy';
          case 'additionalnames':
          case 'additionalname':
          case 'additional':
            return 'additionalNames';
          case 'relationship':
            return 'relationship';
          case 'ages':
            return 'ages';
          case 'address':
            return 'address';
          case 'county':
            return 'county';
          case 'phone':
            return 'phone';
          case 'under18':
          case 'under18s':
          case 'under18years':
          case 'under':
            return 'under18';
          case 'over18':
          case 'over18s':
          case 'over':
            return 'over18';
          case 'over65':
          case 'over65s':
            return 'over65';
          case 'bags':
            return 'bags';
          case 'date':
            return 'date';
          default:
            return h.trim();
        }
      }

      final rawHeaders = rows.first.map((e) => e.toString()).toList();
      final headers = rawHeaders.map((h) => normalizeHeader(h)).toList();
      if (kDebugMode) print('Headers detected: $rawHeaders -> mapped to: $headers');

      final expectedKeys = [
        'lastName',
        'firstName',
        'middleName',
        'pickupBy',
        'additionalNames',
        'relationship',
        'ages',
        'address',
        'county',
        'phone',
        'under18',
        'over18',
        'over65',
        'bags',
        'date'
      ];

      final box = Hive.box('families');

      for (int i = 1; i < rows.length; i++) {
        final row = rows[i];
        final record = <String, dynamic>{};

        for (int j = 0; j < headers.length && j < row.length; j++) {
          final key = headers[j];
          record[key] = row[j]?.toString() ?? '';
        }

        for (final k in expectedKeys) {
          record[k] = record[k] ?? '';
        }

        record['pickedUp'] = false;
        record['pickupHistory'] = record['pickupHistory'] ?? [];

        box.add(record);
      }

      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('CSV import complete — ${rows.length - 1} row(s) added.')),
      );
      setState(() {});
      _refreshVisible(box);
    } catch (e, st) {
      if (kDebugMode) print('Import CSV error: $e\n$st');
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Error importing CSV: $e')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final box = Hive.box('families');

    if (widget.exportOnly) {
      // Only for the export-only path
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        await _exportCSV();
        if (!mounted) return;
        Navigator.pop(context);
      });

      return Scaffold(
        appBar: AppBar(title: const Text('Exporting...')),
        body: const Center(child: CircularProgressIndicator()),
      );
    }

    final pickedUpAllCount = box.values
        .where((f) => f is Map && (f['pickedUp'] == true))
        .length;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Family List'),
        actions: [
          IconButton(
            icon: const Icon(Icons.delete),
            tooltip: 'Delete Selected',
            onPressed: _selectedForDelete.isEmpty
                ? null
                : () async {
              final confirm = await showDialog<bool>(
                context: context,
                builder: (context) => AlertDialog(
                  title: const Text('Confirm Deletion'),
                  content: Text('Are you sure you want to delete ${_selectedForDelete.length} record(s)?'),
                  actions: [
                    TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
                    TextButton(
                      onPressed: () => Navigator.pop(context, true),
                      child: const Text('Delete', style: TextStyle(color: Colors.red)),
                    ),
                  ],
                ),
              );

              if (confirm == true) {
                final keys = _selectedForDelete.keys.toList()..sort((a, b) => b.compareTo(a));
                for (final index in keys) {
                  box.deleteAt(index);
                }
                setState(() {
                  _selectedForDelete.clear();
                  _selectAll = false;
                });
                _refreshVisible(box);
              }
            },
          ),
          IconButton(icon: const Icon(Icons.upload_file), tooltip: 'Import CSV', onPressed: _importCSV),
          IconButton(
            icon: const Icon(Icons.download),
            tooltip: 'Export CSV',
            onPressed: _isExporting
                ? null
                : () async {
              final confirm = await showDialog<bool>(
                context: context,
                builder: (context) => AlertDialog(
                  title: const Text('Export Picked-Up Families'),
                  content: const Text('Are you sure you want to export all families that have picked up today?'),
                  actions: [
                    TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
                    TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('Export')),
                  ],
                ),
              );
              if (confirm == true) {
                setState(() => _isExporting = true);
                try {
                  final fileName = await _exportCSVIsolate();
                  if (!mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text('Exported to Downloads as $fileName')),
                  );
                } catch (e) {
                  if (!mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text('Failed to save CSV: $e')),
                  );
                } finally {
                  if (mounted) setState(() => _isExporting = false);
                }
              }
            },
          ),
          IconButton(
            icon: const Icon(Icons.add),
            onPressed: () async {
              final added = await Navigator.push(
                context,
                MaterialPageRoute(builder: (context) => AddFamilyPage()),
              );
              if (added == true) setState(() {});
            },
          ),
          IconButton(
            icon: Icon(_sortAscending ? Icons.arrow_downward : Icons.arrow_upward),
            tooltip: 'Sort by Name',
            onPressed: () {
              setState(() {
                _sortAscending = !_sortAscending;
              });
              _refreshVisible(box);
            },
          ),
        ],
      ),
      body: Padding(
        padding: const EdgeInsets.all(12.0),
        child: Column(
          children: [
            TextField(
              controller: _searchController,
              decoration: const InputDecoration(
                labelText: 'Search Families',
                suffixIcon: Icon(Icons.search),
              ),
              onChanged: (v) => _onSearchChanged(v, box),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8.0),
              child: Text(
                'Total Families: ${_visible.length} •   Picked Up: $pickedUpAllCount',
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
            Expanded(
              child: _isLoading
                  ? const Center(child: CircularProgressIndicator())
                  : _buildPaginatedTable(box),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPaginatedTable(Box box) {
    final dataSource = _FamilyDataSource(
      rows: _visible,
      selectedForDelete: _selectedForDelete,
      onTogglePickedUpOne: (idx, rec) => _togglePickedUp(box, idx, rec),
      onToggleDeleteOne: (idx, checked) {
        setState(() {
          if (checked) {
            _selectedForDelete[idx] = true;
          } else {
            _selectedForDelete.remove(idx);
            _selectAll = false;
          }
        });
      },
      onEdit: (idx, rec) => _editFamily(idx, rec),
      onDelete: (idx) => _deleteFamily(idx),
    );

    const double kMinTableWidth = 1100; // wide enough for 7 columns

    return LayoutBuilder(
      builder: (context, constraints) {
        final tableWidth = math.max(constraints.maxWidth, kMinTableWidth);

        return Scrollbar(
          controller: _hScroll,
          thumbVisibility: true,
          child: SingleChildScrollView(
            controller: _hScroll,
            scrollDirection: Axis.horizontal,
            child: SizedBox(
              width: tableWidth, // finite width fixes "infinite width" chains
              child: PaginatedDataTable(
                header: const Text('Family List'),
                rowsPerPage: _rowsPerPage,
                availableRowsPerPage: _rowsPerPageOptions,
                onRowsPerPageChanged: (v) {
                  if (v != null) setState(() => _rowsPerPage = v);
                },
                columnSpacing: 24,
                showCheckboxColumn: false,
                columns: [
                  DataColumn(
                    label: const Text('Name'),
                    onSort: (_, __) {
                      setState(() => _sortAscending = !_sortAscending);
                      _refreshVisible(box);
                    },
                  ),
                  const DataColumn(label: Text('Pickup By')),
                  const DataColumn(label: Text('Household')),
                  const DataColumn(label: Text('Bags')),
                  DataColumn(
                    label: Row(
                      children: [
                        Checkbox(
                          value: _visible.isNotEmpty &&
                              _visible.every((r) => (r['record'] as Map)['pickedUp'] == true),
                          onChanged: (val) {
                            final checked = val ?? false;
                            setState(() => _selectAllPickedUp = checked);
                            for (final row in _visible) {
                              final idx = row['index'] as int;
                              final rec = Map<String, dynamic>.from(row['record'] as Map);
                              rec['pickedUp'] = checked;
                              box.putAt(idx, rec);
                              row['record'] = rec; // keep cache aligned
                            }
                          },
                        ),
                        const Text('Picked Up'),
                      ],
                    ),
                  ),
                  DataColumn(
                    label: Row(
                      children: [
                        Checkbox(
                          value: _selectAll,
                          onChanged: (val) {
                            final checked = val ?? false;
                            setState(() {
                              _selectAll = checked;
                              _selectedForDelete.clear();
                              if (checked) {
                                for (final row in _visible) {
                                  _selectedForDelete[row['index'] as int] = true;
                                }
                              }
                            });
                          },
                        ),
                        const Text('Delete'),
                      ],
                    ),
                  ),
                  const DataColumn(label: Text('Actions')),
                ],
                source: dataSource,
              ),
            ),
          ),
        );
      },
    );
  }
}

// ====== DataSource for paginated table ======
class _FamilyDataSource extends DataTableSource {
  final List<Map<String, dynamic>> rows;
  final Map<int, bool> selectedForDelete;
  final void Function(int index, Map rec) onTogglePickedUpOne;
  final void Function(int index, bool checked) onToggleDeleteOne;
  final Future<void> Function(int index, Map rec) onEdit;
  final Future<void> Function(int index) onDelete;

  _FamilyDataSource({
    required this.rows,
    required this.selectedForDelete,
    required this.onTogglePickedUpOne,
    required this.onToggleDeleteOne,
    required this.onEdit,
    required this.onDelete,
  });

  // --- new helper ---
  int _toInt(dynamic v) {
    if (v == null) return 0;
    return int.tryParse(v.toString()) ?? 0;
  }

  @override
  DataRow? getRow(int i) {
    if (i >= rows.length) return null;

    final idx = rows[i]['index'] as int;
    final rec = rows[i]['record'] as Map;

    final name = formatFullName(rec);
    final pickupBy = rec['pickupBy'] ?? '';

    // use helper here
    final under18 = _toInt(rec['under18']);
    final over18  = _toInt(rec['over18']);
    final over65  = _toInt(rec['over65']);

    final bagCounts = calculateBags(over18 + over65, under18);
    final pickedUp = rec['pickedUp'] == true;

    return DataRow.byIndex(
      index: i,
      cells: [
        DataCell(Text(name)),
        DataCell(Text(pickupBy)),
        DataCell(Text('#U18: $under18, 18+: $over18, 65+: $over65')),
        DataCell(Text('Brown: ${bagCounts['brown']}, White: ${bagCounts['white']}')),
        DataCell(
          Checkbox(
            value: pickedUp,
            onChanged: (_) => onTogglePickedUpOne(idx, rec),
          ),
        ),
        DataCell(
          Checkbox(
            value: selectedForDelete[idx] ?? false,
            onChanged: (v) => onToggleDeleteOne(idx, v ?? false),
          ),
        ),
        DataCell(
          PopupMenuButton<String>(
            onSelected: (v) async {
              if (v == 'edit') {
                await onEdit(idx, rec);
              } else if (v == 'delete') {
                await onDelete(idx);
              }
            },
            itemBuilder: (context) => const [
              PopupMenuItem(value: 'edit', child: Text('Edit')),
              PopupMenuItem(value: 'delete', child: Text('Delete')),
            ],
          ),
        ),
      ],
    );
  }

  @override
  bool get isRowCountApproximate => false;
  @override
  int get rowCount => rows.length;
  @override
  int get selectedRowCount => selectedForDelete.length;
}

// ===== Top-level compute() target: generate CSV + write file =====
Future<String> _generateAndWriteCsv(List<Map> families) async {
  int _toInt(dynamic v) {
    if (v == null) return 0;
    return int.tryParse(v.toString()) ?? 0;
  }

  final headers = [
    'lastName',
    'firstName',
    'middleName',
    'pickupBy',
    'additionalNames',
    'relationship',
    'ages',
    'address',
    'county',
    'phone',
    'under18',
    'over18',
    'over65',
    'bags',
    'date'
  ];

  final List<List<String>> csvData = [];

  final totalFamilies = families.length;
  var totalBags = 0;

  final now = DateTime.now();
  final formattedDate =
      '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';

  // Total line (fresh calc)
  for (final family in families) {
    final under18 = _toInt(family['under18']);
    final over18  = _toInt(family['over18']);
    final over65  = _toInt(family['over65']);
    final bagCounts = calculateBags(over18 + over65, under18);
    totalBags += (bagCounts['brown'] ?? 0) + (bagCounts['white'] ?? 0);
  }

  csvData.add(['Total Families:', '$totalFamilies', 'Total Bags:', '$totalBags']);
  csvData.add([]);
  csvData.add(headers);

  // Rows
  for (final family in families) {
    final under18 = _toInt(family['under18']);
    final over18  = _toInt(family['over18']);
    final over65  = _toInt(family['over65']);
    final bagCounts = calculateBags(over18 + over65, under18);
    final familyBags = (bagCounts['brown'] ?? 0) + (bagCounts['white'] ?? 0);

    csvData.add([
      family['lastName']?.toString() ?? '',
      family['firstName']?.toString() ?? '',
      family['middleName']?.toString() ?? '',
      family['pickupBy']?.toString() ?? '',
      family['additionalNames']?.toString() ?? '',
      family['relationship']?.toString() ?? '',
      family['ages']?.toString() ?? '',
      family['address']?.toString() ?? '',
      family['county']?.toString() ?? '',
      family['phone']?.toString() ?? '',
      '$under18',
      '$over18',
      '$over65',
      '$familyBags',
      formattedDate,
    ]);
  }

  final csvString = const ListToCsvConverter().convert(csvData);

  final downloadsDir = Directory('/storage/emulated/0/Download');
  final fileName = 'family_export_${DateTime.now().millisecondsSinceEpoch}.csv';
  final file = File('${downloadsDir.path}/$fileName');

  await file.writeAsString(csvString);
  return fileName;
}