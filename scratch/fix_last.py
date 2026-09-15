import os

def patch_quickmemo():
    filepath = 'lib/ui/screens/quick_memo_screen.dart'
    with open(filepath, 'r', encoding='utf-8') as f:
        content = f.read()
    content = content.replace('''      final memo = model.InknoteModel(
        id: DateTime.now().millisecondsSinceEpoch.toString(),
        title: title,
        lastModified: now,
        strokes: [],
      );''', '''      final memo = model.InknoteModel(
        id: DateTime.now().millisecondsSinceEpoch.toString(),
        title: title,
        createdAt: now,
        updatedAt: now,
        strokes: [],
      );''')
    with open(filepath, 'w', encoding='utf-8') as f:
        f.write(content)

def patch_homescreen():
    filepath = 'lib/ui/screens/home_screen.dart'
    with open(filepath, 'r', encoding='utf-8') as f:
        content = f.read()
    content = content.replace('final newNote = Note(', 'final newNote = model.InknoteModel(')
    content = content.replace('lastModified:', 'createdAt: DateTime.now(), updatedAt:')
    with open(filepath, 'w', encoding='utf-8') as f:
        f.write(content)

def patch_canvas_widget():
    filepath = 'lib/ui/widgets/canvas_widget.dart'
    with open(filepath, 'r', encoding='utf-8') as f:
        content = f.read()
    content = content.replace('Offset(center.x, center.y)', 'Offset(center.x, center.y)') # Offset is just double, double. The error must be elsewhere.
    
    # What are lines 1018-1022? They are: path.moveTo(stroke.first.x, stroke.first.y) probably.
    # Ah! 'stroke.first' in my code: strokeOutline.first? No, stroke.first.
    # What does perfect_freehand getStroke return? List<Offset> in flutter, but we used perfect_freehand.
    # wait, perfect_freehand returns List<Offset> in Flutter's perfect_freehand package!
    # Yes! perfect_freehand v1.0.4+ uses Offset.
    content = content.replace('stroke.first.x', 'stroke.first.dx')
    content = content.replace('stroke.first.y', 'stroke.first.dy')
    content = content.replace('p0.x', 'p0.dx')
    content = content.replace('p0.y', 'p0.dy')
    content = content.replace('p1.x', 'p1.dx')
    content = content.replace('p1.y', 'p1.dy')
    
    with open(filepath, 'w', encoding='utf-8') as f:
        f.write(content)

patch_quickmemo()
patch_homescreen()
patch_canvas_widget()
