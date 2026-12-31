import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// A search field. [value] is null while nobody searches; the cross and Escape bring it back to that.
class SearchField extends StatefulWidget {
  final String? value;
  final String hint;
  final ValueChanged<String?> onChanged;
  final bool opened; // by a tap on a magnifier: it takes the keyboard, and the cross closes it
  final bool plain; // without a border, in Android's top bar
  const SearchField({
    super.key,
    required this.value,
    required this.hint,
    required this.onChanged,
    this.opened = false,
    this.plain = false,
  });
  @override
  State<SearchField> createState() => _SearchFieldState();
}

class _SearchFieldState extends State<SearchField> {
  late final _text = TextEditingController(text: widget.value);
  final _focus = FocusNode();

  @override
  void didUpdateWidget(SearchField old) {
    super.didUpdateWidget(old);
    if ((widget.value ?? '') != _text.text) _text.text = widget.value ?? ''; // another folder was opened
  }

  @override
  void dispose() {
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _close() {
    _focus.unfocus();
    widget.onChanged(null);
  }

  @override
  Widget build(BuildContext context) => CallbackShortcuts(
    bindings: {const SingleActivator(LogicalKeyboardKey.escape): _close},
    child: TextField(
      controller: _text,
      focusNode: _focus,
      autofocus: widget.opened,
      textInputAction: TextInputAction.search,
      onChanged: widget.onChanged,
      style: widget.plain ? const TextStyle(fontSize: 18) : const TextStyle(fontSize: 14),
      decoration: InputDecoration(
        hintText: widget.hint,
        filled: !widget.plain,
        border: widget.plain ? InputBorder.none : null,
        enabledBorder: widget.plain ? InputBorder.none : null,
        focusedBorder: widget.plain ? InputBorder.none : null,
        contentPadding: widget.plain ? EdgeInsets.zero : const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
        prefixIcon: widget.plain ? null : const Icon(Icons.search, size: 20),
        prefixIconConstraints: const BoxConstraints(minWidth: 38),
        suffixIcon: widget.opened && !widget.plain || (widget.value ?? '').isNotEmpty
            ? IconButton(icon: const Icon(Icons.close, size: 18), tooltip: 'Clear search', onPressed: _close)
            : null,
        suffixIconConstraints: const BoxConstraints(minWidth: 40, minHeight: 36),
      ),
    ),
  );
}
