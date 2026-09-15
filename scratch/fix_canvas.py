import os
import re

filepath = 'lib/ui/widgets/canvas_widget.dart'
with open(filepath, 'r', encoding='utf-8') as f:
    content = f.read()

# Fix import and remove model. prefix
content = content.replace("import '../../data/models/inknote_model.dart' as model;", "import '../../data/models/inknote_model.dart';")
content = content.replace('model.InknoteModel', 'InknoteModel')
content = content.replace('model.Stroke', 'Stroke')
content = content.replace('model.Point', 'Point')
content = content.replace('model.TextData', 'TextData')
content = content.replace('model.Note', 'InknoteModel')

# Add GlobalKey
if 'final GlobalKey _canvasKey = GlobalKey();' not in content:
    content = content.replace('Stroke? _currentStroke;', 'Stroke? _currentStroke;\n  final GlobalKey _canvasKey = GlobalKey();')

# Add key to Container
content = content.replace('child: Container(\n                                            color: Colors.transparent,\n                                            width: double.infinity,\n                                            height: double.infinity,\n                                            child: CustomPaint(\n                                              painter: StrokePainter(', 'child: Container(\n                                            key: _canvasKey,\n                                            color: Colors.transparent,\n                                            width: double.infinity,\n                                            height: double.infinity,\n                                            child: CustomPaint(\n                                              painter: StrokePainter(')

# Fix onPointerDown
old_down = '''    final offset = event.localPosition;
    final pressure = _normalizePressure(event);
    
    // Determine color and size based on active mode
    final int strokeColor;
    final double strokeSize;
    if (effectiveEraser) {
      strokeColor = _selectedColor.value;
      strokeSize = _eraserSize;
    } else if (effectiveHighlighter) {
      strokeColor = _highlighterColor.value;
      strokeSize = _highlighterSize;
    } else {
      strokeColor = _selectedColor.value;
      strokeSize = _strokeSize;
    }
    
    setState(() {
      _isDrawing = true;
      _debugPenState = "Down: eraser=$effectiveEraser, hl=$effectiveHighlighter";
      
      _currentStroke = Stroke(
        points: [Point(offset.x, offset.y, pressure, DateTime.now().millisecondsSinceEpoch)],
        color: strokeColor,
        strokeWidth: strokeSize,
        color == '#00000000': effectiveEraser,
      );'''

new_down = '''    final RenderBox? renderBox = _canvasKey.currentContext?.findRenderObject() as RenderBox?;
    if (renderBox == null) return;
    
    final offset = renderBox.globalToLocal(event.position);
    final pressure = _normalizePressure(event);
    
    // Determine color and size based on active mode
    final String strokeColor;
    final double strokeSize;
    if (effectiveEraser) {
      strokeColor = '#00000000'; // Transparent means eraser
      strokeSize = _eraserSize;
    } else if (effectiveHighlighter) {
      strokeColor = '#66FFF200'; // Translucent yellow
      strokeSize = _highlighterSize;
    } else {
      // Convert Color to Hex string
      strokeColor = '#' + _selectedColor.value.toRadixString(16).padLeft(8, '0');
      strokeSize = _strokeSize;
    }
    
    setState(() {
      _isDrawing = true;
      _debugPenState = "Down: eraser=$effectiveEraser, hl=$effectiveHighlighter";
      
      _currentStroke = Stroke(
        points: [Point(offset.dx, offset.dy, pressure)],
        color: strokeColor,
        strokeWidth: strokeSize,
      );'''

content = content.replace(old_down, new_down)

# Fix offset in onPointerDown if it wasn't replaced (because regex script changed dx/dy)
# Let's just use regex to fix the stroke creation and offset.
content = re.sub(r'final offset = event.localPosition;\s*final pressure = _normalizePressure\(event\);\s*// Determine color and size based on active mode\s*final int strokeColor;\s*final double strokeSize;\s*if \(effectiveEraser\) \{\s*strokeColor = _selectedColor.value;\s*strokeSize = _eraserSize;\s*\} else if \(effectiveHighlighter\) \{\s*strokeColor = _highlighterColor.value;\s*strokeSize = _highlighterSize;\s*\} else \{\s*strokeColor = _selectedColor.value;\s*strokeSize = _strokeSize;\s*\}\s*setState\(\(\) \{\s*_isDrawing = true;\s*_debugPenState = "Down: eraser=\$effectiveEraser, hl=\$effectiveHighlighter";\s*_currentStroke = Stroke\(\s*points: \[Point\(offset.x, offset.y, pressure, DateTime.now\(\).millisecondsSinceEpoch\)\],\s*color: strokeColor,\s*strokeWidth: strokeSize,\s*color == \'#00000000\': effectiveEraser,\s*\);', new_down, content)


# Fix onPointerMove
old_move = '''    final offset = event.localPosition;
    final pressure = _normalizePressure(event);

    setState(() {
      _debugPenState = "Move: buttons=${event.buttons}, kind=${event.kind.name}";
      _currentStroke!.points.add(Point(offset.x, offset.y, pressure, DateTime.now().millisecondsSinceEpoch));
    });'''

new_move = '''    final RenderBox? renderBox = _canvasKey.currentContext?.findRenderObject() as RenderBox?;
    if (renderBox == null) return;
    final offset = renderBox.globalToLocal(event.position);
    final pressure = _normalizePressure(event);

    setState(() {
      _debugPenState = "Move: buttons=${event.buttons}, kind=${event.kind.name}";
      _currentStroke!.points.add(Point(offset.dx, offset.dy, pressure));
    });'''

content = content.replace(old_move, new_move)
content = re.sub(r'final offset = event.localPosition;\s*final pressure = _normalizePressure\(event\);\s*setState\(\(\) \{\s*_debugPenState = "Move: buttons=\$\{event.buttons\}, kind=\$\{event.kind.name\}";\s*_currentStroke!\.points\.add\(Point\(offset.x, offset.y, pressure, DateTime.now\(\).millisecondsSinceEpoch\)\);\s*\}\);', new_move, content)

# Fix perfect_freehand mapping
old_paint = '''  void _paintStroke(Canvas canvas, Stroke strokeData) {
    if (strokeData.points.isEmpty) return;

    // Use actual pressure data stored per point
    final points = strokeData.points.map((p) => Point(p.x, p.y, p.pressure)).toList();
    
    final stroke = getStroke(
      points,
      options: StrokeOptions(
        size: strokeData.strokeWidth,
        thinning: 0.7,
        smoothing: 0.5,
        streamline: 0.5,
        simulatePressure: false, // Turn off simulation, rely on actual pressure from stylus
      ),
    );'''

new_paint = '''  void _paintStroke(Canvas canvas, Stroke strokeData) {
    if (strokeData.points.isEmpty) return;

    // Use actual pressure data stored per point
    final points = strokeData.points.map((p) => perfect_freehand.PointVector(p.x, p.y, p.pressure)).toList();
    
    final stroke = perfect_freehand.getStroke(
      points,
      options: perfect_freehand.StrokeOptions(
        size: strokeData.strokeWidth,
        thinning: 0.7,
        smoothing: 0.5,
        streamline: 0.5,
        simulatePressure: false, // Turn off simulation, rely on actual pressure from stylus
      ),
    );'''

content = content.replace(old_paint, new_paint)

# Fix hex color mapping
old_color = '''    Color finalColor = Color(strokeData.color);
    
    // Smart Color: if background is AMOLED Black and stroke is Black, render as white
    if (!hasPdf && backgroundColor == Colors.black && finalColor == Colors.black) {
      finalColor = Colors.white;
    }

    final paint = Paint()
      ..color = finalColor
      ..style = PaintingStyle.fill;
      
    if (strokeData.color == '#00000000') {
       paint.blendMode = BlendMode.clear;
    }'''

new_color = '''    Color finalColor;
    if (strokeData.color.startswith('#')) {
      final hex = strokeData.color.substring(1);
      finalColor = Color(int.parse(hex, radix: 16));
    } else {
      finalColor = Colors.black;
    }
    
    // Smart Color: if background is AMOLED Black and stroke is Black, render as white
    if (!hasPdf && backgroundColor == Colors.black && finalColor == Colors.black) {
      finalColor = Colors.white;
    }

    final paint = Paint()
      ..color = finalColor
      ..style = PaintingStyle.fill;
      
    if (strokeData.color == '#00000000') {
       paint.blendMode = BlendMode.clear;
    }'''
content = content.replace(old_color, new_color.replace('startswith', 'startsWith'))

# Fix text creation and properties
content = content.replace('colorValue: _selectedColor.value,', 'colorValue: _selectedColor.value,') # already int in TextData
# Fix Offset getter x,y issues for Bezier curve in StrokePainter
content = content.replace('path.moveTo(stroke.first.x, stroke.first.y);', 'path.moveTo(stroke.first.dx, stroke.first.dy);')
content = content.replace('path.quadraticBezierTo(p0.x, p0.y, (p0.x + p1.x) / 2, (p0.y + p1.y) / 2);', 'path.quadraticBezierTo(p0.dx, p0.dy, (p0.dx + p1.dx) / 2, (p0.dy + p1.dy) / 2);')

with open(filepath, 'w', encoding='utf-8') as f:
    f.write(content)
