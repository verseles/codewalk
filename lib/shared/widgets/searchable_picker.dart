import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../l10n/l10n_context.dart';
import 'app_indeterminate_progress.dart';

/// A select field's options in a dialog with a local search box.
///
/// Returns the chosen value, or null when dismissed. The search reads each
/// option whole; [preview] says what its row shows of a long one, given the
/// search. [autofocus] opens the keyboard on a phone. [note] says what the
/// list leaves out. With [search] the options come from it, for an empty
/// search too, and [options] are not used.
Future<T?> showSearchablePicker<T extends Object>(
  BuildContext context, {
  required String title,
  required Map<T, String> options,
  T? selected,
  String Function(String option, String query)? preview,
  bool autofocus = true,
  String? note,
  Future<Map<T, String>> Function(String query)? search,
}) => showDialog<T>(
  context: context,
  builder: (context) => _SearchablePicker<T>(
    title: title,
    options: options,
    selected: selected,
    preview: preview,
    autofocus: autofocus,
    note: note,
    search: search,
  ),
);

/// A select field that opens [showSearchablePicker] instead of a dropdown.
class SearchablePickerField<T extends Object> extends StatelessWidget {
  const SearchablePickerField({
    super.key,
    required this.label,
    required this.value,
    required this.options,
    required this.onChanged,
  });

  final String label;
  final T value;
  final Map<T, String> options;
  final ValueChanged<T>? onChanged;

  @override
  Widget build(BuildContext context) {
    final onChanged = this.onChanged;
    return InkWell(
      onTap: onChanged == null
          ? null
          : () async {
              final next = await showSearchablePicker<T>(
                context,
                title: label,
                options: options,
                selected: value,
              );
              if (next != null && next != value) onChanged(next);
            },
      child: InputDecorator(
        isEmpty: false,
        decoration: InputDecoration(
          labelText: label,
          border: const OutlineInputBorder(),
          suffixIcon: const Icon(Symbols.arrow_drop_down),
          enabled: onChanged != null,
        ),
        child: Text(
          options[value] ?? '',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ),
    );
  }
}

class _SearchablePicker<T extends Object> extends StatefulWidget {
  const _SearchablePicker({
    required this.title,
    required this.options,
    required this.selected,
    required this.preview,
    required this.autofocus,
    required this.note,
    required this.search,
  });

  final String title;
  final Map<T, String> options;
  final T? selected;
  final String Function(String option, String query)? preview;
  final bool autofocus;
  final String? note;
  final Future<Map<T, String>> Function(String query)? search;

  @override
  State<_SearchablePicker<T>> createState() => _SearchablePickerState<T>();
}

class _SearchablePickerState<T extends Object>
    extends State<_SearchablePicker<T>> {
  String _query = '';

  /// What [_SearchablePicker.search] last answered; null while it reads.
  Map<T, String>? _found;
  bool _failed = false;
  Timer? _typing;
  int _asked = 0;

  @override
  void initState() {
    super.initState();
    if (widget.search != null) unawaited(_ask());
  }

  @override
  void dispose() {
    _typing?.cancel();
    super.dispose();
  }

  void _typed(String value) {
    setState(() => _query = value);
    if (widget.search == null) return;
    _typing?.cancel();
    _typing = Timer(const Duration(milliseconds: 300), _ask);
  }

  Future<void> _ask() async {
    final asked = ++_asked;
    setState(() {
      _found = null;
      _failed = false;
    });
    Map<T, String>? found;
    try {
      found = await widget.search!(_query.trim());
    } on Object {
      found = null;
    }
    if (!mounted || asked != _asked) return;
    setState(() {
      _found = found;
      _failed = found == null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final l = context.v2L10n;
    final query = _query.trim().toLowerCase();
    final remote = widget.search != null;
    final matches = [
      if (remote)
        ...?_found?.entries
      else
        for (final option in widget.options.entries)
          if (option.value.toLowerCase().contains(query)) option,
    ];
    final media = MediaQuery.of(context);
    // Title, search and Cancel take about 220 px; the list gets what the
    // keyboard leaves, and the dialog scrolls when even that is too little.
    final listHeight = (media.size.height - media.viewInsets.bottom - 220)
        .clamp(48.0, 320.0);
    return AlertDialog(
      scrollable: true,
      title: Text(widget.title),
      content: SizedBox(
        width: 480,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              key: const ValueKey('searchable_picker_search'),
              autofocus: widget.autofocus,
              decoration: InputDecoration(
                labelText: l.searchableDropdownSearchHint,
                prefixIcon: const Icon(Symbols.search),
              ),
              onChanged: _typed,
            ),
            if (widget.note case final note?)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(note, style: Theme.of(context).textTheme.bodySmall),
              ),
            SizedBox(
              height: listHeight,
              child: _failed
                  ? Center(
                      child: TextButton(
                        key: const ValueKey('searchable_picker_retry'),
                        onPressed: _ask,
                        child: Text(l.chatRetry),
                      ),
                    )
                  : remote && _found == null
                  ? const Center(child: AppIndeterminateRing())
                  : matches.isEmpty
                  ? Center(child: Text(l.searchableDropdownEmptyText))
                  : ListView.builder(
                      itemCount: matches.length,
                      itemBuilder: (context, index) {
                        final option = matches[index];
                        return ListTile(
                          key: ValueKey((
                            'searchable_picker_option',
                            option.key,
                          )),
                          title: widget.preview == null
                              ? Text(option.value)
                              : Text(
                                  widget.preview!(option.value, _query),
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                ),
                          selected: option.key == widget.selected,
                          trailing: option.key == widget.selected
                              ? const Icon(Symbols.check)
                              : null,
                          onTap: () => Navigator.pop(context, option.key),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(l.commonCancel),
        ),
      ],
    );
  }
}
