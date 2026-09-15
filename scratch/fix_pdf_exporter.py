import os

filepath = 'lib/utils/pdf_exporter.dart'
with open(filepath, 'r', encoding='utf-8') as f:
    content = f.read()

content = content.replace('model.Note', 'model.InknoteModel')
content = content.replace('model.StrokeData', 'model.Stroke')
content = content.replace('model.OffsetData', 'model.Point')
content = content.replace('model.TextData', 'model.TextData')
content = content.replace('stroke.isEraser', "stroke.color == '#00000000'")

# Color value parsing
color_old = '''      final strokeFlutterColor = Color(stroke.colorValue);
      final isTransparent = (strokeFlutterColor.a * 255.0).round() < 255;'''
color_new = '''      Color strokeFlutterColor = Colors.black;
      if (stroke.color.startswith('#')) {
        final hex = stroke.color.substring(1);
        strokeFlutterColor = Color(int.parse(hex, radix: 16));
      }
      final isTransparent = (strokeFlutterColor.a * 255.0).round() < 255;'''
content = content.replace(color_old, color_new.replace('startswith', 'startsWith'))

# x/y dx/dy issues
content = content.replace('.dx', '.x')
content = content.replace('.dy', '.y')
content = content.replace('.size', '.strokeWidth')
content = content.replace("import 'package:flutter/material.dart' show Color;", "import 'package:flutter/material.dart' show Color, Colors;")
content = content.replace('Share.share(', 'Share.share(')

with open(filepath, 'w', encoding='utf-8') as f:
    f.write(content)
