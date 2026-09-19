import 'dart:ui' as ui;
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'dart:io';
import '../data/models/inknote_model.dart';

class ImageManipulationHelper {
  static ImageData? _clipboardImage;

  /// Kopyalanan resmi panoya kaydeder.
  static void copyImage(ImageData image) {
    _clipboardImage = ImageData(
      id: '', // Will be assigned on paste
      path: image.path,
      x: image.x,
      y: image.y,
      width: image.width,
      height: image.height,
      rotation: image.rotation,
    );
  }

  /// Panodaki resmi verilen konuma yapıştırır.
  static ImageData? pasteImage(Offset offset) {
    if (_clipboardImage == null) return null;

    return ImageData(
      id: DateTime.now().millisecondsSinceEpoch.toString(),
      path: _clipboardImage!.path,
      x: offset.dx,
      y: offset.dy,
      width: _clipboardImage!.width,
      height: _clipboardImage!.height,
      rotation: _clipboardImage!.rotation,
    );
  }

  /// Pano boş mu kontrol eder.
  static bool get hasClipboardImage => _clipboardImage != null;

  /// Verilen dosyayı belirtilen dikdörtgen alanına göre kırpar ve aynı (veya yeni) bir dosyaya kaydeder.
  /// [displaySize] resmin ekranda gösterildiği boyutu (veya orantıyı) temsil eder, kırpma dikdörtgeni buna göredir.
  static Future<String> cropImageFile(
    String imagePath,
    Rect cropRect,
    Size displaySize,
  ) async {
    final file = File(imagePath);
    if (!await file.exists()) return imagePath;

    final bytes = await file.readAsBytes();
    final codec = await ui.instantiateImageCodec(bytes);
    final frame = await codec.getNextFrame();
    final image = frame.image;

    // Ekranda görünen boyut ile resmin gerçek boyutu arasındaki oranı hesapla
    final scaleX = image.width / displaySize.width;
    final scaleY = image.height / displaySize.height;

    final srcRect = Rect.fromLTRB(
      cropRect.left * scaleX,
      cropRect.top * scaleY,
      cropRect.right * scaleX,
      cropRect.bottom * scaleY,
    );

    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    final dstRect = Rect.fromLTWH(0, 0, srcRect.width, srcRect.height);

    canvas.drawImageRect(image, srcRect, dstRect, Paint());

    final picture = recorder.endRecording();
    final croppedImg = await picture.toImage(
      srcRect.width.toInt(),
      srcRect.height.toInt(),
    );
    final byteData = await croppedImg.toByteData(
      format: ui.ImageByteFormat.png,
    );

    if (byteData == null) return imagePath;

    final newBytes = byteData.buffer.asUint8List();

    // Orijinal dosyanın bulunduğu klasöre yeni bir dosya olarak kaydet
    final dir = file.parent;
    final newPath =
        '${dir.path}/cropped_${DateTime.now().millisecondsSinceEpoch}.png';
    final newFile = File(newPath);
    await newFile.writeAsBytes(newBytes);

    return newPath;
  }
}
