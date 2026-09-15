import os
import re

def migrate_file(filepath):
    with open(filepath, 'r', encoding='utf-8') as f:
        content = f.read()
    
    # 1. Update import
    content = content.replace("import '../../data/models/note_model.dart' as model;", "import '../../data/models/inknote_model.dart' as model;")
    content = content.replace("import '../../data/models/note_model.dart';", "import '../../data/models/inknote_model.dart' as model;")
    
    # 2. Update model usages
    content = content.replace('model.Note', 'model.InknoteModel')
    content = content.replace('<model.Note>', '<model.InknoteModel>')
    content = content.replace('model.StrokeData', 'model.Stroke')
    content = content.replace('model.OffsetData', 'model.Point')
    
    # QuickMemoScreen Note creation
    content = re.sub(r'model\.InknoteModel\(\s*id:\s*id\s*\)', r'model.InknoteModel(id: id, createdAt: DateTime.now(), updatedAt: DateTime.now())', content)
    
    # SidebarWidget Note creation
    content = re.sub(r'model\.InknoteModel\(\s*id:\s*newId,\s*title:\s*title\s*\)', r'model.InknoteModel(id: newId, title: title, createdAt: DateTime.now(), updatedAt: DateTime.now())', content)

    if filepath.endswith('pdf_exporter.dart'):
        content = content.replace('Note', 'model.InknoteModel')
        content = content.replace('StrokeData', 'model.Stroke')
        content = content.replace('OffsetData', 'model.Point')
        content = content.replace('TextData', 'model.TextData')
        # Fix pdf_exporter property accesses
        content = content.replace('.dx', '.x')
        content = content.replace('.dy', '.y')
        # Fix share
        content = content.replace('Share.shareFiles', 'Share.shareXFiles')

    with open(filepath, 'w', encoding='utf-8') as f:
        f.write(content)

for root, dirs, files in os.walk('lib/ui'):
    for file in files:
        if file.endswith('.dart'):
            migrate_file(os.path.join(root, file))

migrate_file('lib/utils/pdf_exporter.dart')
migrate_file('lib/utils/ocr_service.dart')
