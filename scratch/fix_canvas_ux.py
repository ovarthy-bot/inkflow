import re

def process_file():
    with open('lib/ui/widgets/canvas_widget.dart', 'r', encoding='utf-8') as f:
        content = f.read()

    # 1. Update _buildToolbar
    old_toolbar = """  Widget _buildToolbar(model.InknoteModel activeNote, Color canvasBackgroundColor) {
    final theme = Theme.of(context);
    
    return Container(
      color: theme.colorScheme.surface,
      padding: const EdgeInsets.symmetric(horizontal: 24.0, vertical: 12.0),
      child: Column(
        children: [
          // Tools row
          Wrap(
            spacing: 8.0,
            runSpacing: 8.0,
            crossAxisAlignment: WrapCrossAlignment.center,"""

    new_toolbar = """  Widget _buildToolbar(model.InknoteModel activeNote, Color canvasBackgroundColor) {
    final theme = Theme.of(context);
    
    return Container(
      color: theme.colorScheme.surface,
      height: 56.0,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16.0),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,"""
          
    content = content.replace(old_toolbar, new_toolbar)
    
    # 2. Replace Wrap's closing
    # Looking for:
    #             ],
    #           ),
    #       ],
    #     ),
    #   );
    # }
    # 
    # void _undo(model.InknoteModel activeNote) {
    
    old_wrap_end = """            ],
          ),
        ],
      ),
    );
  }

  void _undo(model.InknoteModel activeNote) {"""

    new_wrap_end = """          ],
        ),
      ),
    );
  }

  void _undo(model.InknoteModel activeNote) {"""
  
    content = content.replace(old_wrap_end, new_wrap_end)
    
    # 3. Increase Swipe Threshold and add haptics
    # Looking for:
    #                                 if (overscroll > 0) {
    #                                   if (overscroll >= 120.0) {
    #                                     if (_pullStatus != "release") setState(() => _pullStatus = "release");
    #                                   } else {
    #                                     if (_pullStatus != "pull") setState(() => _pullStatus = "pull");
    #                                   }
    #                                 } else {
    
    old_overscroll = """                                if (overscroll > 0) {
                                  if (overscroll >= 120.0) {
                                    if (_pullStatus != "release") setState(() => _pullStatus = "release");
                                  } else {
                                    if (_pullStatus != "pull") setState(() => _pullStatus = "pull");
                                  }
                                } else {"""
                                
    new_overscroll = """                                if (overscroll > 0) {
                                  if (overscroll >= 150.0) {
                                    if (_pullStatus != "release") {
                                      HapticFeedback.mediumImpact();
                                      setState(() => _pullStatus = "release");
                                    }
                                  } else {
                                    if (_pullStatus != "pull") {
                                      HapticFeedback.lightImpact();
                                      setState(() => _pullStatus = "pull");
                                    }
                                  }
                                } else {"""
                                
    content = content.replace(old_overscroll, new_overscroll)
    
    # 4. Haptics on add
    # Looking for:
    #                               if (_pullStatus == "release") {
    #                                 setState(() {
    #                                   activeNote.pageCount += 1;
    #                                   _pullStatus = "none";
    #                                 });
    
    old_add_page = """                              if (_pullStatus == "release") {
                                  setState(() {
                                    activeNote.pageCount += 1;
                                    _pullStatus = "none";
                                  });"""
                                  
    new_add_page = """                              if (_pullStatus == "release") {
                                  HapticFeedback.heavyImpact();
                                  setState(() {
                                    activeNote.pageCount += 1;
                                    _pullStatus = "none";
                                  });"""
                                  
    content = content.replace(old_add_page, new_add_page)
    
    # 5. Fix panning vs drawing
    # Looking for:
    # panEnabled: !isTouchDrawingEnabled && !_isStylusActive,
    # and
    #   bool _shouldDraw(PointerEvent event) {
    
    old_pan_enabled = """                              panEnabled: !isTouchDrawingEnabled && !_isStylusActive,"""
    new_pan_enabled = """                              panEnabled: !isTouchDrawingEnabled,"""
    content = content.replace(old_pan_enabled, new_pan_enabled)
    
    old_should_draw = """  bool _shouldDraw(PointerEvent event) {
    if (event.kind == PointerDeviceKind.stylus || event.kind == PointerDeviceKind.invertedStylus) {
      return true;
    }
    if (event.kind == PointerDeviceKind.touch) {
      if (isTouchDrawingEnabled) return true;
    }
    return false;
  }"""
  
    new_should_draw = """  bool _shouldDraw(PointerEvent event) {
    if (event.kind == PointerDeviceKind.stylus || event.kind == PointerDeviceKind.invertedStylus) {
      return true;
    }
    if (event.kind == PointerDeviceKind.touch) {
      // Get settings from Provider directly if possible, or we rely on the state logic
      // But _shouldDraw doesn't have isTouchDrawingEnabled in scope.
      // Wait, isTouchDrawingEnabled is local to build(). I need to use ref.read(settingsProvider).
      final isTouchDrawingEnabled = ref.read(settingsProvider).isTouchDrawingEnabled;
      if (isTouchDrawingEnabled) return true;
    }
    return false;
  }"""
  
    # Wait, in the existing file, _shouldDraw doesn't take isTouchDrawingEnabled.
    # Ah, let's see if _shouldDraw is actually like this. 
    # Let me just check the file using view_file or grep first.
    
    with open('lib/ui/widgets/canvas_widget.dart', 'w', encoding='utf-8') as f:
        f.write(content)

if __name__ == '__main__':
    process_file()
