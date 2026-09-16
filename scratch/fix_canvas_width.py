import re

def process_file():
    with open('lib/ui/widgets/canvas_widget.dart', 'r', encoding='utf-8') as f:
        content = f.read()

    # 1. Inner container width
    old_inner_container = """                                    Container(
                                      width: 800,
                                      height: canvasHeight,
                                      color: canvasBackgroundColor,"""
                                      
    new_inner_container = """                                    Container(
                                      width: _hasPdf ? 800 : (actualCanvasWidth > 800 ? actualCanvasWidth : 800),
                                      height: canvasHeight,
                                      color: canvasBackgroundColor,"""

    content = content.replace(old_inner_container, new_inner_container)

    # 2. Watermark container width
    old_watermark = """                                                child: Container(
                                                  height: 1131.0, // Fixed height per page
                                                  width: 800, // Fixed width"""
                                                  
    new_watermark = """                                                child: Container(
                                                  height: 1131.0, // Fixed height per page
                                                  width: _hasPdf ? 800 : (actualCanvasWidth > 800 ? actualCanvasWidth : 800), // Match canvas width"""

    content = content.replace(old_watermark, new_watermark)

    with open('lib/ui/widgets/canvas_widget.dart', 'w', encoding='utf-8') as f:
        f.write(content)
        
    print("Success")

if __name__ == '__main__':
    process_file()
