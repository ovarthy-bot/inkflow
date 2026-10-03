import re

file_path = 'lib/ui/widgets/canvas_widget.dart'
with open(file_path, 'r', encoding='utf-8') as f:
    content = f.read()

# 1. Imports and SearchResultItem class
imports_to_add = """import 'package:syncfusion_flutter_pdf/pdf.dart' as sync_pdf;

class SearchResultItem {
  final bool isPdf;
  final int pageIndex; // 0-based
  final Rect bounds; // Unscaled Canvas / PDF coordinates
  final String text;
  final String? textId;

  SearchResultItem({
    required this.isPdf,
    required this.pageIndex,
    required this.bounds,
    required this.text,
    this.textId,
  });
}
"""
content = re.sub(r"(import 'package:pdfx/pdfx\.dart';)", r"\1\n" + imports_to_add, content)

# 2. State variables
state_vars = """
  bool _isSearchMode = false;
  String _searchQuery = '';
  List<SearchResultItem> _searchResults = [];
  int _currentSearchIndex = -1;
  bool _isSearching = false;
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocusNode = FocusNode();
"""
content = re.sub(r"(bool _isZoomInitialized = false;)", r"\1\n" + state_vars, content)

# 3. Search logic
search_methods = """
  Future<void> _performSearch(String query, model.InknoteModel activeNote) async {
    setState(() {
      _isSearching = true;
      _searchQuery = query;
      _searchResults.clear();
      _currentSearchIndex = -1;
    });

    if (query.trim().isEmpty) {
      setState(() {
        _isSearching = false;
      });
      return;
    }

    final List<SearchResultItem> results = [];
    final lowerQuery = query.toLowerCase();

    // 1. Search in floating texts
    for (var txt in activeNote.texts) {
      if (txt.text.toLowerCase().contains(lowerQuery)) {
        // Approximate bounds
        final bounds = Rect.fromLTWH(txt.x, txt.y, 200, txt.fontSize * 1.5);
        final pageIndex = (txt.y / 1131.0).floor();
        results.add(SearchResultItem(
          isPdf: false,
          pageIndex: pageIndex,
          bounds: bounds,
          text: txt.text,
          textId: txt.id,
        ));
      }
    }

    // 2. Search in PDF
    if (_hasPdf && activeNote.pdfPath != null) {
      try {
        final File pdfFile = File(activeNote.pdfPath!);
        final doc = sync_pdf.PdfDocument(inputBytes: await pdfFile.readAsBytes());
        final extractor = sync_pdf.PdfTextExtractor(doc);
        final matches = extractor.findText([query]);
        
        for (var match in matches) {
           results.add(SearchResultItem(
             isPdf: true,
             pageIndex: match.pageIndex,
             bounds: match.bounds,
             text: match.text,
           ));
        }
        doc.dispose();
      } catch (e) {
        print('Error searching PDF: $e');
      }
    }

    // Sort top-to-bottom
    results.sort((a, b) {
      if (a.pageIndex != b.pageIndex) {
        return a.pageIndex.compareTo(b.pageIndex);
      }
      return a.bounds.top.compareTo(b.bounds.top);
    });

    setState(() {
      _searchResults = results;
      if (results.isNotEmpty) {
        _currentSearchIndex = 0;
        _jumpToSearchResult(_currentSearchIndex);
      }
      _isSearching = false;
    });
  }

  void _jumpToSearchResult(int index) {
    if (index < 0 || index >= _searchResults.length) return;
    final item = _searchResults[index];
    
    final double scale = _transformationController.value.entry(0, 0);
    final double pageTopY = item.pageIndex * 1131.0;
    
    // Jump to the bounding box Y + some padding
    final double targetY = pageTopY + item.bounds.top - 50.0; // 50px padding above
    
    final Matrix4 currentMatrix = _transformationController.value;
    final Matrix4 newMatrix = Matrix4.identity()
      ..scale(scale)
      ..translate(currentMatrix.entry(0, 3) / scale, -targetY); // Keep X as is, jump Y
      
    _transformationController.value = newMatrix;
  }
"""

content = re.sub(r"(void _onScrollChanged\(\) {)", search_methods + r"\n\1", content)


# 4. Search UI Bar
search_ui = """
        if (_isSearchMode)
          Positioned(
            top: 16,
            right: 16,
            width: 350,
            child: Material(
              elevation: 4,
              borderRadius: BorderRadius.circular(24),
              color: Theme.of(context).colorScheme.surfaceContainerHighest,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                child: Row(
                  children: [
                    const Icon(Icons.search, size: 20, color: Colors.grey),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: _searchController,
                        focusNode: _searchFocusNode,
                        autofocus: true,
                        decoration: const InputDecoration(
                          hintText: 'Search...',
                          border: InputBorder.none,
                          isDense: true,
                        ),
                        onSubmitted: (val) => _performSearch(val, activeNote),
                      ),
                    ),
                    if (_isSearching)
                      const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
                    if (!_isSearching && _searchQuery.isNotEmpty)
                      Text('${_searchResults.isEmpty ? 0 : _currentSearchIndex + 1}/${_searchResults.length}', style: const TextStyle(fontSize: 12)),
                    IconButton(
                      icon: const Icon(Icons.keyboard_arrow_up, size: 20),
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(),
                      onPressed: _searchResults.isEmpty ? null : () {
                        setState(() {
                          _currentSearchIndex = (_currentSearchIndex - 1) % _searchResults.length;
                          if (_currentSearchIndex < 0) _currentSearchIndex = _searchResults.length - 1;
                          _jumpToSearchResult(_currentSearchIndex);
                        });
                      },
                    ),
                    const SizedBox(width: 8),
                    IconButton(
                      icon: const Icon(Icons.keyboard_arrow_down, size: 20),
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(),
                      onPressed: _searchResults.isEmpty ? null : () {
                        setState(() {
                          _currentSearchIndex = (_currentSearchIndex + 1) % _searchResults.length;
                          _jumpToSearchResult(_currentSearchIndex);
                        });
                      },
                    ),
                    const SizedBox(width: 8),
                    IconButton(
                      icon: const Icon(Icons.close, size: 20),
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(),
                      onPressed: () {
                        setState(() {
                          _isSearchMode = false;
                          _searchQuery = '';
                          _searchResults.clear();
                          _searchController.clear();
                        });
                      },
                    ),
                  ],
                ),
              ),
            ),
          ),
"""

# Place it before the Scrollbar Stack:
#  child: Stack(
#    children: [
#       // Dokunma (Touch) Alanı
content = re.sub(r"(// Dokunma \(Touch\) Alanı)", search_ui + r"\n                                    \1", content)


# 5. Add search shortcut / button in toolbar.
# Let's just add a shortcut "Ctrl+F" to open search.
shortcut = """
              const SingleActivator(
                LogicalKeyboardKey.keyF,
                control: true,
              ): () {
                setState(() {
                  _isSearchMode = true;
                  _searchFocusNode.requestFocus();
                });
              },
"""
content = re.sub(r"(const SingleActivator\(\s*LogicalKeyboardKey.keyS,\s*control: true,\s*\): \(\) \{)", shortcut + r"\1", content)

# 6. Highlights in PDF
highlights = """
                                                      if (_searchQuery.isNotEmpty)
                                                        ..._searchResults.where((r) => r.isPdf && r.pageIndex == pageIndex).map((r) {
                                                          final isSelected = _searchResults.indexOf(r) == _currentSearchIndex;
                                                          return Positioned(
                                                            left: r.bounds.left,
                                                            top: pageIndex * 1131.0 + r.bounds.top,
                                                            width: r.bounds.width,
                                                            height: r.bounds.height,
                                                            child: Container(
                                                              color: isSelected ? Colors.orange.withValues(alpha: 0.5) : Colors.yellow.withValues(alpha: 0.4),
                                                            ),
                                                          );
                                                        }),
"""
content = re.sub(r"(child: RepaintBoundary\(\s*child: Image\.memory\([\s\S]*?gaplessPlayback: true,\s*\),\s*\),\s*\),)", r"\1\n" + highlights, content)


# 7. Highlights in floating texts
text_highlights = """
                                                if (_searchQuery.isNotEmpty)
                                                  ..._searchResults.where((r) => !r.isPdf && r.textId == textData.id).map((r) {
                                                    final isSelected = _searchResults.indexOf(r) == _currentSearchIndex;
                                                    return Positioned(
                                                      left: textData.x,
                                                      top: textData.y,
                                                      width: r.bounds.width,
                                                      height: r.bounds.height,
                                                      child: Container(
                                                        color: isSelected ? Colors.orange.withValues(alpha: 0.5) : Colors.yellow.withValues(alpha: 0.4),
                                                      ),
                                                    );
                                                  }),
"""
# We find where texts are rendered:
content = re.sub(r"(child: Transform\.scale\(\s*scale: 1\.0,\s*child: Container\(\s*padding: const EdgeInsets\.all\(8\.0\),\s*decoration: BoxDecoration\([\s\S]*?child: Text\(\s*textData\.text,[\s\S]*? \),\s*\),\s*\),\s*\),)", r"\1\n" + text_highlights, content)


with open(file_path, 'w', encoding='utf-8') as f:
    f.write(content)
print("Patched canvas_widget.dart successfully.")
