import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inkflow/data/models/inknote_model.dart';
import 'package:inkflow/providers/note_providers.dart';
import 'package:inkflow/providers/suggestion_provider.dart';
import 'package:inkflow/services/suggestion/suggestion_service.dart';
import 'package:inkflow/ui/widgets/canvas_widget.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Diskten/Drive'dan bağımsız not listesi — bkz. checklist_backspace_test.dart.
class _FakeNotes extends NotesNotifier {
  _FakeNotes(this._initial);

  final List<InknoteModel> _initial;

  @override
  List<InknoteModel> build() => _initial;

  @override
  Future<void> updateNote(InknoteModel note) async {
    state = [
      for (final n in state)
        if (n.id == note.id) note else n,
    ];
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    final docs = Directory.systemTemp.createTempSync('inkflow_canvas').path;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (call) async => docs,
        );
  });

  Future<ProviderContainer> pumpCanvas(WidgetTester tester) async {
    tester.view.physicalSize = const Size(900, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final note = InknoteModel(
      id: 'n1',
      createdAt: DateTime(2026, 10, 8),
      updatedAt: DateTime(2026, 10, 8),
    );
    final container = ProviderContainer(
      overrides: [
        notesProvider.overrideWith(() => _FakeNotes([note])),
        suggestionServiceProvider.overrideWith((ref) => SuggestionService()),
      ],
    );
    addTearDown(container.dispose);
    container.read(activeNoteProvider.notifier).setNote(note);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: Scaffold(body: CanvasWidget())),
      ),
    );
    await tester.pump();
    return container;
  }

  testWidgets(
    'kalemle çizilen kapalı dairemsi bir strok, gerçek dokunma olayları '
    'üzerinden otomatik olarak temiz bir daireye dönüştürülür',
    (tester) async {
      final container = await pumpCanvas(tester);
      const center = Offset(300, 400);
      const radius = 100.0;
      const n = 40;

      final gesture = await tester.startGesture(
        center + const Offset(radius, 0),
        kind: PointerDeviceKind.stylus,
      );
      for (var i = 1; i <= n; i++) {
        final angle = 2 * math.pi * i / n;
        await gesture.moveTo(
          center + Offset(radius * math.cos(angle), radius * math.sin(angle)),
        );
      }
      await gesture.up();
      await tester.pump();

      final note = container.read(activeNoteProvider);
      expect(note, isNotNull);
      expect(note!.strokes, hasLength(1));
      final stroke = note.strokes.single;

      // Ekran koordinatları (tester.startGesture) ile Stroke'un sakladığı
      // yerel/sayfa koordinatları arasında tuvalin kendi başlangıç
      // pan/zoom'undan kaynaklı bir dönüşüm olabileceğinden, sabit bir
      // merkez varsaymak yerine stroke'un KENDİ ortalama merkezine göre
      // tutarlılığı (tüm noktaların o merkeze EŞİT uzaklıkta olup olmadığını)
      // ölçüyoruz — bu, herhangi bir öteleme/ölçeklemeden bağımsızdır.
      final cx =
          stroke.points.map((p) => p.x).reduce((a, b) => a + b) /
          stroke.points.length;
      final cy =
          stroke.points.map((p) => p.y).reduce((a, b) => a + b) /
          stroke.points.length;
      final distances = [
        for (final p in stroke.points)
          math.sqrt(math.pow(p.x - cx, 2) + math.pow(p.y - cy, 2)),
      ];
      final mean = distances.reduce((a, b) => a + b) / distances.length;
      final variance =
          distances.map((d) => math.pow(d - mean, 2)).reduce((a, b) => a + b) /
          distances.length;
      final stdDev = math.sqrt(variance);

      // Temiz bir daireye (algoritmanın 64+1 noktayla örneklediği şekle)
      // dönüştürüldüğünü hem nokta SAYISIYLA (ham ~40 girişten farklı,
      // sabit 65) hem de merkeze eşit uzaklıkla doğruluyoruz.
      expect(stroke.points.length, 65);
      expect(
        stdDev,
        lessThan(mean * 0.02),
        reason:
            'temiz bir dairede tüm noktalar merkeze neredeyse eşit uzaklıkta '
            'olmalı (std sapma: $stdDev, ortalama yarıçap: $mean)',
      );
    },
  );

  testWidgets(
    'kalemle çizilen açık (el yazısı benzeri) bir strok ŞEKLE ÇEVRİLMEZ, '
    'ham noktalar olduğu gibi kalır',
    (tester) async {
      final container = await pumpCanvas(tester);

      // Başlangıcına hiç dönmeyen, geniş bir zigzag — el yazısını taklit eder.
      final rawPoints = [
        for (var i = 0; i < 20; i++)
          Offset(300.0 + i * 15, 400 + 30 * math.sin(i * 0.9)),
      ];

      final gesture = await tester.startGesture(
        rawPoints.first,
        kind: PointerDeviceKind.stylus,
      );
      for (final p in rawPoints.skip(1)) {
        await gesture.moveTo(p);
      }
      await gesture.up();
      await tester.pump();

      final note = container.read(activeNoteProvider);
      expect(note, isNotNull);
      expect(note!.strokes, hasLength(1));
      final stroke = note.strokes.single;

      // Şekle dönüştürülseydi nokta sayısı HER ZAMAN sabit bir şekil imzasına
      // (daire=65, kare=5, üçgen=4, yıldız=11) sıçrardı; dönüştürülmediyse
      // ham giriş nokta sayısına (20, _onPointerMove'un piksel-altı eleme
      // filtresi 15px'lik adımları asla düşürmeyeceğinden) eşit kalır.
      expect(stroke.points.length, rawPoints.length);
    },
  );
}
