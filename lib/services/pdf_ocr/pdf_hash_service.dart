
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

class PdfHashService {
  const PdfHashService._();

  static Future<String> sha256File(String path) {
    return compute(_sha256FileByPath, path);
  }
}

Future<String> _sha256FileByPath(String path) async {
  final file = File(path);
  if (!await file.exists()) {
    throw FileSystemException('PDF bulunamadı', path);
  }

  final digest = await sha256.bind(file.openRead()).first;
  return digest.toString();
}
