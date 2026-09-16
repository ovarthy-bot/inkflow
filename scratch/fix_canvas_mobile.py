import re

def process_file():
    with open('lib/ui/widgets/canvas_widget.dart', 'r', encoding='utf-8') as f:
        content = f.read()

    # 1. Update LayoutBuilder builder start
    old_layout = """                    builder: (context, constraints) {
                      _viewportHeight = constraints.maxHeight;
                      final actualCanvasWidth = constraints.maxWidth;
                      final double canvasHeight = 1131.0 * (_hasPdf ? _pdfPageCount : activeNote.pageCount);
                      if (!_hasPdf && !_isZoomInitialized) {
                        _isZoomInitialized = true;
                        WidgetsBinding.instance.addPostFrameCallback((_) {
                          if (mounted) {
                            if (actualCanvasWidth < 800) {
                              final scale = actualCanvasWidth / 800.0;
                              _transformationController.value = Matrix4.identity()..scale(scale);
                            } else {
                              _transformationController.value = Matrix4.identity();
                            }
                          }
                        });
                      }
                      
                      return Stack("""

    new_layout = """                    builder: (context, constraints) {
                      _viewportHeight = constraints.maxHeight;
                      final actualCanvasWidth = constraints.maxWidth;
                      final double canvasHeight = 1131.0 * (_hasPdf ? _pdfPageCount : activeNote.pageCount);
                      
                      double outerWidth;
                      double innerPaperWidth;
                      double initialScale;
                      
                      if (actualCanvasWidth >= 800) {
                        outerWidth = actualCanvasWidth;
                        innerPaperWidth = _hasPdf ? 800.0 : actualCanvasWidth;
                        initialScale = 1.0;
                      } else {
                        // Mobile: 20px padding on each side (40px total)
                        initialScale = (actualCanvasWidth - 40) / 800.0;
                        if (initialScale < 0.1) initialScale = 0.1;
                        outerWidth = actualCanvasWidth / initialScale;
                        innerPaperWidth = 800.0;
                      }

                      if (!_hasPdf && !_isZoomInitialized) {
                        _isZoomInitialized = true;
                        WidgetsBinding.instance.addPostFrameCallback((_) {
                          if (mounted) {
                             _transformationController.value = Matrix4.identity()..scale(initialScale);
                          }
                        });
                      }
                      
                      return Stack("""

    content = content.replace(old_layout, new_layout)

    # 2. Update Outer Container width
    old_outer = """                              child: Container(
                                width: _hasPdf ? 800 : (actualCanvasWidth > 800 ? actualCanvasWidth : 800),
                                height: canvasHeight,
                                color: Theme.of(context).colorScheme.surfaceContainerHighest,"""
                                
    new_outer = """                              child: Container(
                                width: outerWidth,
                                height: canvasHeight,
                                color: Theme.of(context).colorScheme.surfaceContainerHighest,"""
                                
    content = content.replace(old_outer, new_outer)

    # 3. Update Inner Container width
    old_inner = """                                    Container(
                                      width: _hasPdf ? 800 : (actualCanvasWidth > 800 ? actualCanvasWidth : 800),
                                      height: canvasHeight,
                                      color: canvasBackgroundColor,"""
                                      
    new_inner = """                                    Container(
                                      width: innerPaperWidth,
                                      height: canvasHeight,
                                      color: canvasBackgroundColor,"""
                                      
    content = content.replace(old_inner, new_inner)

    # 4. Update Watermark width
    old_watermark = """                                                child: Container(
                                                  height: 1131.0, // Fixed height per page
                                                  width: _hasPdf ? 800 : (actualCanvasWidth > 800 ? actualCanvasWidth : 800), // Match canvas width"""
                                                  
    new_watermark = """                                                child: Container(
                                                  height: 1131.0, // Fixed height per page
                                                  width: innerPaperWidth, // Match canvas width"""
                                                  
    content = content.replace(old_watermark, new_watermark)

    with open('lib/ui/widgets/canvas_widget.dart', 'w', encoding='utf-8') as f:
        f.write(content)
        
    print("Success")

if __name__ == '__main__':
    process_file()
