import os
import re

def migrate_canvas_widget():
    filepath = 'lib/ui/widgets/canvas_widget.dart'
    with open(filepath, 'r', encoding='utf-8') as f:
        content = f.read()

    # Imports
    content = content.replace("import '../../data/models/note_model.dart';", "import '../../data/models/inknote_model.dart' as model;")
    
    # Types
    content = content.replace('Note activeNote', 'model.InknoteModel activeNote')
    content = content.replace('<StrokeData>', '<model.Stroke>')
    content = content.replace('StrokeData', 'model.Stroke')
    content = content.replace('OffsetData', 'model.Point')
    content = content.replace('TextData', 'model.TextData')
    
    # Add GlobalKey
    content = content.replace('model.Stroke? _currentStroke;', 'model.Stroke? _currentStroke;\n  final GlobalKey _canvasKey = GlobalKey();')
    content = content.replace(
        'child: Container(\n                                            color: Colors.transparent,\n                                            width: double.infinity,\n                                            height: double.infinity,\n                                            child: CustomPaint(',
        'child: Container(\n                                            key: _canvasKey,\n                                            color: Colors.transparent,\n                                            width: double.infinity,\n                                            height: double.infinity,\n                                            child: CustomPaint('
    )

    # 2. Fix onPointerDown
    down_old = '''    final offset = event.localPosition;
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
      
      _currentStroke = model.Stroke(
        points: [model.Point(offset.dx, offset.dy, pressure, DateTime.now().millisecondsSinceEpoch)],
        colorValue: strokeColor,
        size: strokeSize,
        isEraser: effectiveEraser,
      );'''

    down_new = '''    final RenderBox? renderBox = _canvasKey.currentContext?.findRenderObject() as RenderBox?;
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
      strokeColor = '#' + _selectedColor.value.toRadixString(16).padLeft(8, '0');
      strokeSize = _strokeSize;
    }
    
    setState(() {
      _isDrawing = true;
      _debugPenState = "Down: eraser=$effectiveEraser, hl=$effectiveHighlighter";
      
      _currentStroke = model.Stroke(
        points: [model.Point(offset.dx, offset.dy)],
        pressure: [pressure],
        color: strokeColor,
        strokeWidth: strokeSize,
      );'''
    content = content.replace(down_old, down_new)

    # 3. Fix onPointerMove
    move_old = '''    final offset = event.localPosition;
    final pressure = _normalizePressure(event);

    setState(() {
      _debugPenState = "Move: buttons=${event.buttons}, kind=${event.kind.name}";
      _currentStroke!.points.add(model.Point(offset.dx, offset.dy, pressure, DateTime.now().millisecondsSinceEpoch));
    });'''

    move_new = '''    final RenderBox? renderBox = _canvasKey.currentContext?.findRenderObject() as RenderBox?;
    if (renderBox == null) return;
    final offset = renderBox.globalToLocal(event.position);
    final pressure = _normalizePressure(event);

    setState(() {
      _debugPenState = "Move: buttons=${event.buttons}, kind=${event.kind.name}";
      _currentStroke!.points.add(model.Point(offset.dx, offset.dy));
      _currentStroke!.pressure.add(pressure);
    });'''
    content = content.replace(move_old, move_new)

    # 4. Fix StrokePainter paint logic
    paint_old = '''  void _paintStroke(Canvas canvas, model.Stroke strokeData) {
    if (strokeData.points.isEmpty) return;

    // Use actual pressure data stored per point
    final points = strokeData.points.map((p) => Point(p.dx, p.dy, p.pressure)).toList();
    
    final stroke = getStroke(
      points,
      options: StrokeOptions(
        size: strokeData.size,
        thinning: 0.7,
        smoothing: 0.5,
        streamline: 0.5,
        simulatePressure: false, // Turn off simulation, rely on actual pressure from stylus
      ),
    );'''

    paint_new = '''  void _paintStroke(Canvas canvas, model.Stroke strokeData) {
    if (strokeData.points.isEmpty) return;

    // Use actual pressure data stored per point
    final points = <perfect_freehand.PointVector>[];
    for (int i = 0; i < strokeData.points.length; i++) {
        points.add(perfect_freehand.PointVector(
            strokeData.points[i].x, 
            strokeData.points[i].y, 
            i < strokeData.pressure.length ? strokeData.pressure[i] : 1.0
        ));
    }
    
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
    content = content.replace(paint_old, paint_new)

    # 5. Fix Color and Eraser parsing
    color_old = '''    Color finalColor = Color(strokeData.colorValue);
    
    // Smart Color: if background is AMOLED Black and stroke is Black, render as white
    if (!hasPdf && backgroundColor == Colors.black && finalColor == Colors.black) {
      finalColor = Colors.white;
    }

    final paint = Paint()
      ..color = finalColor
      ..style = PaintingStyle.fill;
      
    if (strokeData.isEraser) {
       paint.blendMode = BlendMode.clear;
    }'''

    color_new = '''    Color finalColor;
    if (strokeData.color.startsWith('#')) {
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
    content = content.replace(color_old, color_new)

    # Bezier paths
    content = content.replace('path.moveTo(stroke.first.dx, stroke.first.dy);', 'path.moveTo(stroke.first.x, stroke.first.y);')
    content = content.replace('path.quadraticBezierTo(p0.dx, p0.dy, (p0.dx + p1.dx) / 2, (p0.dy + p1.dy) / 2);', 'path.quadraticBezierTo(p0.x, p0.y, (p0.x + p1.x) / 2, (p0.y + p1.y) / 2);')

    # One remaining issue: _drawEraserPreview uses points.last.dx/dy
    # Let's fix property access dx/dy in _drawEraserPreview
    eraser_old = '''      final center = _currentStroke!.points.last;
      final paint = Paint()
        ..color = Colors.grey.withOpacity(0.5)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0;
        
      canvas.drawCircle(Offset(center.dx, center.dy), _eraserSize / 2, paint);'''
    eraser_new = '''      final center = _currentStroke!.points.last;
      final paint = Paint()
        ..color = Colors.grey.withOpacity(0.5)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0;
        
      canvas.drawCircle(Offset(center.x, center.y), _eraserSize / 2, paint);'''
    content = content.replace(eraser_old, eraser_new)

    with open(filepath, 'w', encoding='utf-8') as f:
        f.write(content)

migrate_canvas_widget()
