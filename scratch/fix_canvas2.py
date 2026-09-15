import os
import re

filepath = 'lib/ui/widgets/canvas_widget.dart'
with open(filepath, 'r', encoding='utf-8') as f:
    content = f.read()

content = content.replace("import '../../data/models/note_model.dart' as model;", "import '../../data/models/inknote_model.dart';")
content = content.replace('model.InknoteModel', 'InknoteModel')
content = content.replace('model.Note', 'InknoteModel')
content = content.replace('model.StrokeData', 'Stroke')
content = content.replace('model.Stroke', 'Stroke')
content = content.replace('model.TextData', 'TextData')
content = content.replace('model.OffsetData', 'Point')
content = content.replace('model.Point', 'Point')

with open(filepath, 'w', encoding='utf-8') as f:
    f.write(content)
