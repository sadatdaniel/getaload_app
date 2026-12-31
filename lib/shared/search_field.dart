import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Marks a search field: "/" on the website goes to the one that is on screen.
class SearchHere extends StatefulWidget {
  final FocusNode focus;
  final Widget child;
  const SearchHere({super.key, required this.focus, required this.child});

  static final _all = <_SearchHereState>{};

  static bool go() {
    for (final s in _all) {
      if (!Visibility.of(s.context) || ModalRoute.of(s.context)?.isCurrent == false) continue;
      s.widget.focus.requestFocus();
      return true;
    }
    return false;
  }

  @override
  State<SearchHere> createState() => _SearchHereState();
}

class _SearchHereState extends State<SearchHere> {
  @override
  void initState() {
    super.initState();
    SearchHere._all.add(this);
  }

  @override
  void dispose() {
    SearchHere._all.remove(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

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
  void initState() {
    super.initState();
    // Not autofocus: that leaves the keyboard to a list that has it.
    if (widget.opened) WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? _focus.requestFocus() : null);
  }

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
    child: SearchHere(
      focus: _focus,
      child: TextField(
        controller: _text,
        focusNode: _focus,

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
    ),
  );
}
