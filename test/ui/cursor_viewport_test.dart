import 'dart:io';
import 'package:flutter/material.dart';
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
    state = [for (final n in state) if (n.id == note.id) note else n];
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

  testWidgets(
    'klavye açılırken, çok satırlı bir metin kutusunun İLK satırında '
    'düzenleme yapılıyorsa tuval gereksiz yere kaydırılmaz — eskiden '
    '_adjustForKeyboard kutunun TAMAMININ altını görünür tutmaya çalışırdı '
    '(imlecin satırını değil), bu da uzun kutularda imleç ilk satırdayken '
    'bile büyük/alakasız bir kaydırmaya (ve zıplamaya) yol açardı.',
    (tester) async {
      tester.view.physicalSize = const Size(900, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(() => tester.view.resetViewInsets());

      // 25 satırlık (sarmalanmamış, '\n' ile ayrılmış) uzun bir metin kutusu:
      // tamamı 900px'lik görünür alanın çok üzerinde bir yükseklik gerektirir,
      // ama İLK satırı sayfanın en üstünde (y=50) olduğundan tek başına
      // rahatça görünür alana sığar.
      final longText = List.generate(25, (i) => 'Satır ${i + 1}').join('\n');
      final note = InknoteModel(
        id: 'n1',
        createdAt: DateTime(2026, 10, 8),
        updatedAt: DateTime(2026, 10, 8),
        texts: [
          TextData(
            id: 't1',
            text: longText,
            x: 0,
            y: 50,
            colorValue: 0xFF000000,
            fontSize: 12.0,
          ),
        ],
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

      // Metne dokunarak düzenlemeyi aç — 25 satırlık birleşik metin
      // widget'ının ORTASINA değil (bu, kutunun büyük kısmı ekran dışında
      // kaldığından ekranın çok altına denk gelip araç çubuğuna isabet
      // edebilir), özellikle İLK SATIRIN üstüne dokunuyoruz. Metin kutuları
      // checklist satırlarından farklı olarak İKİ dokunuş ister: ilk dokunuş
      // sadece SEÇER, ikincisi (aynı yere) düzenlemeyi başlatır (bkz.
      // _handleTextObjectPointerDown dokümanı: "İlk dokunuş sadece seçer").
      final tapPoint =
          tester.getTopLeft(find.textContaining('Satır 1')) +
          const Offset(20, 15);
      await tester.tapAt(tapPoint);
      await tester.pump(const Duration(milliseconds: 100));
      await tester.tapAt(tapPoint);
      await tester.pumpAndSettle();
      final editor = tester.widget<EditableText>(
        find.byType(EditableText).first,
      );
      editor.controller.selection = const TextSelection.collapsed(offset: 0);
      await tester.pump();

      final firstLineYBefore = tester.getTopLeft(find.textContaining('Satır 1')).dy;

      // Klavye açılıyormuş gibi görünür alanı daraltıyoruz (bkz.
      // didChangeMetrics → _adjustForKeyboard).
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      final firstLineYAfter = tester.getTopLeft(find.textContaining('Satır 1')).dy;
      final shift = (firstLineYBefore - firstLineYAfter).abs();

      // İlk satır zaten görünür alanda rahatça sığıyordu (klavye kapatsa
      // bile 900-300=600px'lik alanın içinde) — doğru davranışta kayma ya
      // hiç olmamalı ya da çok küçük olmalı. Eski (kutunun tamamını hedefleyen)
      // kodda bu kayma, 25 satırlık kutunun TAMAMINI görünür alana sığdırmaya
      // çalıştığından yüzlerce piksele ulaşırdı.
      expect(
        shift,
        lessThan(80.0),
        reason:
            'imleç 1. satırdayken tuval $shift px kaydı — bu, kaydırmanın '
            'hâlâ imlecin satırını değil kutunun tamamını hedeflediğini '
            'gösterir.',
      );
    },
  );
}
