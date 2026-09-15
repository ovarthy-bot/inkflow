import os
import re

filepath = 'lib/ui/widgets/canvas_widget.dart'
with open(filepath, 'r', encoding='utf-8') as f:
    content = f.read()

# 1. Imports
content = content.replace("import '../../data/models/note_model.dart';", "import '../../data/models/inknote_model.dart' as model;")

# 2. General type replacements
content = content.replace('Note activeNote', 'model.InknoteModel activeNote')
content = content.replace('<StrokeData>', '<model.Stroke>')
content = content.replace('StrokeData _currentStroke', 'model.Stroke _currentStroke')
content = content.replace('StrokeData? _currentStroke', 'model.Stroke? _currentStroke')
content = content.replace('StrokeData strokeData', 'model.Stroke strokeData')
content = content.replace('StrokeData stroke', 'model.Stroke stroke')
content = content.replace('List<StrokeData>', 'List<model.Stroke>')
content = content.replace('OffsetData', 'model.Point')
content = content.replace('<TextData>', '<model.TextData>')
content = content.replace('TextData textData', 'model.TextData textData')

# 3. StrokeData creation in _onPointerDown
down_old = '''      _currentStroke = StrokeData(
        points: [OffsetData(offset.dx, offset.dy, pressure, DateTime.now().millisecondsSinceEpoch)],
        colorValue: strokeColor,
        size: strokeSize,
        isEraser: effectiveEraser,
      );'''

down_new = '''      String finalStrokeColor = '#000000';
      if (effectiveEraser) {
          finalStrokeColor = '#00000000';
      } else if (effectiveHighlighter) {
          finalStrokeColor = '#66FFF200';
      } else {
          finalStrokeColor = '#' + strokeColor.toRadixString(16).padLeft(8, '0');
      }
      
      _currentStroke = model.Stroke(
        points: [model.Point(offset.dx, offset.dy)],
        pressure: [pressure],
        color: finalStrokeColor,
        strokeWidth: strokeSize,
      );'''
content = content.replace(down_old, down_new)

# 4. Adding point in _onPointerMove
move_old = '''      _currentStroke!.points.add(OffsetData(offset.dx, offset.dy, pressure, DateTime.now().millisecondsSinceEpoch));'''
move_new = '''      _currentStroke!.points.add(model.Point(offset.dx, offset.dy));
      _currentStroke!.pressure.add(pressure);'''
content = content.replace(move_old, move_new)

# 5. StrokePainter class and methods
# Note: StrokeData is now model.Stroke
content = content.replace('class StrokePainter extends CustomPainter {', '''class StrokePainter extends CustomPainter {''')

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
    final points = <Point>[];
    for (int i = 0; i < strokeData.points.length; i++) {
        points.add(Point(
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

# 6. Colors and Eraser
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

color_new = '''    Color finalColor = Colors.black;
    if (strokeData.color.startswith('#')) {
      final hex = strokeData.color.substring(1);
      finalColor = Color(int.parse(hex, radix: 16));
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
content = content.replace(color_old, color_new.replace('startswith', 'startsWith'))

# 7. GlobalKey replacement
key_old = '''  model.Stroke? _currentStroke;
  
  // Undo/Redo stacks
  final List<List<model.Stroke>> _undoStackStrokes = [];'''

key_new = '''  model.Stroke? _currentStroke;
  final GlobalKey _canvasKey = GlobalKey();
  
  // Undo/Redo stacks
  final List<List<model.Stroke>> _undoStackStrokes = [];'''
content = content.replace(key_old, key_new)

container_old = '''child: Container(
                                            color: Colors.transparent,
                                            width: double.infinity,
                                            height: double.infinity,
                                            child: CustomPaint('''
container_new = '''child: Container(
                                            key: _canvasKey,
                                            color: Colors.transparent,
                                            width: double.infinity,
                                            height: double.infinity,
                                            child: CustomPaint('''
content = content.replace(container_old, container_new)

# 8. onPointerDown mapping
offset_down_old = '''    final offset = event.localPosition;'''
offset_down_new = '''    final RenderBox? renderBox = _canvasKey.currentContext?.findRenderObject() as RenderBox?;
    if (renderBox == null) return;
    final offset = renderBox.globalToLocal(event.position);'''
content = content.replace(offset_down_old, offset_down_new, 1)

# 9. onPointerMove mapping
offset_move_old = '''    final offset = event.localPosition;'''
offset_move_new = '''    final RenderBox? renderBox = _canvasKey.currentContext?.findRenderObject() as RenderBox?;
    if (renderBox == null) return;
    final offset = renderBox.globalToLocal(event.position);'''
content = content.replace(offset_move_old, offset_move_new, 1)

# 10. Eraser preview point dx/dy
eraser_old = '''      canvas.drawCircle(Offset(center.dx, center.dy), _eraserSize / 2, paint);'''
eraser_new = '''      canvas.drawCircle(Offset(center.x, center.y), _eraserSize / 2, paint);'''
content = content.replace(eraser_old, eraser_new)

# 11. CustomPainter constructor strokeData type fix
# Actually we replaced 'StrokeData stroke' with 'model.Stroke stroke'. So it's 'model.Stroke stroke' in StrokePainter constructor. Let's check that.
# wait, the constructor was StrokePainter(this.strokes ...). We didn't change this.strokes.

with open(filepath, 'w', encoding='utf-8') as f:
    f.write(content)
