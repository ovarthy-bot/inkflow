import re

def process_file():
    with open('lib/ui/widgets/canvas_widget.dart', 'r', encoding='utf-8') as f:
        content = f.read()

    # 1. Fix initialization to center if smaller than viewport
    old_init = """                          // Just scale to fit horizontally, no artificial translation/centering
                          final double scale = viewportWidth < 800
                              ? viewportWidth / 800.0
                              : 1.0;
                          _transformationController.value = Matrix4.identity()
                            ..scale(scale, scale, 1.0);"""
                            
    new_init = """                          // Scale to fit horizontally, center if viewport is wider than scaled paper
                          final double scale = viewportWidth < 800
                              ? viewportWidth / 800.0
                              : 1.0;
                          final double tx = viewportWidth > 800.0 * scale 
                              ? (viewportWidth - 800.0 * scale) / 2.0 
                              : 0.0;
                          _transformationController.value = Matrix4.identity()
                            ..scale(scale, scale, 1.0)
                            ..setTranslationRaw(tx, 0.0, 0.0);"""
    
    if old_init in content:
        content = content.replace(old_init, new_init)
    else:
        print("old_init not found")
        
    # 2. Re-add alignment: Alignment.topLeft and infinite boundaryMargin (since we manually clamp tx)
    old_interactive = """                          Positioned.fill(
                            child: InteractiveViewer(
                                alignment: Alignment.topCenter,
                                clipBehavior: Clip.none,
                                transformationController: _transformationController,
                              minScale: 0.1,
                              maxScale: 20.0,
                              boundaryMargin: _hasPdf
                                  ? const EdgeInsets.all(0)
                                  : const EdgeInsets.only(bottom: double.infinity),"""
                                  
    new_interactive = """                          Positioned.fill(
                            child: InteractiveViewer(
                                alignment: Alignment.topLeft,
                                clipBehavior: Clip.none,
                                transformationController: _transformationController,
                              minScale: 0.1,
                              maxScale: 20.0,
                              boundaryMargin: const EdgeInsets.all(double.infinity),"""
    
    if old_interactive in content:
        content = content.replace(old_interactive, new_interactive)
    else:
        print("old_interactive not found")
        
    # 3. Restore X clamping in onInteractionUpdate
    old_update = """                              onInteractionUpdate: (details) {
                                if (_hasPdf) return;

                                final Matrix4 m = _transformationController.value;
                                final double scale = m.entry(0, 0);
                                double ty = m.entry(1, 3);

                                // ── Y overscroll for pull-to-add-page ───────────────"""
                                
    new_update = """                              onInteractionUpdate: (details) {
                                if (_hasPdf) return;

                                final Matrix4 m = _transformationController.value;
                                final double scale = m.entry(0, 0);
                                double tx = m.entry(0, 3);
                                double ty = m.entry(1, 3);
                                
                                // ── Symmetrical X clamping ──────────────────────────
                                final double scaledWidth = paperWidth * scale;
                                final double excess = scaledWidth - viewportWidth;
                                double minTx, maxTx;
                                if (excess > 0) {
                                  // Canvas wider than viewport: allow panning up to ±excess/2
                                  maxTx = excess / 2.0;
                                  minTx = -maxTx;
                                } else {
                                  // Canvas narrower: lock to center
                                  minTx = maxTx = (viewportWidth - scaledWidth) / 2.0;
                                }
                                tx = tx.clamp(minTx, maxTx);

                                // ── Y overscroll for pull-to-add-page ───────────────"""
                                
    if old_update in content:
        content = content.replace(old_update, new_update)
    else:
        print("old_update not found")
        
    # 4. We also need to apply the clamped tx back at the end of onInteractionUpdate!
    # Currently it ends with:
    #                               } else {
    #                                 if (_pullStatus != "none") setState(() => _pullStatus = "none");
    #                               }
    #                             },
    # We must insert the tx apply block before the closing brace of onInteractionUpdate.
    
    old_update_end = """                                } else {
                                  if (_pullStatus != "none") setState(() => _pullStatus = "none");
                                }
                              },"""
                              
    new_update_end = """                                } else {
                                  if (_pullStatus != "none") setState(() => _pullStatus = "none");
                                }
                                
                                // Apply clamped tx back
                                if (tx != m.entry(0, 3)) {
                                  final Matrix4 clamped = m.clone()..setTranslationRaw(tx, ty, 0.0);
                                  _transformationController.value = clamped;
                                }
                              },"""
                              
    if old_update_end in content:
        content = content.replace(old_update_end, new_update_end)
    else:
        print("old_update_end not found")

    with open('lib/ui/widgets/canvas_widget.dart', 'w', encoding='utf-8') as f:
        f.write(content)

if __name__ == '__main__':
    process_file()
