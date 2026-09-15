import os
import re

def fix_ui_screens():
    screens = [
        'lib/ui/screens/canvas_screen.dart',
        'lib/ui/screens/home_screen.dart',
        'lib/ui/screens/trash_screen.dart'
    ]
    
    for filepath in screens:
        with open(filepath, 'r', encoding='utf-8') as f:
            content = f.read()

        content = content.replace("import '../../data/models/note_model.dart';", "import '../../data/models/inknote_model.dart' as model;")
        content = content.replace("import '../../data/models/note_model.dart' as model;", "import '../../data/models/inknote_model.dart' as model;")
        content = content.replace('NoteExporter', 'InknoteModelPdfExporter')
        content = content.replace('Note note', 'model.InknoteModel note')
        content = content.replace('<Note>', '<model.InknoteModel>')
        content = content.replace('Note activeNote', 'model.InknoteModel activeNote')
        content = content.replace('Note? activeNote', 'model.InknoteModel? activeNote')
        
        with open(filepath, 'w', encoding='utf-8') as f:
            f.write(content)

fix_ui_screens()
