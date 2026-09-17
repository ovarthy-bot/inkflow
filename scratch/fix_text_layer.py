import re

def process_file():
    with open('lib/ui/widgets/canvas_widget.dart', 'r', encoding='utf-8') as f:
        content = f.read()

    # 1. Update _buildTextOverlays to wrap in Positioned.fill and add clipBehavior
    old_text_overlay = """  Widget _buildTextOverlays(model.InknoteModel activeNote, Color canvasBackgroundColor, double actualCanvasWidth, bool hasPdf) {
    return Stack(
      children: activeNote.texts.map((textData) {"""
      
    new_text_overlay = """  Widget _buildTextOverlays(model.InknoteModel activeNote, Color canvasBackgroundColor, double actualCanvasWidth, bool hasPdf) {
    return Positioned.fill(
      child: Stack(
        clipBehavior: Clip.none,
        children: activeNote.texts.map((textData) {"""
        
    content = content.replace(old_text_overlay, new_text_overlay)
    
    # Need to close the Positioned.fill
    # Search for the end of _buildTextOverlays:
    #       }).toList(),
    #     );
    #   }
    
    old_text_overlay_end = """      }).toList(),
    );
  }"""
  
    new_text_overlay_end = """      }).toList(),
      ),
    );
  }"""
  
    content = content.replace(old_text_overlay_end, new_text_overlay_end)
    
    with open('lib/ui/widgets/canvas_widget.dart', 'w', encoding='utf-8') as f:
        f.write(content)

if __name__ == '__main__':
    process_file()
