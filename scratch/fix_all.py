import os

def fix_canvas():
    filepath = 'lib/ui/widgets/canvas_widget.dart'
    with open(filepath, 'r', encoding='utf-8') as f:
        content = f.read()

    # Revert perfect_freehand point vector issue, since I will import as model
    content = content.replace("import '../../data/models/inknote_model.dart';", "import '../../data/models/inknote_model.dart' as model;")
    content = content.replace('Stroke? _currentStroke', 'model.Stroke? _currentStroke')
    content = content.replace('Stroke _currentStroke', 'model.Stroke _currentStroke')
    
    # Let's prefix inknote model usage:
    content = content.replace('<InknoteModel>', '<model.InknoteModel>')
    content = content.replace('(InknoteModel ', '(model.InknoteModel ')
    content = content.replace('InknoteModel activeNote', 'model.InknoteModel activeNote')
    content = content.replace('<Stroke>', '<model.Stroke>')
    content = content.replace('List<Stroke>', 'List<model.Stroke>')
    content = content.replace('Stroke strokeData', 'model.Stroke strokeData')
    content = content.replace('Stroke(', 'model.Stroke(')
    content = content.replace('Point(', 'model.Point(')
    content = content.replace('<Point>', '<model.Point>')
    content = content.replace('TextData(', 'model.TextData(')
    content = content.replace('<TextData>', '<model.TextData>')
    content = content.replace('TextData textData', 'model.TextData textData')

    with open(filepath, 'w', encoding='utf-8') as f:
        f.write(content)

def fix_sidebar():
    filepath = 'lib/ui/widgets/sidebar_widget.dart'
    with open(filepath, 'r', encoding='utf-8') as f:
        content = f.read()
    content = content.replace('InknoteModel(id: newId, title: title)', 'InknoteModel(id: newId, title: title, createdAt: DateTime.now(), updatedAt: DateTime.now())')
    with open(filepath, 'w', encoding='utf-8') as f:
        f.write(content)

def fix_quickmemo():
    filepath = 'lib/ui/screens/quick_memo_screen.dart'
    with open(filepath, 'r', encoding='utf-8') as f:
        content = f.read()
    content = content.replace("import '../../data/models/note_model.dart' as model;", "import '../../data/models/inknote_model.dart' as model;")
    content = content.replace('model.Note', 'model.InknoteModel')
    content = content.replace('model.InknoteModel(id: id)', 'model.InknoteModel(id: id, createdAt: DateTime.now(), updatedAt: DateTime.now())')
    with open(filepath, 'w', encoding='utf-8') as f:
        f.write(content)

def fix_pdf_exporter():
    filepath = 'lib/utils/pdf_exporter.dart'
    with open(filepath, 'r', encoding='utf-8') as f:
        content = f.read()
    content = content.replace("import '../../data/models/note_model.dart';", "import '../../data/models/inknote_model.dart';")
    content = content.replace('Note', 'InknoteModel')
    content = content.replace('OffsetData', 'Point')
    content = content.replace('StrokeData', 'Stroke')
    content = content.replace('TextData', 'TextData')
    content = content.replace('.dx', '.x')
    content = content.replace('.dy', '.y')
    # Share issue
    content = content.replace('Share.shareFiles', 'Share.shareXFiles')
    content = content.replace('Share.share', 'Share.share') 
    
    with open(filepath, 'w', encoding='utf-8') as f:
        f.write(content)

fix_canvas()
fix_sidebar()
fix_quickmemo()
fix_pdf_exporter()
