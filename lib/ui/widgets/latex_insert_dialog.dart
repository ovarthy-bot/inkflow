import 'package:flutter/material.dart';
import '../../widgets/latex_widget.dart';

/// Dialog opened from the toolbar's "Insert Equation" button: a raw-TeX text
/// field, a live-rendered preview underneath, and quick-insert shortcuts for
/// common math symbols. Returns the entered TeX string on "Insert", or null
/// on "Cancel"/dismiss.
Future<String?> showLatexInsertDialog(
  BuildContext context, {
  String initialTex = '',
}) {
  return showDialog<String>(
    context: context,
    builder: (context) => _LatexInsertDialog(initialTex: initialTex),
  );
}

const List<({String label, String insert})> _kQuickSymbols = [
  (label: 'a/b', insert: r'\frac{a}{b}'),
  (label: '√x', insert: r'\sqrt{x}'),
  (label: '∫', insert: r'\int'),
  (label: '∑', insert: r'\sum'),
  (label: 'α', insert: r'\alpha'),
  (label: 'β', insert: r'\beta'),
  (label: 'θ', insert: r'\theta'),
];

class _LatexInsertDialog extends StatefulWidget {
  final String initialTex;

  const _LatexInsertDialog({required this.initialTex});

  @override
  State<_LatexInsertDialog> createState() => _LatexInsertDialogState();
}

class _LatexInsertDialogState extends State<_LatexInsertDialog> {
  late final TextEditingController _controller;
  String _tex = '';

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialTex);
    _tex = widget.initialTex;
    _controller.addListener(() {
      setState(() => _tex = _controller.text);
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _insertAtCursor(String snippet) {
    final selection = _controller.selection;
    final text = _controller.text;
    final start = selection.start >= 0 ? selection.start : text.length;
    final end = selection.end >= 0 ? selection.end : text.length;
    final newText = text.replaceRange(start, end, snippet);
    _controller.value = TextEditingValue(
      text: newText,
      selection: TextSelection.collapsed(offset: start + snippet.length),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Denklem Ekle'),
      content: SizedBox(
        width: 360,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: _controller,
              autofocus: true,
              maxLines: 3,
              minLines: 1,
              style: const TextStyle(fontFamily: 'monospace'),
              decoration: const InputDecoration(
                border: OutlineInputBorder(),
                hintText: r'ör. \frac{a}{b} + \sqrt{x}',
                labelText: 'LaTeX',
              ),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: _kQuickSymbols
                  .map(
                    (s) => ActionChip(
                      label: Text(s.label),
                      onPressed: () => _insertAtCursor(s.insert),
                    ),
                  )
                  .toList(),
            ),
            const SizedBox(height: 16),
            Align(
              alignment: Alignment.centerLeft,
              child: Text(
                'Önizleme',
                style: Theme.of(context).textTheme.labelMedium,
              ),
            ),
            const SizedBox(height: 4),
            Container(
              width: double.infinity,
              constraints: const BoxConstraints(minHeight: 64),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                border: Border.all(
                  color: Theme.of(context).colorScheme.outlineVariant,
                ),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Center(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: LatexWidget(tex: _tex, fontSize: 22),
                ),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Vazgeç'),
        ),
        TextButton(
          onPressed: _tex.trim().isEmpty
              ? null
              : () => Navigator.pop(context, _tex.trim()),
          child: const Text('Ekle'),
        ),
      ],
    );
  }
}
