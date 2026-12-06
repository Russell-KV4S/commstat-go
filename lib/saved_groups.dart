import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'statrep.dart';

/// Groups the operator cares about, and the values last used on the forms.
class SavedGroups {
  static const _key = 'saved_groups';
  static const defaults = ['@COMMSTAT'];

  /// Upper-case with a single leading @, or null when it is not a valid group.
  static String? normalize(String value) {
    var group = value.trim().toUpperCase();
    if (group.isEmpty) return null;
    if (!group.startsWith('@')) group = '@$group';
    return RegExp(r'^@[A-Z0-9]{1,8}$').hasMatch(group) ? group : null;
  }

  static Future<List<String>> load() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getStringList(_key) ?? defaults;
  }

  static Future<void> save(List<String> groups) async =>
      (await SharedPreferences.getInstance()).setStringList(_key, groups);
}

class LastUsed {
  static Future<String> get(String key) async =>
      (await SharedPreferences.getInstance()).getString('last_$key') ?? '';

  static Future<void> set(String key, String value) async =>
      (await SharedPreferences.getInstance()).setString('last_$key', value);
}

/// A destination text box with a drop-down of saved groups.
class DestinationField extends StatefulWidget {
  const DestinationField({
    super.key,
    required this.controller,
    required this.label,
    required this.hint,
    required this.validator,
    this.enabled = true,
    this.onChanged,
  });

  final TextEditingController controller;
  final String label, hint;
  final String? Function(String?) validator;
  final bool enabled;
  final ValueChanged<String>? onChanged;

  @override
  State<DestinationField> createState() => _DestinationFieldState();
}

class _DestinationFieldState extends State<DestinationField> {
  var _groups = const <String>[];

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    final groups = await SavedGroups.load();
    if (mounted) setState(() => _groups = groups);
  }

  Future<void> _manage() async {
    await Navigator.push<void>(
      context,
      MaterialPageRoute(builder: (_) => const GroupsScreen()),
    );
    await _reload();
  }

  @override
  Widget build(BuildContext context) => TextFormField(
    controller: widget.controller,
    enabled: widget.enabled,
    autocorrect: false,
    textCapitalization: TextCapitalization.characters,
    textInputAction: TextInputAction.next,
    onChanged: widget.onChanged,
    decoration: InputDecoration(
      labelText: widget.label,
      hintText: widget.hint,
      suffixIcon: PopupMenuButton<String>(
        tooltip: 'Saved groups',
        icon: const Icon(Icons.arrow_drop_down),
        enabled: widget.enabled,
        onSelected: (value) {
          if (value == '\u0000manage') {
            _manage();
            return;
          }
          widget.controller.text = value;
          widget.onChanged?.call(value);
        },
        itemBuilder: (_) => [
          for (final group in _groups)
            PopupMenuItem(value: group, child: Text(group)),
          if (_groups.isEmpty)
            const PopupMenuItem(enabled: false, child: Text('No saved groups')),
          const PopupMenuDivider(),
          const PopupMenuItem(
            value: '\u0000manage',
            child: Text('Manage groups…'),
          ),
        ],
      ),
    ),
    validator: widget.validator,
  );
}

/// Add and remove the groups shown in the drop-downs and filters.
class GroupsScreen extends StatefulWidget {
  const GroupsScreen({super.key});

  @override
  State<GroupsScreen> createState() => _GroupsScreenState();
}

class _GroupsScreenState extends State<GroupsScreen> {
  final _field = TextEditingController();
  var _groups = <String>[];
  String? _error;

  @override
  void initState() {
    super.initState();
    SavedGroups.load().then((groups) {
      if (mounted) setState(() => _groups = [...groups]);
    });
  }

  @override
  void dispose() {
    _field.dispose();
    super.dispose();
  }

  Future<void> _add() async {
    final group = SavedGroups.normalize(_field.text);
    if (group == null) {
      setState(() => _error = 'Use up to 8 letters or digits, like @WATCHER');
      return;
    }
    if (!_groups.contains(group)) _groups = [..._groups, group]..sort();
    _field.clear();
    setState(() => _error = null);
    await SavedGroups.save(_groups);
  }

  Future<void> _remove(String group) async {
    setState(() => _groups = [..._groups]..remove(group));
    await SavedGroups.save(_groups);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('My groups')),
    body: ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      children: [
        const Text(
          'Groups you care about. They appear in the Destination and To drop-downs and in the Groups filter on the main screen.',
        ),
        const SizedBox(height: 12),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: TextField(
                controller: _field,
                autocorrect: false,
                textCapitalization: TextCapitalization.characters,
                onSubmitted: (_) => _add(),
                decoration: InputDecoration(
                  labelText: 'Add a group',
                  hintText: '@WATCHER',
                  errorText: _error,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: FilledButton(onPressed: _add, child: const Text('Add')),
            ),
          ],
        ),
        const SizedBox(height: 8),
        if (_groups.isEmpty)
          const Padding(
            padding: EdgeInsets.all(16),
            child: Text('No groups saved yet.'),
          ),
        for (final group in _groups)
          ListTile(
            title: Text(group),
            trailing: IconButton(
              tooltip: 'Remove $group',
              icon: const Icon(Icons.delete_outline),
              onPressed: () => _remove(group),
            ),
          ),
      ],
    ),
  );
}

String? validateTarget(String? value, String invalid) =>
    targetPattern.hasMatch((value ?? '').trim().toUpperCase())
    ? null
    : invalid;
