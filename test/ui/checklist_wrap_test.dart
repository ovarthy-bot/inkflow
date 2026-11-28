import 'dart:io';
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

/// Bir satırı görünmesi kesin wrap edecek kadar uzun metinle doldurur: kelime
/// kelime sarmalanır, toplam genişlik checklist metin kolonunun (yaklaşık
/// 720 mantıksal px, ~36px görsel font) çok üzerinde.
const _longRowText =
    'Bu satır kasıtlı olarak çok uzun yazılmıştır ki checklist metin '
    'kutusunun genişliğini aşıp en az iki görsel satıra kırılmak zorunda '
    'kalsın ve checkbox hizası test edilebilsin';

/// Checklist bloğunu verilen sistem yazı tipi ölçeğinde ([textScale], Android
/// erişilebilirlik "yazı boyutu" / Windows ekran ölçeklemesinin test
/// karşılığı) düzenleme moduna açar, sonra GERÇEK `TextField`'ın kendi satır
/// kırmasıyla oluşan render yüksekliğini checkbox/sil kolonlarının (SADECE
/// offline ölçüme dayanan `_measureChecklistTextHeights`'tan türeyen) toplam
/// yüksekliğiyle karşılaştırır. Bu ikisi birbirinden BAĞIMSIZ render edilir
/// (bkz. canvas_widget.dart'taki `_buildActiveChecklistEditorOverlay`: bir
/// `Row`da yan yana duran ayrı kolonlar) — kök neden tam olarak bu ikisinin,
/// TextField ambient MediaQuery ölçeğini miras alırken ölçümün sabit kalması
/// yüzünden birbirinden sapabilmesiydi.
Future<void> expectChecklistEditorAligned(
  WidgetTester tester,
  double textScale,
) async {
  tester.view.physicalSize = const Size(900, 1400);
  tester.view.devicePixelRatio = 1.0;
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

  final note = InknoteModel(
    id: 'n1',
    createdAt: DateTime(2026, 10, 8),
    updatedAt: DateTime(2026, 10, 8),
    checklists: [
      ChecklistData(
        id: 'c1',
        x: 0,
        y: 100,
        rows: [
          ChecklistRow(id: 'r1', text: 'A'),
          ChecklistRow(id: 'r2', text: _longRowText),
          ChecklistRow(id: 'r3', text: 'B'),
        ],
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

  // Herhangi bir satıra dokunmak bloğu tek bir çok satırlı düzenleyiciye açar
  // (bkz. _startEditingChecklistAt); kısa 'A' satırına dokunuyoruz.
  await tester.tap(find.text('A'));
  await tester.pumpAndSettle();

  final checkboxes = find.byType(Checkbox);
  expect(checkboxes, findsNWidgets(3));
  final cbTop = tester.getTopLeft(checkboxes.at(0)).dy;
  final singleLineHeight =
      tester.getTopLeft(checkboxes.at(1)).dy -
      tester.getTopLeft(checkboxes.at(0)).dy;
  // 'B' tek satırlıktır: kolonun toplam yüksekliği, son checkbox'ın altı.
  final checkboxColumnHeight =
      tester.getBottomLeft(checkboxes.at(2)).dy - cbTop;

  final textField = find.byType(TextField);
  expect(textField, findsOneWidget);
  final textFieldHeight = tester.getSize(textField).height;

  expect(singleLineHeight, greaterThan(0));
  // TextField'ın gerçek render yüksekliği, checkbox kolonunun varsaydığı
  // yükseklikle (küçük bir tolerans dışında) aynı olmalı — aksi hâlde
  // checkbox/sil düğmeleri metnin yanlış satırının hizasında kalır.
  expect(
    textFieldHeight,
    closeTo(checkboxColumnHeight, singleLineHeight * 0.25),
    reason:
        'scale=$textScale: gerçek TextField yüksekliği ($textFieldHeight) '
        'checkbox kolonu yüksekliğinden ($checkboxColumnHeight) sapıyor — '
        'satır kırma noktaları artık birbirini tutmuyor.',
  );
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
    'checklist düzenleyicide TextField/checkbox kolonu hizası — varsayılan '
    'yazı tipi ölçeğinde (1.0x)',
    (tester) => expectChecklistEditorAligned(tester, 1.0),
  );

  testWidgets(
    'checklist düzenleyicide TextField/checkbox kolonu hizası — büyütülmüş '
    'yazı tipi ölçeğinde (1.3x, Android erişilebilirlik "büyük yazı" benzeri)',
    (tester) => expectChecklistEditorAligned(tester, 1.3),
  );

  testWidgets(
    'checklist düzenleyicide TextField/checkbox kolonu hizası — çok büyük '
    'yazı tipi ölçeğinde (1.8x)',
    (tester) => expectChecklistEditorAligned(tester, 1.8),
  );
}
