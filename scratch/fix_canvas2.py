import re

def process_file():
    with open('lib/ui/widgets/canvas_widget.dart', 'r', encoding='utf-8') as f:
        content = f.read()

    # Fix 1: Zoom / Center issue
    # Replace the initialization logic in build
    old_zoom = """                      if (!_hasPdf && !_isZoomInitialized) {
                        _isZoomInitialized = true;
                        WidgetsBinding.instance.addPostFrameCallback((_) {
                          if (mounted) {
                            if (actualCanvasWidth < 800) {
                              final offsetX = (actualCanvasWidth - 800) / 2.0;
                              _transformationController.value = Matrix4.identity()..translate(offsetX, 0.0);
                            } else {
                              _transformationController.value = Matrix4.identity();
                            }
                          }
                        });
                      }"""
    
    new_zoom = """                      if (!_hasPdf && !_isZoomInitialized) {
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
                      }"""
    
    content = content.replace(old_zoom, new_zoom)

    # Fix 2: Panning instability
    # Remove _panEnabled and _multiTouchGesture from state and use local variables or non-setState variables.
    
    # We will replace `bool _panEnabled = true;` with `bool _isStylusActive = false;`
    content = content.replace('bool _panEnabled = true;', 'bool _isStylusActive = false;')
    
    # In `build`, determine panEnabled dynamically:
    # We need to find where `InteractiveViewer` is created and pass `panEnabled: !isTouchDrawingEnabled && !_isStylusActive,`
    
    # Let's replace the `panEnabled: _panEnabled,` with `panEnabled: !isTouchDrawingEnabled && !_isStylusActive,`
    content = content.replace('panEnabled: _panEnabled,', 'panEnabled: !isTouchDrawingEnabled && !_isStylusActive,')

    # Now we must fix the Listener pointer events.
    # We will just rewrite the `onPointerDown`, `onPointerMove`, `onPointerUp`, `onPointerCancel` handlers
    
    old_listener = """                                          onPointerDown: (event) {
                                            // Track touch pointers for multi-touch detection
                                            if (event.kind == PointerDeviceKind.touch) {
                                              _activeTouchPointers.add(event.pointer);
                                              if (_activeTouchPointers.length >= 2) {
                                                // Two or more fingers: switch to pan/zoom mode
                                                setState(() {
                                                  _multiTouchGesture = true;
                                                  _panEnabled = true;
                                                  // Cancel any in-progress stroke
                                                  _currentStroke = null;
                                                });
                                                return;
                                              }
                                            }

                                            // Stylus/pen: always lock pan so drawing doesn't scroll
                                            if (event.kind == PointerDeviceKind.stylus ||
                                                event.kind == PointerDeviceKind.invertedStylus) {
                                              if (_panEnabled) setState(() => _panEnabled = false);
                                            }

                                            if (_activeEditingTextId != null) {
                                              // Let TapRegion handle closing the text field.
                                              return;
                                            } else if (_isTextMode) {
                                              _createNewText(event.localPosition, activeNote);
                                              return;
                                            }
                                            
                                            if (_isTextMode) return;
                                            _onPointerDown(event, activeNote);
                                          },
                                          onPointerMove: (event) {
                                            if (event.kind == PointerDeviceKind.touch && _multiTouchGesture) return;
                                            if (!_shouldDraw(event)) return;
                                            _onPointerMove(event, activeNote);
                                          },
                                          onPointerUp: (event) {
                                            if (event.kind == PointerDeviceKind.touch) {
                                              _activeTouchPointers.remove(event.pointer);
                                              if (_activeTouchPointers.isEmpty) {
                                                setState(() {
                                                  _multiTouchGesture = false;
                                                  // Re-enable pan once all fingers lifted
                                                  _panEnabled = true;
                                                });
                                              }
                                            } else if (event.kind == PointerDeviceKind.stylus ||
                                                       event.kind == PointerDeviceKind.invertedStylus) {
                                              // Re-enable pan after pen lifted
                                              if (!_panEnabled) setState(() => _panEnabled = true);
                                            }
                                            if (_multiTouchGesture) return;
                                            _onPointerUp(event, activeNote);
                                          },
                                          onPointerCancel: (event) {
                                            if (event.kind == PointerDeviceKind.touch) {
                                              _activeTouchPointers.remove(event.pointer);
                                              if (_activeTouchPointers.isEmpty) {
                                                setState(() {
                                                  _multiTouchGesture = false;
                                                  _panEnabled = true;
                                                });
                                              }
                                            } else {
                                              if (!_panEnabled) setState(() => _panEnabled = true);
                                            }
                                            if (_multiTouchGesture) return;
                                            _onPointerUp(event, activeNote);
                                          },"""
    
    # In the actual file, we might have slightly different old_listener due to previous edits or formatting.
    # Let's use regex to replace the whole `onPointerDown` to `onPointerCancel` block.
    
    new_listener = """                                          onPointerDown: (event) {
                                            if (event.kind == PointerDeviceKind.touch) {
                                              _activeTouchPointers.add(event.pointer);
                                              if (_activeTouchPointers.length >= 2) {
                                                _multiTouchGesture = true;
                                                _currentStroke = null;
                                                return;
                                              }
                                            }

                                            if (event.kind == PointerDeviceKind.stylus || event.kind == PointerDeviceKind.invertedStylus) {
                                              if (!_isStylusActive) setState(() => _isStylusActive = true);
                                            }

                                            if (_activeEditingTextId != null) {
                                              return;
                                            } else if (_isTextMode) {
                                              _createNewText(event.localPosition, activeNote);
                                              return;
                                            }
                                            
                                            if (_isTextMode) return;
                                            _onPointerDown(event, activeNote);
                                          },
                                          onPointerMove: (event) {
                                            if (event.kind == PointerDeviceKind.touch && _multiTouchGesture) return;
                                            if (!_shouldDraw(event)) return;
                                            _onPointerMove(event, activeNote);
                                          },
                                          onPointerUp: (event) {
                                            if (event.kind == PointerDeviceKind.touch) {
                                              _activeTouchPointers.remove(event.pointer);
                                              if (_activeTouchPointers.isEmpty) {
                                                _multiTouchGesture = false;
                                              }
                                            } else if (event.kind == PointerDeviceKind.stylus || event.kind == PointerDeviceKind.invertedStylus) {
                                              if (_isStylusActive) setState(() => _isStylusActive = false);
                                            }
                                            if (_multiTouchGesture) return;
                                            _onPointerUp(event, activeNote);
                                          },
                                          onPointerCancel: (event) {
                                            if (event.kind == PointerDeviceKind.touch) {
                                              _activeTouchPointers.remove(event.pointer);
                                              if (_activeTouchPointers.isEmpty) {
                                                _multiTouchGesture = false;
                                              }
                                            } else if (event.kind == PointerDeviceKind.stylus || event.kind == PointerDeviceKind.invertedStylus) {
                                              if (_isStylusActive) setState(() => _isStylusActive = false);
                                            }
                                            if (_multiTouchGesture) return;
                                            _onPointerUp(event, activeNote);
                                          },"""

    # We will use regex to find and replace
    pattern = re.compile(r'onPointerDown: \(event\) \{.*?onPointerCancel: \(event\) \{.*?\},', re.DOTALL)
    content = pattern.sub(new_listener, content)

    # We also need to fix `if (event.kind == PointerDeviceKind.touch && _multiTouchGesture) return;`
    # In _onPointerDown:
    content = content.replace('if (event.kind == PointerDeviceKind.touch && _multiTouchGesture) return;', 'if (_multiTouchGesture) return;')

    with open('lib/ui/widgets/canvas_widget.dart', 'w', encoding='utf-8') as f:
        f.write(content)
        
    print("Canvas Widget Updated")

if __name__ == '__main__':
    process_file()
