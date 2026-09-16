import re

def process_file():
    with open('lib/ui/widgets/canvas_widget.dart', 'r', encoding='utf-8') as f:
        content = f.read()

    # 1. Wrap Toolbar in Wrap instead of SingleChildScrollView to fix the text tool visibility issue.
    # We will find _buildToolbar method.
    content = content.replace(
        '          SingleChildScrollView(\n            scrollDirection: Axis.horizontal,\n            child: Row(\n              children: [',
        '          Wrap(\n              spacing: 8.0,\n              runSpacing: 8.0,\n              crossAxisAlignment: WrapCrossAlignment.center,\n              children: ['
    )
    
    # Also we need to fix the closing tags of SingleChildScrollView > Row > children
    # We replaced it with Wrap > children. So the closing tags are the same (],), except the nesting level.
    # Actually, it's just replacing the start.
    
    # 2. Add _isLassoMode to state
    content = content.replace(
        '  bool _isEraserMode = false;\n  bool _isHighlighterMode = false;',
        '  bool _isEraserMode = false;\n  bool _isHighlighterMode = false;\n  bool _isLassoMode = false;\n  List<Offset> _lassoPath = [];\n  List<model.Stroke> _selectedStrokes = [];\n  Offset? _dragStart;'
    )
    
    # 3. Add Lasso icon to Toolbar
    lasso_button = """                IconButton(
                  icon: const Icon(Icons.gesture),
                  color: _isLassoMode 
                      ? theme.colorScheme.primary 
                      : theme.colorScheme.onSurfaceVariant,
                  tooltip: 'Kement Aracı (Lasso)',
                  onPressed: () => setState(() {
                    _isLassoMode = !_isLassoMode;
                    _isEraserMode = false;
                    _isHighlighterMode = false;
                    _isTextMode = false;
                    _selectedStrokes.clear();
                    _lassoPath.clear();
                  }),
                ),
"""
    content = content.replace(
        '                // Highlighter Toggle',
        lasso_button + '                // Highlighter Toggle'
    )
    
    # When text/eraser is clicked, disable lasso
    content = content.replace('_isEraserMode = false;\n                    _isHighlighterMode = false;', '_isEraserMode = false;\n                    _isHighlighterMode = false;\n                    _isLassoMode = false;')
    content = content.replace('_isHighlighterMode = false;\n                    _isEraserMode = false;', '_isHighlighterMode = false;\n                    _isEraserMode = false;\n                    _isLassoMode = false;')
    content = content.replace('_isTextMode = !_isTextMode;\n                    _isEraserMode = false;\n                    _isHighlighterMode = false;', '_isTextMode = !_isTextMode;\n                    _isEraserMode = false;\n                    _isHighlighterMode = false;\n                    _isLassoMode = false;')

    # 4. Handle Lasso in Pointer events
    pointer_down = """    if (_isLassoMode) {
      if (_selectedStrokes.isNotEmpty) {
        // Calculate bounds of selected strokes
        double minX = double.infinity, minY = double.infinity;
        double maxX = -double.infinity, maxY = -double.infinity;
        for (var s in _selectedStrokes) {
          for (var p in s.points) {
            if (p.x < minX) minX = p.x;
            if (p.x > maxX) maxX = p.x;
            if (p.y < minY) minY = p.y;
            if (p.y > maxY) maxY = p.y;
          }
        }
        if (offset.dx >= minX && offset.dx <= maxX && offset.dy >= minY && offset.dy <= maxY) {
          _dragStart = offset;
          return;
        } else {
          setState(() {
            _selectedStrokes.clear();
          });
        }
      }
      setState(() {
        _lassoPath = [offset];
      });
      return;
    }
"""
    content = content.replace(
        '    // Determine color and size based on active mode',
        pointer_down + '    // Determine color and size based on active mode'
    )
    
    pointer_move = """    if (_isLassoMode) {
      if (_dragStart != null && _selectedStrokes.isNotEmpty) {
        final dx = offset.dx - _dragStart!.dx;
        final dy = offset.dy - _dragStart!.dy;
        setState(() {
          for (var s in _selectedStrokes) {
            for (var p in s.points) {
              p.x += dx;
              p.y += dy;
            }
          }
          activeNote.updatedAt = DateTime.now();
          _dragStart = offset;
        });
        ref.read(notesProvider.notifier).updateNote(activeNote);
        return;
      } else if (_lassoPath.isNotEmpty) {
        setState(() {
          _lassoPath.add(offset);
        });
        return;
      }
    }
"""
    content = content.replace(
        '    if (_currentStroke == null) return;\n    \n    final RenderBox? renderBox',
        pointer_move + '    if (_currentStroke == null) return;\n    \n    final RenderBox? renderBox'
    )
    
    pointer_up = """    if (_isLassoMode) {
      if (_dragStart != null) {
        _dragStart = null;
        return;
      }
      if (_lassoPath.isNotEmpty) {
        // Calculate bounding box of lasso path
        double minX = double.infinity, minY = double.infinity;
        double maxX = -double.infinity, maxY = -double.infinity;
        for (var p in _lassoPath) {
          if (p.dx < minX) minX = p.dx;
          if (p.dx > maxX) maxX = p.dx;
          if (p.dy < minY) minY = p.dy;
          if (p.dy > maxY) maxY = p.dy;
        }
        
        final selected = <model.Stroke>[];
        for (var s in activeNote.strokes) {
          bool isInside = false;
          for (var p in s.points) {
            if (p.x >= minX && p.x <= maxX && p.y >= minY && p.y <= maxY) {
              isInside = true;
              break;
            }
          }
          if (isInside) {
            selected.add(s);
          }
        }
        setState(() {
          _selectedStrokes = selected;
          _lassoPath.clear();
        });
        return;
      }
    }
"""
    content = content.replace(
        '  void _onPointerUp(PointerEvent event, model.InknoteModel activeNote) {\n    if (event.kind == PointerDeviceKind.touch && _multiTouchGesture) return;\n    \n    if (_currentStroke != null) {',
        '  void _onPointerUp(PointerEvent event, model.InknoteModel activeNote) {\n    if (event.kind == PointerDeviceKind.touch && _multiTouchGesture) return;\n\n' + pointer_up + '\n    if (_currentStroke != null) {'
    )
    
    # 5. Draw lasso path and selection bounding box in StrokePainter
    
    paint_code = """      // Draw selected strokes bounding box
      if (selectedStrokes != null && selectedStrokes!.isNotEmpty) {
        double minX = double.infinity, minY = double.infinity;
        double maxX = -double.infinity, maxY = -double.infinity;
        for (var s in selectedStrokes!) {
          for (var p in s.points) {
            if (p.x < minX) minX = p.x;
            if (p.x > maxX) maxX = p.x;
            if (p.y < minY) minY = p.y;
            if (p.y > maxY) maxY = p.y;
          }
        }
        final rect = Rect.fromLTRB(minX - 5, minY - 5, maxX + 5, maxY + 5);
        final paint = Paint()
          ..color = Colors.blue.withOpacity(0.5)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..strokeDashPattern = [5, 5];
        // We can't easily do dashed rect in standard Paint without path metrics, just draw a solid line for now
        paint.strokeDashPattern = null; 
        canvas.drawRect(rect, paint);
      }

      // Draw lasso path
      if (lassoPath != null && lassoPath!.isNotEmpty) {
        final path = Path();
        path.moveTo(lassoPath!.first.dx, lassoPath!.first.dy);
        for (var i = 1; i < lassoPath!.length; i++) {
          path.lineTo(lassoPath![i].dx, lassoPath![i].dy);
        }
        final paint = Paint()
          ..color = Colors.blue
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2;
        canvas.drawPath(path, paint);
      }
"""
    
    # Inject into StrokePainter
    content = content.replace(
        '  StrokePainter({\n    required this.strokes,\n    this.currentStroke,\n    required this.backgroundColor,\n    this.hasPdf = false,\n    this.texts = const [],\n  });',
        '  final List<model.Stroke>? selectedStrokes;\n  final List<Offset>? lassoPath;\n  StrokePainter({\n    required this.strokes,\n    this.currentStroke,\n    required this.backgroundColor,\n    this.hasPdf = false,\n    this.texts = const [],\n    this.selectedStrokes,\n    this.lassoPath,\n  });'
    )
    
    # Find CustomPaint uses
    content = content.replace(
        '                                              painter: StrokePainter(\n                                                strokes: activeNote.strokes,\n                                                currentStroke: _currentStroke,\n                                                backgroundColor: canvasBackgroundColor,\n                                                hasPdf: _hasPdf,\n                                              ),',
        '                                              painter: StrokePainter(\n                                                strokes: activeNote.strokes,\n                                                currentStroke: _currentStroke,\n                                                backgroundColor: canvasBackgroundColor,\n                                                hasPdf: _hasPdf,\n                                                selectedStrokes: _selectedStrokes,\n                                                lassoPath: _lassoPath,\n                                              ),'
    )
    
    # Update paint method
    content = content.replace(
        '      for (final text in texts) {',
        paint_code + '\n      for (final text in texts) {'
    )

    with open('lib/ui/widgets/canvas_widget.dart', 'w', encoding='utf-8') as f:
        f.write(content)

if __name__ == '__main__':
    process_file()
