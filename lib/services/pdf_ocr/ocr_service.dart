
import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:ui';

import 'package:flutter/services.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';

import 'pdf_ocr_models.dart';
import '../../utils/windows_ocr_text_backend.dart';
import '../../data/models/ocr_text_block.dart';

/// Platform bağımsız OCR abstraction.
/// Android/iOS: Google ML Kit Text Recognition.
/// Windows: Windows.Media.Ocr (WinRT) backend.
///
/// OCR işi ayrı bir Dart isolate'ta yürütülür. Android/iOS'ta spawned isolate
/// BackgroundIsolateBinaryMessenger ile root isolate'a kaydedilir; böylece
/// platform kanalına dayalı ML Kit çağrıları UI isolate'ını meşgul etmez.
abstract class OcrService {
  Future<OcrPageResult> recognizeImageFile(
    String imagePath, {
    required int imageWidth,
    required int imageHeight,
    Duration timeout,
  });

  Future<void> dispose();
}

OcrService createPlatformOcrService() {
  if (Platform.isWindows) {
    return _IsolateOcrService(rootIsolateToken: null);
  }
  if (Platform.isAndroid || Platform.isIOS) {
    final token = RootIsolateToken.instance;
    if (token == null) {
      throw StateError('RootIsolateToken alınamadı.');
    }
    return _IsolateOcrService(rootIsolateToken: token);
  }
  throw UnsupportedError(
    'PDF OCR şu platformda desteklenmiyor: ${Platform.operatingSystem}',
  );
}

class _IsolateOcrService implements OcrService {
  final RootIsolateToken? rootIsolateToken;

  Isolate? _isolate;
  SendPort? _sendPort;
  ReceivePort? _receivePort;
  StreamSubscription<dynamic>? _subscription;
  Completer<void>? _ready;
  int _nextRequestId = 0;
  final Map<int, Completer<OcrPageResult>> _pending = {};

  _IsolateOcrService({required this.rootIsolateToken});

  Future<void> _ensureStarted() async {
    if (_sendPort != null) return;

    final ready = _ready ??= Completer<void>();
    _receivePort ??= ReceivePort();
    _subscription ??= _receivePort!.listen(_onWorkerMessage);

    try {
      _isolate ??= await Isolate.spawn(
        _ocrWorkerMain,
        <Object?>[_receivePort!.sendPort, rootIsolateToken],
        debugName: 'inkflow_pdf_ocr_worker',
      );
    } catch (e, st) {
      _ready = null;
      await _reset(e, st);
      rethrow;
    }

    await ready.future;
  }

  void _onWorkerMessage(dynamic message) {
    if (message is SendPort) {
      _sendPort = message;
      if (!(_ready?.isCompleted ?? true)) {
        _ready!.complete();
      }
      return;
    }

    if (message is! List || message.length < 2) return;

    final int requestId = message[0] as int;
    final payload = message[1];
    final completer = _pending.remove(requestId);
    if (completer == null) return;

    if (payload is Map && payload['ok'] == true) {
      final rawLines = payload['lines'];
      final blocks = <OcrTextBlock>[];
      if (rawLines is List) {
        for (final line in rawLines) {
          if (line is! Map) continue;
          blocks.add(
            OcrTextBlock(
              text: (line['text'] ?? '').toString(),
              bounds: Rect.fromLTRB(
                (line['left'] as num?)?.toDouble() ?? 0.0,
                (line['top'] as num?)?.toDouble() ?? 0.0,
                (line['right'] as num?)?.toDouble() ?? 0.0,
                (line['bottom'] as num?)?.toDouble() ?? 0.0,
              ),
              pageIndex: (line['page'] as num?)?.toInt() ?? 0,
              pageWidth: (line['pageWidth'] as num?)?.toDouble() ?? 0.0,
              pageHeight: (line['pageHeight'] as num?)?.toDouble() ?? 0.0,
            ),
          );
        }
      }
      completer.complete(
        OcrPageResult(
          imageWidth: (payload['imageWidth'] as num?)?.toInt() ?? 0,
          imageHeight: (payload['imageHeight'] as num?)?.toInt() ?? 0,
          blocks: blocks,
        ),
      );
      return;
    }

    completer.complete(
      OcrPageResult(
        imageWidth: 0,
        imageHeight: 0,
        blocks: const [],
        error: payload is Map
            ? payload['error']?.toString() ?? 'OCR worker hatası'
            : 'OCR worker hatası',
      ),
    );
  }

  @override
  Future<OcrPageResult> recognizeImageFile(
    String imagePath, {
    required int imageWidth,
    required int imageHeight,
    Duration timeout = const Duration(seconds: 60),
  }) async {
    await _ensureStarted();

    final requestId = _nextRequestId++;
    final completer = Completer<OcrPageResult>();
    _pending[requestId] = completer;

    _sendPort!.send(
      <Object>[
        requestId,
        imagePath,
        imageWidth,
        imageHeight,
      ],
    );

    try {
      return await completer.future.timeout(timeout);
    } on TimeoutException catch (e, st) {
      await _reset(
        TimeoutException(
          'OCR sayfa işlemi ${timeout.inSeconds} sn içinde tamamlanmadı.',
        ),
        st,
      );
      throw e;
    } catch (e, st) {
      await _reset(e, st);
      rethrow;
    }
  }

  Future<void> _reset(Object error, StackTrace? stackTrace) async {
    _isolate?.kill(priority: Isolate.immediate);
    _isolate = null;
    _sendPort = null;

    final oldSubscription = _subscription;
    _subscription = null;
    await oldSubscription?.cancel();

    _receivePort?.close();
    _receivePort = null;

    final oldReady = _ready;
    _ready = null;
    if (oldReady != null && !oldReady.isCompleted) {
      oldReady.completeError(error, stackTrace);
    }

    final pending = List<Completer<OcrPageResult>>.from(_pending.values);
    _pending.clear();
    for (final completer in pending) {
      if (!completer.isCompleted) {
        completer.completeError(error, stackTrace);
      }
    }
  }

  @override
  Future<void> dispose() async {
    await _reset(
      StateError('OCR service dispose edildi.'),
      StackTrace.current,
    );
  }
}

Future<void> _ocrWorkerMain(List<Object?> args) async {
  final SendPort mainPort = args[0] as SendPort;
  final RootIsolateToken? token = args[1] as RootIsolateToken?;

  if (token != null) {
    BackgroundIsolateBinaryMessenger.ensureInitialized(token);
  }

  TextRecognizer? recognizer;
  if (!Platform.isWindows) {
    recognizer = TextRecognizer(
      script: TextRecognitionScript.latin,
    );
  }

  final receivePort = ReceivePort();
  mainPort.send(receivePort.sendPort);

  await for (final message in receivePort) {
    if (message is! List || message.length < 4) continue;

    final int requestId = message[0] as int;
    final String imagePath = message[1] as String;
    final int imageWidth = message[2] as int;
    final int imageHeight = message[3] as int;

    try {
      if (Platform.isWindows) {
        final result =
            await WindowsOcrTextBackend.recognizeImageFile(imagePath);
        final lines = result.lines
            .map(
              (line) => <String, Object>{
                'text': line.text,
                'left': line.left,
                'top': line.top,
                'right': line.left + line.width,
                'bottom': line.top + line.height,
                'page': 0,
                'pageWidth': result.imageWidth,
                'pageHeight': result.imageHeight,
              },
            )
            .toList();

        mainPort.send(<Object?>[
          requestId,
          <String, Object?>{
            'ok': true,
            'imageWidth': result.imageWidth.round(),
            'imageHeight': result.imageHeight.round(),
            'lines': lines,
          },
        ]);
        continue;
      }

      if (recognizer == null) {
        throw UnsupportedError('OCR recognizer başlatılamadı.');
      }

      final inputImage = InputImage.fromFilePath(imagePath);
      final recognizedText = await recognizer.processImage(inputImage);
      final lines = <Map<String, Object>>[];

      for (final block in recognizedText.blocks) {
        for (final line in block.lines) {
          if (line.text.trim().isEmpty) continue;
          final b = line.boundingBox;
          lines.add({
            'text': line.text,
            'left': b.left.toDouble(),
            'top': b.top.toDouble(),
            'right': b.right.toDouble(),
            'bottom': b.bottom.toDouble(),
            'page': 0,
            'pageWidth': imageWidth,
            'pageHeight': imageHeight,
          });
        }
      }

      mainPort.send(<Object?>[
        requestId,
        <String, Object?>{
          'ok': true,
          'imageWidth': imageWidth,
          'imageHeight': imageHeight,
          'lines': lines,
        },
      ]);
    } catch (e, st) {
      mainPort.send(<Object?>[
        requestId,
        <String, Object?>{
          'ok': false,
          'error': '$e\n$st',
        },
      ]);
    }
  }

  await recognizer?.close();
}
