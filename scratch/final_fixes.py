import re

def process_file():
    with open('lib/ui/widgets/canvas_widget.dart', 'r', encoding='utf-8') as f:
        content = f.read()

    # 1. Remove the custom centering/clamping code entirely.
    # We want to remove the initialization tx computation and the onInteractionUpdate X-clamping.
    
    old_init = """                          // Compute initial scale so canvas fits with 20px margin each side on mobile
                          final double scale = viewportWidth < 800
                              ? (viewportWidth - 40.0) / 800.0
                              : 1.0;
                          // Perfect centering: tx so that scaled canvas sits in the middle of viewport
                          // Matrix4 applies: point_screen = scale * point_canvas + tx
                          // We want: scale * 0 + tx = (viewportWidth - paperWidth * scale) / 2
                          final double tx = (viewportWidth - paperWidth * scale) / 2.0;
                          _transformationController.value = Matrix4.identity()
                            ..scale(scale, scale, 1.0)
                            ..setTranslationRaw(tx, 0.0, 0.0);"""
                            
    new_init = """                          // Just scale to fit horizontally, no artificial translation/centering
                          final double scale = viewportWidth < 800
                              ? viewportWidth / 800.0
                              : 1.0;
                          _transformationController.value = Matrix4.identity()
                            ..scale(scale, scale, 1.0);"""
    
    content = content.replace(old_init, new_init)
    
    # 2. Make boundaryMargin infinite
    old_boundary = """                              boundaryMargin: _hasPdf
                                  ? const EdgeInsets.all(0)
                                  : const EdgeInsets.only(bottom: 250.0),"""
    new_boundary = """                              boundaryMargin: const EdgeInsets.all(double.infinity),"""
    content = content.replace(old_boundary, new_boundary)
    
    # 3. Remove X clamping from onInteractionUpdate and adjust Y overscroll
    # I'll replace the whole onInteractionUpdate body.
    
    old_update = """                              onInteractionUpdate: (details) {
                                if (_hasPdf) return;

                                final Matrix4 m = _transformationController.value;
                                // Row-major: m.entry(row, col)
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

                                // ── Y overscroll for pull-to-add-page ───────────────
                                final double scaledHeight = canvasHeight * scale;
                                double normalMinTy = _viewportHeight - scaledHeight;
                                if (normalMinTy > 0) normalMinTy = 0;
                                final double overscroll = normalMinTy - ty;
                                if (overscroll > 0) {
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
                                } else {
                                  if (_pullStatus != "none") setState(() => _pullStatus = "none");
                                }

                                // Apply clamped tx back
                                if (tx != m.entry(0, 3)) {
                                  final Matrix4 clamped = m.clone()..setTranslationRaw(tx, ty, 0.0);
                                  _transformationController.value = clamped;
                                }
                              },"""
                              
    new_update = """                              onInteractionUpdate: (details) {
                                if (_hasPdf) return;

                                final Matrix4 m = _transformationController.value;
                                final double scale = m.entry(0, 0);
                                double ty = m.entry(1, 3);

                                // ── Y overscroll for pull-to-add-page ───────────────
                                final double scaledHeight = canvasHeight * scale;
                                double normalMinTy = _viewportHeight - scaledHeight;
                                if (normalMinTy > 0) normalMinTy = 0;
                                
                                // Because we made boundaryMargin infinite, overscroll works freely.
                                // Account for scale so it's consistent on mobile and desktop
                                final double unscaledOverscroll = (normalMinTy - ty) / scale;
                                
                                if (unscaledOverscroll > 0) {
                                  if (unscaledOverscroll >= 100.0) {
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
                                } else {
                                  if (_pullStatus != "none") setState(() => _pullStatus = "none");
                                }
                              },"""
                              
    content = content.replace(old_update, new_update)
    
    # 4. Remove text box border
    old_border = """              decoration: BoxDecoration(
                border: isEditing 
                    ? Border.all(color: Colors.blueAccent, width: 1.5)
                    : Border.all(color: Colors.transparent),
              ),"""
    new_border = """              decoration: const BoxDecoration(
                border: Border.fromBorderSide(BorderSide(color: Colors.transparent)),
              ),"""
    content = content.replace(old_border, new_border)

    with open('lib/ui/widgets/canvas_widget.dart', 'w', encoding='utf-8') as f:
        f.write(content)

if __name__ == '__main__':
    process_file()
