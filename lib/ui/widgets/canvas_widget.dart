import 'dart:io';
import 'package:shared_preferences/shared_preferences.dart';
import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/foundation.dart' show setEquals;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:perfect_freehand/perfect_freehand.dart';
import 'package:flutter/services.dart';
import '../../providers/note_providers.dart';
import '../../providers/settings_provider.dart';
import '../../utils/turkish_upper_case_formatter.dart';
import '../../providers/canvas_history_provider.dart';
import '../../data/models/inknote_model.dart' as model;
import '../../data/models/checklist_row_sync.dart';
import '../../data/models/ocr_text_block.dart';
import 'package:pdfx/pdfx.dart';

import 'package:flutter/gestures.dart';
import 'image_transform_box.dart';
import 'text_object_transform_box.dart';
import 'block_insert_menu.dart';
import '../../utils/image_manipulation_helper.dart';
import '../../utils/file_storage_helper.dart';
import '../../services/pdf_text_index_service.dart';
import '../../services/ocr_eta_estimator.dart';
import '../../services/link_preview_service.dart';
import '../../utils/text_selection_toolbar_helper.dart';
import '../../utils/duplicate_code_detector.dart';
import 'voice/inline_voice_recorder_panel.dart';
import '../../services/canvas_clipboard_service.dart';
import '../../services/suggestion/turkish_text.dart';
import '../../services/suggestion/shift_successor_service.dart';
import '../../services/suggestion/shift_successor_builder.dart';
import '../../providers/shift_successor_provider.dart';
import '../../utils/shape_recognition.dart' as shape_recognition;
import 'package:file_picker/file_picker.dart' as file_picker;
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:flutter_math_fork/flutter_math.dart';
import '../../services/math_recognition_service.dart';
import '../../utils/math_expression_solver.dart';

class SearchResultItem {
  final bool isPdf;
  final int pageIndex; // 0-based
  final Rect bounds; // Canvas coordinates (paperWidth x 1131.0 per page)
  final String text;
  final String? textId;

  SearchResultItem({
    required this.isPdf,
    required this.pageIndex,
    required this.bounds,
    required this.text,
    this.textId,
  });
}

/// Sayfa OCR indekslenirken sağ üst köşede gösterilen yüzdelik ilerleme
/// rozeti. `total == 0` iken (sayfa sayısı henüz bilinmiyor/extraction
/// aşaması) belirsiz (indeterminate) döner.
class _OcrProgressBadge extends StatelessWidget {
  final int done;
  final int total;
  final Duration? remaining;

  const _OcrProgressBadge({
    required this.done,
    required this.total,
    this.remaining,
  });

  @override
  Widget build(BuildContext context) {
    final double? progress = total > 0 ? done / total : null;
    final int percent = total > 0
        ? ((done / total) * 100).clamp(0, 100).round()
        : 0;
    final theme = Theme.of(context);
    final String label = total > 0
        ? 'OCR yapılıyor  %$percent'
        : 'OCR yapılıyor...';
    final String? etaLabel = remaining != null
        ? 'Kalan süre: ${OcrEtaEstimator.format(remaining!)}'
        : null;
    return Material(
      elevation: 4,
      borderRadius: BorderRadius.circular(24),
      color: theme.colorScheme.surfaceContainerHighest,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: 22,
              height: 22,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  CircularProgressIndicator(
                    value: progress,
                    strokeWidth: 2.5,
                    color: theme.colorScheme.primary,
                  ),
                  if (total > 0)
                    Text(
                      '$percent',
                      style: TextStyle(
                        fontSize: 7,
                        fontWeight: FontWeight.bold,
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  label,
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                if (etaLabel != null)
                  Text(
                    etaLabel,
                    style: TextStyle(
                      fontSize: 10,
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// PDF sayfaları için canvas'ta kullanılan sabit sayfa boyutu.
/// PdfTextIndexService'ten dönen bloklar bu hedef uzaya ölçeklenir.
const double _kPdfCanvasPageWidth = 800.0;
const double _kPdfCanvasPageHeight = 1131.0;

/// Yeni metin kutusu veya checklist bloğu için satır ızgarası: Y bu aralığa
/// snap edilir, X her zaman [_kPageContentLeft]'e sabitlenir (bkz.
/// _snapToLineStart, _createNewText, _createNewChecklist). Her iki blok türü
/// de artık sabit konumlu/tam genişlikli — kullanıcı tarafından sürüklenip
/// taşınamaz veya yeniden boyutlandırılamaz.
const double _kLineHeight = 48.0;
const double _kPageContentLeft = 24.0;

/// "/" blok menüsünden eklenen Ayırıcı (Divider) bloğunun sabit yüksekliği —
/// metin/checklist gibi yalnızca [_kPageContentLeft]/[_kTextBoxWidth] genişliğinde,
/// tek satırlık bir yatay çizgidir (bkz. DividerData, _measureDividerBounds).
const double _kDividerHeight = 32.0;

/// "/" blok menüsünden eklenen Tablo satır yüksekliği (sabit, tek satır —
/// bkz. TableData: hücreler sarmalanmaz) ve satırların altındaki "+ Satır/
/// + Sütun" ayak çubuğunun yüksekliği.
const double _kTableRowHeight = 40.0;
const double _kTableFooterHeight = 36.0;

/// "/" blok menüsünden eklenen Yer işareti (Bookmark) kartının sabit
/// yüksekliği — Notion tarzı zengin önizleme (başlık + açıklama + kapak
/// görseli) için Gömülü içerikten (bkz. [_kEmbedCardHeight]) daha yüksek.
const double _kBookmarkCardHeight = 112.0;

/// URL girilirken gösterilen küçük, tek satırlık Yer işareti giriş kutusunun
/// yüksekliği — gerçek kart yalnızca URL girişi onaylandıktan sonra oluşur.
const double _kBookmarkEditorHeight = 56.0;

/// "/" blok menüsünden eklenen Gömülü içerik kartının sabit yüksekliği (bkz.
/// EmbedData — tek satırlık URL + "Aç" eylemi, Bookmark'tan bağımsız).
const double _kEmbedCardHeight = 56.0;

/// "/" blok menüsünden eklenen Dosya eki kartının sabit yüksekliği (bkz.
/// FileAttachmentData).
const double _kFileAttachmentHeight = 56.0;

/// Sabit tipografi: Calibri 12pt. Windows'ta gerçek sistem fontu
/// kullanılabilir; Android'de bu font yok ve Skia'nın belirsiz yedek fontu
/// yerine, ölçü/satır-yüksekliği bakımından Calibri'ye eşdeğer, paketlenmiş
/// açık kaynaklı "Carlito" fontu kullanılır (bkz. pubspec.yaml).
final String kNoteFontFamily = Platform.isAndroid ? 'Carlito' : 'Calibri';

/// Checklist bloğunun düzen sabitleri — hem yerleşim/çakışma ölçümünde
/// (`_measureChecklistBounds`) hem gerçek widget'ta (`_ChecklistBlockOverlay`)
/// aynı değerler kullanılır ki ölçülen alan gerçek render ile örtüşsün.
const double _kChecklistHeaderHeight =
    0.0; // Header kaldırıldı - inline tasarım
const double _kChecklistRowHeight =
    56.0; // Standart metin aracı font boyutuna göre büyütüldü (bkz. _getVisualFontSize)
// Samsung Notes tarzı: listenin sonunda görünür bir "ekle" butonu yok, bunun
// yerine normal bir satırla aynı yükseklikte boş/dokunulabilir bir alan var.
const double _kChecklistFooterHeight = _kChecklistRowHeight;
const double _kChecklistVerticalPadding = 0.0;
const double _kChecklistDefaultWidth = 780.0; // Neredeyse tam sayfa genişliği

/// Metin kutusu sabit genişliği — checklist bloğuyla aynı "inline, tam
/// genişlik" tasarımı (bkz. yukarıdaki not): her metin kutusu her zaman
/// [_kPageContentLeft]'te başlar ve bu genişliktedir, kullanıcı tarafından
/// yeniden boyutlandırılamaz.
///
/// [_kChecklistDefaultWidth]'ten (780) KASITLI olarak daha dar: sayfanın sağ
/// kenarına ([_kPdfCanvasPageWidth]=800) kadar dolduran bir metin kutusunda,
/// Android'de sağdaki sistem kaydırma çubuğu/kenar jesti ile metin seçimi
/// çakışıyor, kullanıcı kelime seçmeye çalışırken istemsizce scrollbar'a
/// dokunuyordu. 36'lık boşluk, checklist'in sağdaki sil düğmesi sütunuyla
/// ([_kChecklistDeleteWidth]) aynı genişlikte — sayfada tutarlı bir sağ kenar
/// boşluğu oluşturur.
const double _kTextBoxWidth =
    _kPdfCanvasPageWidth - _kPageContentLeft - _kChecklistDeleteWidth;

/// Checklist bloğu sütunları: checkbox | metin (satır kırılabilir) | sil.
/// Görüntü, düzenleyici ve ölçüm bu değerleri birlikte kullanır; blok tam sayfa
/// genişliğindedir.
const double _kChecklistBlockWidth = _kPdfCanvasPageWidth;
const double _kChecklistCheckboxWidth = 44.0;
const double _kChecklistDeleteWidth = 36.0;
const double _kChecklistTextWidth =
    _kChecklistBlockWidth - _kChecklistCheckboxWidth - _kChecklistDeleteWidth;

/// Tuval metninin (checklist satırları VE metin kutuları) satır kırma
/// noktası, cihazın sistem yazı tipi ölçeğinden (Android erişilebilirlik
/// "yazı boyutu" / Windows ekran ölçeklemesi) TAMAMEN bağımsız olmalı: aksi
/// hâlde gerçek düzenleyici TextField (ambient MediaQuery textScaler'ı miras
/// alır) farklı bir noktada satır kırar, offline ölçüm TextPainter'ı ise
/// varsayılan ölçekte hesaplayıp hem checkbox/sil kolonlarını yanlış satıra
/// hizalar (bkz. _checklistWrappedLineCount) hem de imleç-takip/klavye kaçırma
/// mantığının (_adjustForKeyboard) kullandığı imleç konumunu yanlış hesaplar.
/// Düzenleyici, görüntü Text'i ve ölçüm TextPainter'ı HER ZAMAN bu sabiti
/// kullanır — tuval zaten kendi yakınlaştırmasını yönetiyor, OS yazı tipi
/// ölçeğine ayrıca uymasına gerek yok.
const TextScaler _kCanvasTextScaler = TextScaler.noScaling;

/// Backspace/Delete'i bu süre kadar basılı tutmak sayfadaki TÜM metin
/// kutularını siler (bkz. [_CanvasWidgetState._deleteAllHoldTimer]).
const Duration _kDeleteAllHoldDuration = Duration(milliseconds: 600);

// Text editor metrics are intentionally shared by measurement, rendering and
// editing. Keeping these values in one place prevents the classic second-line
// clipping caused by TextPainter/TextField using different line metrics.
const double _kTextHorizontalPadding = 4.0;
const double _kTextVerticalPadding = 8.0;

/// VARDİYA RAPORU'nda mükerrer bakım kodlarını (NRC/A330/A320/EO) işaretlemek
/// için kullanılan sabit renk — kullanıcı isteğiyle kırmızı (bkz.
/// DuplicateCodeDetector). Kullanıcının elle seçtiği metin renginin ÜZERİNE
/// geçer; bu geçersiz kılma yalnızca GÖRÜNTÜLEME anındadır, nota kalıcı
/// olarak yazılmaz (bkz. _buildColoredTextSpans/_buildDuplicateHighlightedSpans/
/// _HighlightingTextEditingController).
const Color _kDuplicateCodeColor = Colors.redAccent;

/// Mükerrer bakım kodlarını (bkz. [_kDuplicateCodeColor]) yalnızca
/// GÖRÜNTÜLEME sırasında (düzenlenmeyen kutularda) değil, kullanıcı YAZARKEN
/// de canlı olarak kırmızı gösterebilmek için kullanılan denetleyici.
///
/// Normal bir `TextField.style` tek bir renk uygular; `EditableText`in metni
/// nasıl çizdiğini özelleştirmenin tek yolu denetleyicinin `buildTextSpan`
/// metodunu geçersiz kılmaktır (bkz. "Renk" özelliğinin aynı kısıtı — o da
/// yalnızca düzenleme bitince görünür; burada canlı önizleme istendiği için
/// bu yöntem seçildi). [duplicateCodes], not değiştikçe
/// `CanvasWidget._refreshDuplicateHighlighting` tarafından güncellenir.
class _HighlightingTextEditingController extends TextEditingController {
  Set<String> _duplicateCodes = const <String>{};

  /// [codes] öncekiyle aynıysa hiçbir şey yapmaz (gereksiz yeniden çizimi
  /// önler); farklıysa denetleyiciyi dinleyen `EditableText`i yeniden çizer.
  void setDuplicateCodes(Set<String> codes) {
    if (setEquals(_duplicateCodes, codes)) return;
    _duplicateCodes = codes;
    notifyListeners();
  }

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    final text = this.text;
    final ranges = DuplicateCodeDetector.matchRangesIn(text, _duplicateCodes);
    if (ranges.isEmpty) {
      return super.buildTextSpan(
        context: context,
        style: style,
        withComposing: withComposing,
      );
    }
    final spans = <TextSpan>[];
    var cursor = 0;
    for (final r in ranges) {
      if (r.start > cursor) {
        spans.add(TextSpan(text: text.substring(cursor, r.start)));
      }
      spans.add(
        TextSpan(
          text: text.substring(r.start, r.end),
          style: const TextStyle(color: _kDuplicateCodeColor),
        ),
      );
      cursor = r.end;
    }
    if (cursor < text.length) {
      spans.add(TextSpan(text: text.substring(cursor)));
    }
    return TextSpan(style: style, children: spans);
  }
}

/// Kelime önerisi çubuğunun içeriği: hangi düzenleyici ([controller]), hangi
/// yarım kelime ([prefix]) ve hangi öneriler ([words]) gösterilecek.
class _WordSuggestions {
  const _WordSuggestions({
    required this.controller,
    required this.prefix,
    required this.words,
    this.isNextWord = false,
    this.highlightedIndex = 0,
  });

  final TextEditingController controller;
  final WordPrefix prefix;
  final List<String> words;

  /// true ise bu, yarım bir kelimeyi tamamlayan öneri değil, SHIFT_REPORT_
  /// AUTOCOMPLETE_ENABLED kapsamında tamamlanmış bir token'dan SONRAKİ
  /// kelime önerisidir (bkz. _suggestNextWordState). Yalnızca bu moddayken
  /// klavye ile gezinme/kabul (ArrowUp/Down, Tab/Enter, Esc) etkindir.
  final bool isNextWord;
  final int highlightedIndex;

  _WordSuggestions copyWith({int? highlightedIndex}) => _WordSuggestions(
    controller: controller,
    prefix: prefix,
    words: words,
    isNextWord: isNextWord,
    highlightedIndex: highlightedIndex ?? this.highlightedIndex,
  );
}

const double _kTextLineHeightMultiplier = 1.20;

/// Kelime önerisi çubuğunun yüksekliği (bkz. _buildWordSuggestionBar'daki
/// SizedBox). _adjustForKeyboard bu değeri, çubuk gösterilirken imlecin
/// satırını klavyenin ÜSTÜNDE değil çubuğun da ÜSTÜNDE tutmak için kullanır
/// — aksi hâlde imleç/metin kutusu alt kenara yakınken çubuk üst üste biner.
const double _kWordSuggestionBarHeight = 52.0;

/// "/" blok ekleme menüsünün açık olduğu süre boyunca tutulan durum (bkz.
/// CanvasWidget._onSlashMenuChanged / _buildSlashMenuOverlay) — kelime
/// önerisi çubuğuyla aynı "ValueNotifier + ValueListenableBuilder" deseni
/// (bkz. _WordSuggestions), OverlayEntry/CompositedTransformFollower değil.
class _SlashMenuState {
  const _SlashMenuState({
    required this.textId,
    required this.lineStart,
    required this.filter,
    required this.highlightedIndex,
  });

  /// Menünün açıldığı TextData'nın id'si — düzenleme başka bir kutuya
  /// atlarsa (ör. Backspace ile önceki kutuya geçiş) menü kapatılır.
  final String textId;

  /// Geçerli satırın metin içindeki başlangıç ofseti (imlecin solundaki en
  /// yakın '\n'den hemen sonrası, yoksa 0) — seçim yapıldığında "/filtre"
  /// aralığını bu ofsetten imlece kadar silmek için kullanılır.
  final int lineStart;
  final String filter;
  final int highlightedIndex;

  _SlashMenuState copyWith({String? filter, int? highlightedIndex}) =>
      _SlashMenuState(
        textId: textId,
        lineStart: lineStart,
        filter: filter ?? this.filter,
        highlightedIndex: highlightedIndex ?? this.highlightedIndex,
      );
}

class CanvasWidget extends ConsumerStatefulWidget {
  final bool isMinimal;
  final Color? overrideBackgroundColor;
  final void Function(model.ImageData? image)? onImageSelected;
  final void Function(String action, model.ImageData image)? onImageAction;

  /// Testlerde masaüstünde de mobil köşe düğmelerini göstermek için.
  @visibleForTesting
  static bool? debugForceMobileControls;

  /// Testlerde masaüstünde de Android yatay sayfa kaydırma geçişini
  /// etkinleştirmek için.
  @visibleForTesting
  static bool? debugForceAndroidPageSwipe;

  const CanvasWidget({
    super.key,
    this.isMinimal = false,
    this.overrideBackgroundColor,
    this.onImageSelected,
    this.onImageAction,
  });

  @override
  ConsumerState<CanvasWidget> createState() => _CanvasWidgetState();
}

class _CanvasWidgetState extends ConsumerState<CanvasWidget>
    with WidgetsBindingObserver, SingleTickerProviderStateMixin {
  model.Stroke? _currentStroke;
  final GlobalKey _canvasKey = GlobalKey();

  bool _isDrawing = false;
  final Set<int> _activeTouchPointers = <int>{};
  bool _multiTouchGesture = false;
  bool _isStylusActive = false;

  /// VARDİYA RAPORU modu düğmesi yalnızca mobilde gösterilir.
  bool get _isMobilePlatform =>
      CanvasWidget.debugForceMobileControls ??
      (Platform.isAndroid || Platform.isIOS);

  bool get _isAndroidPageSwipeEnabled =>
      CanvasWidget.debugForceAndroidPageSwipe ?? Platform.isAndroid;

  // --- Android yatay sayfa kaydırma (sola kaydır → sıradaki sayfa, sağa → önceki sayfa) ---
  static const double _kAndroidPageSwipeLockDistance = 20.0;
  static const double _kAndroidPageSwipeTriggerDistance = 48.0;
  static const double _kAndroidPageSwipeHorizontalRatio = 1.4;
  final Set<int> _pageSwipeTouchPointers = <int>{};
  int? _pageSwipePointer;
  Offset? _pageSwipeStartPos;
  double? _pageSwipeStartTx;
  double? _pageSwipeStartTy;
  bool _isHorizontalPageSwiping = false;

  // --- Windows dokunmatik (parmak) kaydırma fiziği ---
  // InteractiveViewer'ın varsayılan sürtünme katsayısı (_kDrag = 0.0000135,
  // Flutter framework sabiti) parmak kaldırıldığında kaydırmayı çok hızlı
  // durdurur; atalet (momentum) hissedilmez. Bu, SADECE Windows'ta ve
  // SADECE tek parmak dokunmatik kaydırmada devreye giren, flick hızına
  // göre dinamik ölçeklenen daha düşük bir katsayı ile telafi edilir.
  // Fare tekerleği (ayrı bir onPointerSignal yolu kullanır), kalem/S-Pen
  // çizimi ve iki parmaklı pinch/zoom bundan etkilenmez; diğer platformlarda
  // _isWindowsTouchPan hiçbir zaman true olmadığından davranış değişmez.
  static const double _kDefaultPanFriction =
      0.0000135; // InteractiveViewer._kDrag
  static const double _kWindowsTouchMinFriction = 0.0016;
  static const double _kWindowsTouchMaxFriction = 0.022;
  static const double _kWindowsTouchRefVelocity =
      3000.0; // px/s "hızlı flick" referansı
  VelocityTracker? _winTouchVelocityTracker;
  bool _isWindowsTouchPan = false;
  double _winTouchFriction = _kDefaultPanFriction;

  String _pullStatus = "none";
  double _viewportHeight = 1000.0;
  double _viewportWidth = 800.0;
  double _zoomViewportWidth = 0.0;

  // Toolbar State
  bool _isTextMode = false;
  bool _isTextBold = false;
  bool _isTextItalic = false;
  // Yeni metin kutusu için başlık ön seçimi (bkz. _kHeadingFontSizePresets ve
  // toolbar'daki "Başlık" düğmesi) — model birimi, _getVisualFontSize ile
  // ekrana ölçeklenir. Varsayılan "Normal" (eski sabit 12.0 davranışıyla aynı).
  double _textFontSize = 12.0;
  // Checklist aracı da metin aracıyla aynı şekilde çalışır: aktifken sayfada
  // dokunulan satıra yeni bir checklist bloğu açar (bkz. _isTextMode ile
  // aynı desen, pointerDown handler'daki kullanım).
  bool _isChecklistMode = false;

  // PDF metin seçim modu: aktifken sayfa üzerindeki satırlar (PdfTextIndexService'ten
  // gelen, zaten arama için kullanılan satır bazlı index) dokunma/sürükleme ile
  // seçilip panoya kopyalanabilir. Sayfalar hâlâ rasterize JPEG olarak çizildiği
  // için gerçek bir metin katmanı yok — bu, aynı index üzerine kurulu bir seçim
  // arayüzü.
  bool _isPdfTextSelectMode = false;
  bool _pdfSelectIndexLoading = false;
  List<OcrTextBlock> _pdfSelectBlocks = [];
  int? _pdfSelectAnchorIndex;
  Set<int> _selectedPdfLineIndices = {};

  // Blok-düzeyinde çoklu seçim ("Tümünü Seç"): metin kutuları ve checklist
  // blokları, tek tek düzenleme yerine toplu taşıma/silme için seçilebilir.
  // Boş olmayan bir küme = seçim modu aktif.
  final Set<String> _selectedTextIds = {};
  final Set<String> _selectedChecklistIds = {};
  bool get _isBulkSelecting =>
      _selectedTextIds.isNotEmpty || _selectedChecklistIds.isNotEmpty;
  // Ctrl+C/Ctrl+X ile kopyalanan blokların (bu oturum içi) tutulduğu arabellek
  // — Ctrl+V bundan yapıştırır (bkz. _copySelectedBlocks/_cutSelectedBlocks/
  // _pasteBlockClipboard). Sistem panosu sadece düz metin/HTML tutar; bu
  // yapıdaki objeleri geri kurtaramaz, bu yüzden ayrı bir bellek-içi kopya
  // gerekir.
  List<model.TextData> _blockClipboardTexts = [];
  List<model.ChecklistData> _blockClipboardChecklists = [];

  // Okuma modu (bkz. canvasReadOnlyProvider, build()'da senkronize edilir):
  // true ise hiçbir blok düzenlemeye/çizime girmez, sadece pan/zoom çalışır.
  bool _isReadOnly = false;
  String? _activeEditingTextId;
  // Az önce oluşturulan, henüz ilk kez içerik girilmemiş metin kutusunun id'si.
  // İlk commit'te normal "edit" action'ı push ETMEMEK, boş bırakılıp vazgeçilirse
  // ise create action'ını history'den iptal etmek için kullanılır.
  String? _newlyCreatedTextId;
  final _HighlightingTextEditingController _textController =
      _HighlightingTextEditingController();
  final FocusNode _textFocusNode = FocusNode();

  // Checklist State — metin kutusuyla aynı "taze oluşturma / ekran-uzayında
  // düzenleme" desenini paylaşır (bkz. yukarıdaki _newlyCreatedTextId notu).
  // Düzenlenen blok. Bir checklist bloğu tek bir çok satırlı metin kutusu gibi
  // düzenlenir: metin satır satır `rows` ile eşleşir (bkz.
  // _syncChecklistRowsFromText). Satır başında Backspace bir önceki satıra
  // birleştirir, Enter yeni satır açar.
  String? _activeEditingChecklistId;
  // Blok düzenleme oturumu başlarken alınan satır görüntüsü: oturum sonunda
  // tek bir geri alma kaydı oluşturmak için kullanılır (bkz. _commitChecklistSession).
  List<model.ChecklistRow>? _checklistSessionBefore;
  // Bu oturumda taze oluşturulan (henüz içerik girilmemiş) blok. Hiç içerik
  // girilmeden vazgeçilirse blok ve oluşturma geri alma kaydı iptal edilir.
  String? _newlyCreatedChecklistId;
  int _rowIdSeq = 0;
  // Söküm sırasında kaydetmek için (bkz. dispose): build'de tutulan son not ve
  // initState'te alınan notifier.
  late final NotesNotifier _notesNotifier;
  model.InknoteModel? _latestNote;
  final _HighlightingTextEditingController _checklistRowController =
      _HighlightingTextEditingController();
  final FocusNode _checklistRowFocusNode = FocusNode();
  // Kelime önerisi çubuğunun durumu (bkz. _refreshWordSuggestions).
  final ValueNotifier<_WordSuggestions?> _wordSuggestions = ValueNotifier(null);
  // "Sonraki kelime" önerisi (SHIFT_REPORT_AUTOCOMPLETE_ENABLED) gösterilirken
  // true: ok tuşu/Tab/Enter/Escape'i yakalamak için global bir HardwareKeyboard
  // dinleyicisi kayıtlıdır (bkz. _handleNextWordKeyEvent, _slashMenuKeyHandlerRegistered
  // ile aynı desen). Yarım kelime tamamlama (_suggestWords) bundan etkilenmez.
  bool _nextWordKeyHandlerRegistered = false;
  // "/" blok ekleme menüsünün durumu (bkz. _onSlashMenuChanged). null = kapalı.
  final ValueNotifier<_SlashMenuState?> _slashMenuState = ValueNotifier(null);
  // Menü açıkken true: ok tuşu/Enter/Escape'i TextField'a ulaşmadan önce
  // yakalamak için global bir HardwareKeyboard dinleyicisi kayıtlıdır (bkz.
  // _handleSlashMenuKeyEvent) — yalnızca bir kez eklenip kaldırılsın diye.
  bool _slashMenuKeyHandlerRegistered = false;
  final GlobalKey _slashMenuKey = GlobalKey();
  Offset? _checklistDragStart;
  // Madde 11: Checklist butonuna hızlı/çoklu basışı engelleme.
  // true iken _createNewChecklist erken döner → single-action garantisi.
  bool _isChecklistCreating = false;

  // "/" blok menüsünden eklenen Katlanır liste (bkz. ToggleData) — metin/
  // checklist'in "tek seferde bir şey düzenlenir" kuralını izler ama KENDİ
  // ayrı controller/focus çiftini kullanır (_textController'ı PAYLAŞMAZ):
  // bu, metin düzenleme/slash-menü/kelime-önerisi mantığına (hepsi
  // _activeEditingTextId'ye bağlı) hiç dokunmadan tamamen izole, düşük
  // riskli bir ekleme olmasını sağlar.
  String? _activeEditingToggleId;
  String? _newlyCreatedToggleId;
  final TextEditingController _toggleTitleController = TextEditingController();
  final FocusNode _toggleTitleFocusNode = FocusNode();
  final TextEditingController _toggleBodyController = TextEditingController();
  final FocusNode _toggleBodyFocusNode = FocusNode();

  // "/" blok menüsünden eklenen Tablo (bkz. TableData) — aynı izolasyon
  // ilkesi (bkz. Toggle yorumu yukarıda): kendi tek hücrelik controller/focus
  // çifti, hiçbir zaman birden fazla hücre aynı anda düzenlenmez.
  String? _activeEditingTableId;
  int? _activeEditingTableRow;
  int? _activeEditingTableCol;
  String? _newlyCreatedTableId;
  final TextEditingController _tableCellController = TextEditingController();
  final FocusNode _tableCellFocusNode = FocusNode();

  // "/" blok menüsünden eklenen Kod bloğu (bkz. CodeBlockData) — Toggle'ın
  // tek alanlı (başlıksız) sürümü: tek bir "code" metni, aynı izolasyon ilkesi.
  String? _activeEditingCodeBlockId;
  String? _newlyCreatedCodeBlockId;
  final TextEditingController _codeBlockController = TextEditingController();
  final FocusNode _codeBlockFocusNode = FocusNode();

  // "/" blok menüsünden eklenen Yer işareti (bkz. BookmarkData) — tek alan
  // (url), aynı izolasyon ilkesi.
  String? _activeEditingBookmarkId;
  String? _newlyCreatedBookmarkId;
  final TextEditingController _bookmarkUrlController = TextEditingController();
  final FocusNode _bookmarkUrlFocusNode = FocusNode();
  // URL onaylandıktan sonra og:title/description/image arka planda çekilirken
  // ilgili bookmark id'si burada tutulur (bkz. _fetchBookmarkMetadata) — kart
  // bu süre boyunca küçük bir yükleniyor göstergesi gösterir.
  final Set<String> _bookmarkMetadataLoading = {};

  // "/" blok menüsünden eklenen Gömülü içerik (bkz. EmbedData) — v1'de
  // Bookmark ile aynı şekle sahip, bilinçli olarak AYRI liste/durum tutulur
  // (bkz. EmbedData sınıf yorumu).
  String? _activeEditingEmbedId;
  String? _newlyCreatedEmbedId;
  final TextEditingController _embedUrlController = TextEditingController();
  final FocusNode _embedUrlFocusNode = FocusNode();

  bool _isEraserMode = false;
  bool _isHighlighterMode = false;
  bool _isBarrelEraserActive = false; // Tracks if barrel button is held
  bool _isSecondBtnHighlighter =
      false; // Tracks second pen button for highlighter

  // El Yazısı (madde 5): Metin aracı kapalıyken ve silgi/fosforlu seçili
  // değilken kalem (serbest çizim) örtük olarak aktiftir. Araçlar birbirini
  // dışlar: Metin ON => bu false; bu ON => Metin OFF.
  bool get _isPenMode =>
      !_isTextMode &&
      !_isEraserMode &&
      !_isHighlighterMode &&
      !_isChecklistMode;

  // Ses kaydı paneli (madde 4): ayrı bir pencere/popup yerine toolbar'ın
  // hemen altında açılan kompakt bir şerit.
  bool _showRecorderPanel = false;

  String _debugPenState = "Waiting for pen..."; // For debugging Lenovo Pen

  double _strokeSize = 3.5; // Orta boy kalem — kullanıcı tercihi
  double _eraserSize = 20.0;
  Color _selectedColor = Colors.black;

  // Highlighter settings
  static const Color _highlighterColor = Color(
    0x66FFF200,
  ); // Translucent yellow; preserves PDF text
  static const double _highlighterSize = 18.0;

  // Colors available in the toolbar
  final List<Color> _colors = [Colors.black, Colors.green, Colors.red];

  static const _penChannel = MethodChannel('inkflow/pen_barrel');

  String? _currentPdfPath;
  List<Uint8List?> _pdfPages = [];
  List<int> _pdfRenderedWidths = [];
  final Set<int> _loadedPdfPages = <int>{};
  bool _hasPdf = false;
  int _pdfPageCount = 1;
  PdfDocument? _pdfDocument;
  final Set<int> _loadingPages = {};
  Timer? _scrollDebounceTimer;
  int _pdfGeneration = 0;
  int _pdfActivePage = 0;

  // Drawing performance: pointer hareketlerinde widget ağacını yeniden build
  // etmeden sadece CustomPainter'ı invalidate eder.
  final ValueNotifier<int> _strokeRepaintTick = ValueNotifier<int>(0);
  final ValueNotifier<int> _viewportRepaintTick = ValueNotifier<int>(0);
  late final Listenable _drawingRepaint = Listenable.merge([
    _strokeRepaintTick,
    _viewportRepaintTick,
  ]);

  // Finalize edilmiş çizimler sayfa bazında Picture olarak tutulur.
  // Böylece her pointer event'te perfect_freehand bütün eski stroke'ları
  // tekrar hesaplamak zorunda kalmaz.
  final Map<int, ui.Picture> _pageStrokePictures = {};
  final Map<int, List<model.Stroke>> _strokesByPage = {};
  List<model.Stroke>? _cachedStrokeSource;
  int _cachedStrokeCount = -1;
  Color? _cachedDrawingBackgroundColor;
  bool? _cachedDrawingHasPdf;

  String? _currentImagePath;
  bool _hasImage = false;

  String? _selectedImageId;
  bool _isManipulatingImage = false;
  ImageHitTarget? _imageDragTarget;
  String? _imageDragId;
  Offset? _imageDragLast;
  ({double x, double y, double width, double height, double rotation})?
  _imageDragStartSnapshot;
  String? _selectedMathBlockId;
  bool _isManipulatingMathBlock = false;
  String? _mathDragId;
  bool _mathDragResize = false;
  Offset? _mathDragLast;
  Offset? _mathDownPos;
  Timer? _mathLongPressTimer;
  ({double x, double y, double width, double height})? _mathDragStartSnapshot;
  Offset? _lastPointerPos; // LongPress paste için

  // Metin kutusu seçimi — sabit konumlu/tam genişlikli bloklar artık
  // sürüklenip taşınamaz veya yeniden boyutlandırılamaz (bkz. _kTextBoxWidth);
  // tek etkileşim dokunmadır: "seçili" (ilk dokunuş) ile "düzenleniyor"
  // (_activeEditingTextId, ikinci dokunuş, klavye açık) birbirini dışlar.
  String? _selectedTextObjectId;
  // Backspace/Delete basılı tutma algısı: tuş bırakılmadan [_kDeleteAllHoldDuration]
  // geçerse sayfadaki TÜM metin kutuları silinir (bkz. _buildKeyboardShortcuts
  // civarındaki Focus.onKeyEvent); erken bırakılırsa normal (tek seçili nesne)
  // silme davranışı korunur.
  Timer? _deleteAllHoldTimer;
  bool _deleteAllHoldTriggered = false;
  bool _isManipulatingTextObject = false;
  bool _textPressActive = false;
  String? _textDragId;
  Offset? _textDragLast;
  // Dokunuşun başladığı nokta ve o an nesne zaten seçili miydi — pointerUp'ta
  // küçük hareketli bir "dokunuş"u (eşik üstü bir kaymadan, ör. yanlışlıkla
  // kaydırma) ayırt etmek (ve dokunuşsa: zaten seçiliyse düzenlemeye geçmek,
  // değilse sadece seçmek) için kullanılır (madde 5).
  Offset? _textDragDownPos;
  bool? _textDragWasPreSelected;
  // Dokunuşun cinsi: parmak/kalem tek dokunuşla doğrudan düzenlemeye geçer,
  // mouse ise (masaüstü klavye+Delete akışını korumak için) eski "önce seç,
  // tekrar tıkla -> düzenle" davranışını sürdürür (bkz. _handleTextObjectPointerUp).
  PointerDeviceKind? _textDragKind;

  // In-place kırpma modu
  String? _cropImageId;
  Rect? _inPlaceCropRect;
  Alignment? _activeCropHandle; // Sürüklenen köşe tutamacı
  Offset? _cropDragLastCanvas; // Son pointer konumu (canvas koordinat)

  final TransformationController _transformationController =
      TransformationController();
  bool _isZoomInitialized = false;
  // Klavye aktif metin/checklist alanını kapatınca geçici olarak yukarı
  // kaydırılan transform'un eski hâli (madde 7) — klavye kapanınca geri
  // uygulanır. null = şu anda kaydırma yapılmamış.
  Matrix4? _preKeyboardShiftTransform;
  // _adjustForKeyboard'ın imleç-takip kaydırmasını ANINDA sıçratmak yerine
  // yumuşak bir tween ile uygular (bkz. _animateCanvasShiftTo) — aksi hâlde
  // her tuş vuruşunda tuval göz kırpar gibi zıplardı. Kaydırma her zaman SAF
  // bir Y-ötelemesi olduğundan (yalnızca entry(1,3) değişir), tüm Matrix4'ü
  // değil sadece bu tek bileşeni tween ediyoruz — Matrix4Tween'in
  // rotasyon/ölçek ayrıştırmasına hiç ihtiyaç yok ve daha öngörülebilir.
  late final AnimationController _keyboardShiftAnimController;
  Animation<double>? _keyboardShiftAnim;
  Matrix4? _keyboardShiftBaseMatrix;

  bool _isSearchMode = false;
  String _searchQuery = '';
  List<SearchResultItem> _searchResults = [];
  int _currentSearchIndex = -1;
  // "Aranıyor..." (cache üzerinde filtreleme) ile "OCR yapılıyor..." (index
  // henüz kurulmamışsa tek seferlik çıkarım) ayrı aşamalardır.
  bool _isSearching = false;
  bool _isIndexingOcr = false;
  String _searchPhase = '';
  int _searchGeneration = 0;
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocusNode = FocusNode();
  Timer? _searchDebounce;

  // Dosya açılır açılmaz arka planda başlatılan OCR indeksleme: yüzdelik
  // ilerleme rozeti gösterir ve tamamlanana kadar arama düğmesini kilitler.
  bool _ocrIndexing = false;
  int _ocrDone = 0;
  int _ocrTotal = 0;
  String? _ocrIndexingPath;
  final OcrEtaEstimator _ocrEta = OcrEtaEstimator();
  Duration? _ocrRemaining;

  @override
  void initState() {
    super.initState();
    _notesNotifier = ref.read(notesProvider.notifier);
    _penChannel.setMethodCallHandler(_handlePenChannel);
    _transformationController.addListener(_onScrollChanged);
    _textController.addListener(_onTextSuggestionChanged);
    _textController.addListener(_onSlashMenuChanged);
    _checklistRowController.addListener(_onChecklistSuggestionChanged);
    WidgetsBinding.instance.addObserver(this);
    _keyboardShiftAnimController =
        AnimationController(
          vsync: this,
          duration: const Duration(milliseconds: 180),
        )..addListener(() {
          final ty = _keyboardShiftAnim?.value;
          final base = _keyboardShiftBaseMatrix;
          if (ty == null || base == null) return;
          final m = base.clone();
          m.setEntry(1, 3, ty);
          _transformationController.value = m;
        });
  }

  String _normalizePdfSearchText(String value) {
    return value
        .replaceAll(RegExp(r'[\u200B\u200C\u200D\uFEFF]'), '')
        .replaceAll(RegExp(r'\s+'), ' ')
        .toLowerCase()
        // Dart's Unicode lowercasing turns Turkish İ into "i + combining dot".
        // Removing the combining dot makes Turkish/English case-insensitive
        // PDF searches behave consistently.
        .replaceAll('\u0131', 'i')
        .replaceAll('\u0307', '')
        .trim();
  }

  Future<void> _performSearch(
    String query,
    model.InknoteModel activeNote,
  ) async {
    final int myGeneration = ++_searchGeneration;
    if (!mounted) return;
    setState(() {
      _isSearching = true;
      _isIndexingOcr = false;
      _searchPhase = 'searching';
      _searchQuery = query;
      _searchResults.clear();
      _currentSearchIndex = -1;
    });

    try {
      if (query.trim().isEmpty) return;

      final List<SearchResultItem> results = [];
      final normalizedQuery = _normalizePdfSearchText(query);

      // 1. Search in floating texts (zaten canvas uzayında, dönüşüm gerekmez)
      for (var txt in activeNote.texts) {
        if (_normalizePdfSearchText(txt.text).contains(normalizedQuery)) {
          final bounds = Rect.fromLTWH(txt.x, txt.y, 200, txt.fontSize * 1.5);
          final pageIndex = (txt.y / _kPdfCanvasPageHeight).floor();
          results.add(
            SearchResultItem(
              isPdf: false,
              pageIndex: pageIndex,
              bounds: bounds,
              text: txt.text,
              textId: txt.id,
            ),
          );
        }
      }

      // 2. PDF içinde ara. Windows/Android aynı yol:
      //    asla UI isolate'ta Syncfusion findText/extractTextLines çağırma
      //    (OCR'lı PDF'lerde dakikalarca asılı kalabiliyor).
      if (_hasPdf && activeNote.pdfPath != null) {
        final String pdfPath = activeNote.pdfPath!;
        final bool alreadyIndexed = PdfTextIndexService.instance.hasMemoryIndex(
          pdfPath,
        );
        if (!alreadyIndexed && mounted && myGeneration == _searchGeneration) {
          setState(() => _searchPhase = 'extracting');
        }

        final Map<int, Uint8List> pageImages = _snapshotPdfPageImages();

        final blocks = await PdfTextIndexService.instance
            .getOrBuildIndex(
              pdfPath: pdfPath,
              pageCount: _pdfPageCount,
              renderedPageImages: pageImages.isEmpty ? null : pageImages,
              onPhase: (phase) {
                if (!mounted || myGeneration != _searchGeneration) return;
                setState(() {
                  _searchPhase = phase;
                  _isIndexingOcr = phase == 'ocr';
                });
              },
            )
            .timeout(
              const Duration(seconds: 90),
              onTimeout: () {
                throw TimeoutException('Arama zaman aşımına uğradı');
              },
            );

        if (myGeneration != _searchGeneration) return;

        for (final block in blocks) {
          if (_normalizePdfSearchText(block.text).contains(normalizedQuery)) {
            results.add(
              SearchResultItem(
                isPdf: true,
                pageIndex: block.pageIndex,
                bounds: block.toCanvasRect(
                  _kPdfCanvasPageWidth,
                  _kPdfCanvasPageHeight,
                ),
                text: block.text,
              ),
            );
          }
        }
      }

      if (myGeneration != _searchGeneration) return;

      // Sort top-to-bottom
      results.sort((a, b) {
        if (a.pageIndex != b.pageIndex) {
          return a.pageIndex.compareTo(b.pageIndex);
        }
        return a.bounds.top.compareTo(b.bounds.top);
      });

      if (!mounted || myGeneration != _searchGeneration) return;
      setState(() {
        _searchResults = results;
        if (results.isNotEmpty) {
          _currentSearchIndex = 0;
          _jumpToSearchResult(_currentSearchIndex);
        }
      });
    } catch (e) {
      print('Error searching PDF: $e');
      if (mounted && myGeneration == _searchGeneration) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              e is TimeoutException
                  ? 'Arama zaman aşımına uğradı. Lütfen tekrar deneyin.'
                  : 'Arama Hatası: $e',
            ),
          ),
        );
      }
    } finally {
      if (mounted && myGeneration == _searchGeneration) {
        setState(() {
          _isSearching = false;
          _isIndexingOcr = false;
          if (_searchPhase == 'extracting' ||
              _searchPhase == 'ocr' ||
              _searchPhase == 'searching') {
            _searchPhase = '';
          }
        });
      }
    }
  }

  /// PDF açılır açılmaz OCR/metin indeksini arka planda kurar. Aranacak
  /// bir metin katmanı olmayan (taranmış) PDF'lerde bu, sayfa görüntü OCR'ı
  /// tetikler ve ilerleme yüzdesi rozet olarak gösterilir; bitene kadar
  /// arama düğmesi kilitlenir (bkz. [_ocrIndexing]).
  void _startBackgroundIndexing(String pdfPath, int pageCount) {
    if (pageCount <= 0) return;
    if (PdfTextIndexService.instance.hasMemoryIndex(pdfPath)) return;
    if (PdfTextIndexService.instance.isAutoOcrDisabled(pdfPath)) return;
    if (_ocrIndexingPath == pdfPath && _ocrIndexing) return;

    _ocrIndexingPath = pdfPath;
    _ocrEta.start();
    if (mounted) {
      setState(() {
        _ocrIndexing = true;
        _ocrDone = 0;
        _ocrTotal = 0;
        _ocrRemaining = null;
      });
    }

    PdfTextIndexService.instance
        .getOrBuildIndex(
          pdfPath: pdfPath,
          pageCount: pageCount,
          onPhase: (phase) {
            if (!mounted || _ocrIndexingPath != pdfPath) return;
            if (phase == 'ready') {
              setState(() {
                _ocrIndexing = false;
                _ocrRemaining = null;
              });
              _ocrEta.stop();
            }
          },
          onOcrProgress: (page, total) {
            if (!mounted || _ocrIndexingPath != pdfPath) return;
            setState(() {
              _ocrIndexing = true;
              _ocrDone = page;
              _ocrTotal = total;
              _ocrRemaining = _ocrEta.update(page, total);
            });
          },
        )
        .whenComplete(() {
          _ocrEta.stop();
          if (!mounted || _ocrIndexingPath != pdfPath) return;
          setState(() {
            _ocrIndexing = false;
            _ocrRemaining = null;
          });
        });
  }

  Map<int, Uint8List> _snapshotPdfPageImages() {
    final Map<int, Uint8List> map = {};
    for (int i = 0; i < _pdfPages.length; i++) {
      final bytes = _pdfPages[i];
      if (bytes != null && bytes.isNotEmpty) {
        map[i] = Uint8List.fromList(bytes);
      }
    }
    return map;
  }

  /// PDF metin seçim modunu aç/kapat. Diğer tüm araç modlarıyla (kalem,
  /// metin, checklist, fosforlu, silgi) ayrık — açılınca onları kapatır.
  void _togglePdfTextSelectMode(model.InknoteModel activeNote) {
    _commitAnyActiveEdit(activeNote);
    final bool turningOn = !_isPdfTextSelectMode;
    setState(() {
      _isPdfTextSelectMode = turningOn;
      _isTextMode = false;
      _isChecklistMode = false;
      _isEraserMode = false;
      _isHighlighterMode = false;
      _selectedPdfLineIndices = {};
      _pdfSelectAnchorIndex = null;
    });
    if (turningOn) {
      _ensurePdfSelectIndex(activeNote);
    }
  }

  /// Seçim modu için PDF'in satır bazlı metin index'ini yükler (arama için
  /// kullanılan aynı [PdfTextIndexService] önbelleği — zaten taranmışsa
  /// anında döner, değilse extract/OCR'ı tetikler). Okuma sırasına göre
  /// (sayfa, sonra üstten alta) sıralanır ki sürükleyerek seçim birden çok
  /// satırı doğru sırayla kapsasın.
  Future<void> _ensurePdfSelectIndex(model.InknoteModel activeNote) async {
    if (!_hasPdf || activeNote.pdfPath == null) return;
    if (_pdfSelectBlocks.isNotEmpty || _pdfSelectIndexLoading) return;
    final String pdfPath = activeNote.pdfPath!;
    setState(() => _pdfSelectIndexLoading = true);
    try {
      final pageImages = _snapshotPdfPageImages();
      final blocks = await PdfTextIndexService.instance.getOrBuildIndex(
        pdfPath: pdfPath,
        pageCount: _pdfPageCount,
        renderedPageImages: pageImages.isEmpty ? null : pageImages,
      );
      if (!mounted || !_isPdfTextSelectMode || activeNote.pdfPath != pdfPath) {
        return;
      }
      final sorted = List<OcrTextBlock>.from(blocks)
        ..sort((a, b) {
          if (a.pageIndex != b.pageIndex) {
            return a.pageIndex.compareTo(b.pageIndex);
          }
          return a.bounds.top.compareTo(b.bounds.top);
        });
      setState(() => _pdfSelectBlocks = sorted);
      if (sorted.isEmpty) {
        // OCR/extraction hiçbir satır bulamadı — önceden bu durumda hiçbir
        // geri bildirim yoktu, kullanıcıya "düğmeye basıyorum ama hiçbir şey
        // olmuyor" izlenimi veriyordu (ne satır seçilebiliyor ne de neden
        // açıklanıyordu). Boş sonucu servis önbelleğinden de temizle ki bir
        // dahaki denemede (ör. OCR dil paketi kurulduktan sonra) tekrar
        // denensin — aksi hâlde boş sonuç kalıcı olarak önbellekte kalırdı.
        PdfTextIndexService.instance.invalidate(pdfPath);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Bu sayfada seçilebilir metin bulunamadı. OCR taraması '
              'başarısız olmuş olabilir — tekrar denemek için PDF Metnini '
              'Seç düğmesine yeniden basın.',
            ),
            duration: Duration(seconds: 5),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Metin dizini yüklenemedi: $e')));
      }
    } finally {
      if (mounted) setState(() => _pdfSelectIndexLoading = false);
    }
  }

  /// Seçili satırların metnini okuma sırasıyla birleştirip panoya kopyalar.
  Future<void> _copySelectedPdfText() async {
    if (_selectedPdfLineIndices.isEmpty) return;
    final indices = _selectedPdfLineIndices.toList()..sort();
    final text = indices.map((i) => _pdfSelectBlocks[i].text).join('\n');
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('Metin kopyalandı')));
    setState(() {
      _selectedPdfLineIndices = {};
      _pdfSelectAnchorIndex = null;
    });
  }

  void _closeSearch() {
    _searchDebounce?.cancel();
    _searchGeneration++;
    setState(() {
      _isSearchMode = false;
      _isSearching = false;
      _isIndexingOcr = false;
      _searchPhase = '';
      _searchQuery = '';
      _searchResults.clear();
      _currentSearchIndex = -1;
      _searchController.clear();
    });
  }

  void _scheduleSearch(String query, model.InknoteModel activeNote) {
    _searchDebounce?.cancel();
    _searchDebounce = Timer(const Duration(milliseconds: 400), () {
      if (!mounted) return;
      _performSearch(query, activeNote);
    });
  }

  void _jumpToSearchResult(int index) {
    if (index < 0 || index >= _searchResults.length) return;
    final item = _searchResults[index];

    final double scale = _transformationController.value.entry(0, 0);
    final double pageTopY = item.pageIndex * 1131.0;

    // Jump to the bounding box Y + some padding
    final double targetY =
        pageTopY + item.bounds.top - 50.0; // 50px padding above

    final Matrix4 currentMatrix = _transformationController.value;
    final Matrix4 newMatrix = Matrix4.identity()
      ..scale(scale)
      ..translate(
        currentMatrix.entry(0, 3) / scale,
        -targetY,
      ); // Keep X as is, jump Y

    _transformationController.value = newMatrix;
  }

  void _onScrollChanged() {
    // Transformation sadece Compositor'da uygulanıyor olsa da çizim cache'inin
    // hangi sayfaları göstermesi gerektiğini güncellemek için hafif bir repaint
    // tetikliyoruz. Widget ağacı yeniden build edilmez.
    _viewportRepaintTick.value++;

    _scrollDebounceTimer?.cancel();
    _scrollDebounceTimer = Timer(const Duration(milliseconds: 70), () {
      if (!mounted) return;

      final note = ref.read(activeNoteProvider);
      if (note != null) {
        _ensureVisibleStrokePictures(note);
      }
      if (_hasPdf && _pdfDocument != null) {
        _checkAndLoadVisiblePages();
        if (note != null) {
          final Matrix4 m = _transformationController.value;
          final double scale = m.entry(0, 0);
          final double ty = m.entry(1, 3);
          final double currentOffset = -ty;
          final double scaledPageHeight = 1131.0 * scale;
          if (scaledPageHeight > 0) {
            final int currentPage =
                (currentOffset / scaledPageHeight).floor() + 1;
            SharedPreferences.getInstance().then((prefs) {
              prefs.setInt('pdf_page_${note.id}', currentPage);
            });
          }
        }
      }
    });
  }

  void _initPdfController(String pdfPath) {
    _hasPdf = true;
    _pdfGeneration++;
    final int generation = _pdfGeneration;
    final oldDocument = _pdfDocument;
    _pdfDocument = null;
    if (oldDocument != null) {
      unawaited(oldDocument.close());
    }
    _ocrIndexingPath = null;
    _ocrIndexing = false;
    _ocrRemaining = null;
    _ocrEta.reset();

    _loadingPages.clear();
    _pdfPages = [];
    _pdfRenderedWidths = [];
    _loadedPdfPages.clear();
    _pdfActivePage = 0;
    _isPdfTextSelectMode = false;
    _pdfSelectIndexLoading = false;
    _pdfSelectBlocks = [];
    _pdfSelectAnchorIndex = null;
    _selectedPdfLineIndices = {};

    () async {
      try {
        final doc = await PdfDocument.openFile(pdfPath);
        if (!mounted || generation != _pdfGeneration) {
          await doc.close();
          return;
        }

        setState(() {
          _pdfDocument = doc;
          _pdfPageCount = doc.pagesCount;
          _pdfPages = List<Uint8List?>.filled(doc.pagesCount, null);
          _pdfRenderedWidths = List<int>.filled(doc.pagesCount, 0);
          _loadedPdfPages.clear();
        });

        WidgetsBinding.instance.addPostFrameCallback((_) async {
          if (!mounted || generation != _pdfGeneration) return;
          final note = ref.read(activeNoteProvider);
          final width = MediaQuery.of(context).size.width;
          final scale = width / 800.0;

          if (note != null) {
            try {
              final prefs = await SharedPreferences.getInstance();
              final int savedPage = prefs.getInt('pdf_page_${note.id}') ?? 1;
              if (savedPage > 1 && savedPage <= doc.pagesCount) {
                final double initialOffsetY = (savedPage - 1) * 1131.0 * scale;
                final newMatrix = Matrix4.identity()
                  ..scale(scale)
                  ..translate(0.0, -initialOffsetY / scale);
                _transformationController.value = newMatrix;
              } else {
                _transformationController.value = Matrix4.identity()
                  ..scale(scale);
              }
            } catch (e) {
              _transformationController.value = Matrix4.identity()
                ..scale(scale);
            }
          } else {
            _transformationController.value = Matrix4.identity()..scale(scale);
          }

          _checkAndLoadVisiblePages();
          if (note != null) _ensureVisibleStrokePictures(note);
          _startBackgroundIndexing(pdfPath, doc.pagesCount);
        });
      } catch (_) {
        if (!mounted || generation != _pdfGeneration) return;
        setState(() {
          _hasPdf = false;
          _pdfDocument = null;
        });
      }
    }();
  }

  double _currentCanvasScale() {
    final scale = _transformationController.value.entry(0, 0);
    if (!scale.isFinite || scale <= 0) return 1.0;
    return scale;
  }

  ({int first, int last}) _visiblePageRange(int pageCount) {
    if (pageCount <= 0) return (first: 0, last: -1);

    final double scale = _currentCanvasScale();
    final double ty = _transformationController.value.entry(1, 3);
    final double currentOffset = (-ty).clamp(0.0, double.infinity);
    final double pageExtent = 1131.0 * scale;
    if (pageExtent <= 0) return (first: 0, last: 0);

    int first = (currentOffset / pageExtent).floor();
    int last = ((currentOffset + _viewportHeight) / pageExtent).ceil();
    first = math.max(0, math.min(pageCount - 1, first));
    last = math.max(first, math.min(pageCount - 1, last));
    return (first: first, last: last);
  }

  int _targetPdfRenderWidth(int pageIndex) {
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final double scale = _currentCanvasScale();
    final bool isActive = pageIndex == _pdfActivePage;

    // Aktif sayfayı zoom seviyesine göre yükselt; yakın sayfalar daha düşük
    // çözünürlükte kalır. Bu, çok sayfalı PDF'lerde decoded bitmap RAM'ini ciddi
    // şekilde sınırlar.
    final double cappedDpr = math.min(dpr, 1.5);
    final double zoomFactor = isActive
        ? math.min(math.max(scale, 1.0), 2.0)
        : 1.0;
    final int width = (800.0 * cappedDpr * zoomFactor).round();
    return width.clamp(900, 2400);
  }

  void _checkAndLoadVisiblePages() {
    final document = _pdfDocument;
    if (document == null ||
        _pdfPageCount <= 0 ||
        _pdfPages.length != _pdfPageCount) {
      return;
    }

    final range = _visiblePageRange(_pdfPageCount);
    _pdfActivePage = range.first;

    // Sadece aktif + komşu sayfaları canlı tut. Önce aktif sayfayı yükle.
    final int startPage = math.max(0, range.first - 1);
    final int endPage = math.min(_pdfPageCount - 1, range.last + 1);

    final List<int> pagesToLoad = [];
    for (int i = startPage; i <= endPage; i++) {
      final int targetWidth = _targetPdfRenderWidth(i);
      final bool needsInitialLoad = _pdfPages[i] == null;
      final bool activeNeedsUpgrade =
          i == _pdfActivePage && _pdfRenderedWidths[i] < (targetWidth * 0.75);
      if ((needsInitialLoad || activeNeedsUpgrade) &&
          !_loadingPages.contains(i)) {
        pagesToLoad.add(i);
      }
    }

    pagesToLoad.sort(
      (a, b) =>
          (a - _pdfActivePage).abs().compareTo((b - _pdfActivePage).abs()),
    );

    bool changed = false;
    for (int i = 0; i < _pdfPageCount; i++) {
      final bool keep = i >= startPage - 1 && i <= endPage + 1;
      if (!keep && _pdfPages[i] != null) {
        _pdfPages[i] = null;
        _pdfRenderedWidths[i] = 0;
        _loadedPdfPages.remove(i);
        changed = true;
      }
    }

    if (pagesToLoad.isNotEmpty) {
      unawaited(_enqueuePagesToLoad(pagesToLoad, document, _pdfGeneration));
    }

    if (changed && mounted) {
      setState(() {});
    }
  }

  Future<void> _enqueuePagesToLoad(
    List<int> pages,
    PdfDocument document,
    int generation,
  ) async {
    for (final i in pages) {
      _loadingPages.add(i);
    }

    for (final i in pages) {
      try {
        if (!mounted ||
            generation != _pdfGeneration ||
            !identical(_pdfDocument, document)) {
          return;
        }

        final int targetWidth = _targetPdfRenderWidth(i);
        await PdfiumRenderGate.instance.run(() async {
          if (!mounted ||
              generation != _pdfGeneration ||
              !identical(_pdfDocument, document)) {
            return;
          }
          final page = await document.getPage(i + 1);
          try {
            final double ratio = page.height / page.width;
            final double targetHeight = targetWidth * ratio;
            final pageImage = await page.render(
              width: targetWidth.toDouble(),
              height: targetHeight,
              format: PdfPageImageFormat.jpeg,
            );

            if (!mounted ||
                generation != _pdfGeneration ||
                !identical(_pdfDocument, document)) {
              return;
            }

            if (pageImage != null) {
              setState(() {
                _pdfPages[i] = pageImage.bytes;
                _pdfRenderedWidths[i] = targetWidth;
                _loadedPdfPages.add(i);
              });
            }
          } finally {
            await page.close();
          }
        });
      } catch (e) {
        print('Error rendering PDF page $i: $e');
      } finally {
        _loadingPages.remove(i);
      }
    }
  }

  void _clearAllStrokePictures() {
    for (final picture in _pageStrokePictures.values) {
      picture.dispose();
    }
    _pageStrokePictures.clear();
    _strokesByPage.clear();
    _cachedStrokeSource = null;
    _cachedStrokeCount = -1;
  }

  List<int> _strokePageRange(model.Stroke stroke) {
    if (stroke.points.isEmpty) return const [0];
    double minY = stroke.points.first.y;
    double maxY = stroke.points.first.y;
    for (final point in stroke.points.skip(1)) {
      minY = math.min(minY, point.y);
      maxY = math.max(maxY, point.y);
    }
    final double pad = math.max(2.0, stroke.strokeWidth * 1.5);
    final int first = math.max(0, ((minY - pad) / 1131.0).floor());
    final int last = math.max(first, ((maxY + pad) / 1131.0).floor());
    return [for (int page = first; page <= last; page++) page];
  }

  void _ensureStrokeBuckets(model.InknoteModel note) {
    if (identical(_cachedStrokeSource, note.strokes) &&
        _cachedStrokeCount == note.strokes.length) {
      return;
    }

    _clearAllStrokePictures();
    _cachedStrokeSource = note.strokes;
    _cachedStrokeCount = note.strokes.length;
    for (final stroke in note.strokes) {
      for (final page in _strokePageRange(stroke)) {
        (_strokesByPage[page] ??= <model.Stroke>[]).add(stroke);
      }
    }
  }

  void _rebuildStrokePicture(int pageIndex) {
    final strokes = _strokesByPage[pageIndex] ?? const <model.Stroke>[];
    final old = _pageStrokePictures.remove(pageIndex);
    old?.dispose();

    if (strokes.isEmpty) return;

    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    final bool hasEraser = strokes.any((stroke) => stroke.color == '#00000000');
    final Color drawingBackground =
        _cachedDrawingBackgroundColor ??
        ref.read(settingsProvider).backgroundColor;
    if (hasEraser) {
      canvas.saveLayer(
        Rect.fromLTWH(0, 0, math.max(800.0, _viewportWidth), 1131.0),
        Paint(),
      );
    }

    canvas.translate(0, -pageIndex * 1131.0);
    for (final stroke in strokes) {
      _drawStrokeOnCanvas(canvas, stroke, drawingBackground, _hasPdf);
    }

    if (hasEraser) canvas.restore();
    _pageStrokePictures[pageIndex] = recorder.endRecording();
  }

  void _ensureVisibleStrokePictures(model.InknoteModel note) {
    _ensureStrokeBuckets(note);
    final int pageCount = _hasPdf ? _pdfPageCount : note.pageCount;
    if (pageCount <= 0) return;

    final range = _visiblePageRange(pageCount);
    final int start = math.max(0, range.first - 1);
    final int end = math.min(pageCount - 1, range.last + 1);

    for (int page = start; page <= end; page++) {
      if (!_pageStrokePictures.containsKey(page)) {
        _rebuildStrokePicture(page);
      }
    }

    final stalePages = _pageStrokePictures.keys
        .where((page) => page < start - 2 || page > end + 2)
        .toList();
    for (final page in stalePages) {
      _pageStrokePictures.remove(page)?.dispose();
    }

    _strokeRepaintTick.value++;
  }

  void _addStrokeToDrawingCache(model.Stroke stroke) {
    for (final page in _strokePageRange(stroke)) {
      (_strokesByPage[page] ??= <model.Stroke>[]).add(stroke);
      _rebuildStrokePicture(page);
    }
    _cachedStrokeCount = _cachedStrokeSource?.length ?? _cachedStrokeCount;
  }

  void _removeStrokeFromDrawingCache(model.Stroke stroke) {
    _removeStrokesFromDrawingCache([stroke]);
  }

  void _removeStrokesFromDrawingCache(List<model.Stroke> removedStrokes) {
    final affectedPages = <int>{};
    for (final stroke in removedStrokes) {
      for (final page in _strokePageRange(stroke)) {
        final bucket = _strokesByPage[page];
        bucket?.remove(stroke);
        affectedPages.add(page);
        if (bucket != null && bucket.isEmpty) {
          _strokesByPage.remove(page);
        }
      }
    }
    for (final page in affectedPages) {
      _rebuildStrokePicture(page);
    }
    _cachedStrokeCount = _cachedStrokeSource?.length ?? _cachedStrokeCount;
  }

  void _initImage(String imagePath, model.InknoteModel activeNote) {
    _hasImage = true;
    _hasPdf = false;
    _pdfPages = [];
    final file = File(imagePath);
    if (!file.existsSync()) return;

    file
        .readAsBytes()
        .then((bytes) async {
          final decoded = await decodeImageFromList(bytes);
          if (mounted) {
            setState(() {
              _hasImage = true;
              final double scaledHeight =
                  (800.0 / decoded.width) * decoded.height;
              final int neededPages = (scaledHeight / 1131.0).ceil();
              if (neededPages > activeNote.pageCount) {
                activeNote.pageCount = neededPages;
              }
            });
            ref.read(notesProvider.notifier).updateNote(activeNote);
            WidgetsBinding.instance.addPostFrameCallback((_) {
              final width = MediaQuery.of(context).size.width;
              final scale = width / 800.0;
              _transformationController.value = Matrix4.identity()
                ..scale(scale);
            });
          }
        })
        .catchError((_) {});
  }

  @override
  void dispose() {
    // Söküm sırasında `ref` kullanılamaz (Riverpod, widget ağaçtan çıkmaya
    // başladığında hata verir); bu yüzden kaydetme, build'de tutulan son not
    // ve initState'te alınan notifier ile yapılır.
    if (_activeEditingTextId != null) {
      final activeNote = _latestNote;
      if (activeNote != null) {
        try {
          final currentText = activeNote.texts.firstWhere(
            (t) => t.id == _activeEditingTextId,
          );
          if (_textController.text.trim().isEmpty) {
            activeNote.texts.remove(currentText);
          } else {
            currentText.text = _textController.text;
          }
          activeNote.updatedAt = DateTime.now();
          _notesNotifier.updateNote(activeNote);
        } catch (_) {}
      }
    }
    if (_activeEditingChecklistId != null) {
      // Satırlar düzenleme sırasında zaten canlı eşleniyor; burada yalnızca
      // boş kalan satır/bloğu temizleyip kaydederiz.
      final activeNote = _latestNote;
      final c = activeNote == null
          ? null
          : _findChecklist(activeNote, _activeEditingChecklistId!);
      if (activeNote != null && c != null) {
        _removeTrailingEmptyRows(c);
        if (c.rows.every((r) => r.text.trim().isEmpty)) {
          activeNote.checklists.remove(c);
        }
        activeNote.updatedAt = DateTime.now();
        _notesNotifier.updateNote(activeNote);
      }
      // Metin denetleyicisine dokunulmaz: değişiklik dinleyicileri (ref kullanan)
      // burada tetiklenmesin diye yalnızca durum alanları sıfırlanır.
      _activeEditingChecklistId = null;
      _checklistSessionBefore = null;
      _newlyCreatedChecklistId = null;
    }
    if (_activeEditingToggleId != null) {
      final activeNote = _latestNote;
      final toggle = activeNote?.toggles
          .where((t) => t.id == _activeEditingToggleId)
          .firstOrNull;
      if (activeNote != null && toggle != null) {
        toggle.title = _toggleTitleController.text;
        toggle.body = _toggleBodyController.text;
        if (toggle.title.trim().isEmpty && toggle.body.trim().isEmpty) {
          activeNote.toggles.remove(toggle);
        }
        activeNote.updatedAt = DateTime.now();
        _notesNotifier.updateNote(activeNote);
      }
      _activeEditingToggleId = null;
      _newlyCreatedToggleId = null;
    }
    if (_activeEditingTableId != null) {
      final activeNote = _latestNote;
      final table = activeNote?.tables
          .where((t) => t.id == _activeEditingTableId)
          .firstOrNull;
      if (activeNote != null &&
          table != null &&
          _activeEditingTableRow != null &&
          _activeEditingTableCol != null) {
        table.rows[_activeEditingTableRow!][_activeEditingTableCol!] =
            _tableCellController.text;
        activeNote.updatedAt = DateTime.now();
        _notesNotifier.updateNote(activeNote);
      }
      _activeEditingTableId = null;
      _activeEditingTableRow = null;
      _activeEditingTableCol = null;
      _newlyCreatedTableId = null;
    }
    if (_activeEditingCodeBlockId != null) {
      final activeNote = _latestNote;
      final codeBlock = activeNote?.codeBlocks
          .where((c) => c.id == _activeEditingCodeBlockId)
          .firstOrNull;
      if (activeNote != null && codeBlock != null) {
        codeBlock.code = _codeBlockController.text;
        if (codeBlock.code.trim().isEmpty) {
          activeNote.codeBlocks.remove(codeBlock);
        }
        activeNote.updatedAt = DateTime.now();
        _notesNotifier.updateNote(activeNote);
      }
      _activeEditingCodeBlockId = null;
      _newlyCreatedCodeBlockId = null;
    }
    if (_activeEditingBookmarkId != null) {
      final activeNote = _latestNote;
      final bookmark = activeNote?.bookmarks
          .where((b) => b.id == _activeEditingBookmarkId)
          .firstOrNull;
      if (activeNote != null && bookmark != null) {
        bookmark.url = _bookmarkUrlController.text;
        if (bookmark.url.trim().isEmpty) {
          activeNote.bookmarks.remove(bookmark);
        }
        activeNote.updatedAt = DateTime.now();
        _notesNotifier.updateNote(activeNote);
      }
      _activeEditingBookmarkId = null;
      _newlyCreatedBookmarkId = null;
    }
    if (_activeEditingEmbedId != null) {
      final activeNote = _latestNote;
      final embed = activeNote?.embeds
          .where((e) => e.id == _activeEditingEmbedId)
          .firstOrNull;
      if (activeNote != null && embed != null) {
        embed.url = _embedUrlController.text;
        if (embed.url.trim().isEmpty) {
          activeNote.embeds.remove(embed);
        }
        activeNote.updatedAt = DateTime.now();
        _notesNotifier.updateNote(activeNote);
      }
      _activeEditingEmbedId = null;
      _newlyCreatedEmbedId = null;
    }
    _textController.removeListener(_onTextSuggestionChanged);
    _textController.removeListener(_onSlashMenuChanged);
    _checklistRowController.removeListener(_onChecklistSuggestionChanged);
    _closeSlashMenu();
    _slashMenuState.dispose();
    _syncNextWordKeyHandler(null);
    _wordSuggestions.dispose();
    _checklistRowFocusNode.dispose();
    _checklistRowController.dispose();
    _toggleTitleFocusNode.dispose();
    _toggleTitleController.dispose();
    _toggleBodyFocusNode.dispose();
    _toggleBodyController.dispose();
    _tableCellFocusNode.dispose();
    _tableCellController.dispose();
    _codeBlockFocusNode.dispose();
    _codeBlockController.dispose();
    _bookmarkUrlFocusNode.dispose();
    _bookmarkUrlController.dispose();
    _embedUrlFocusNode.dispose();
    _embedUrlController.dispose();
    _textFocusNode.dispose();
    _searchDebounce?.cancel();
    _searchGeneration++;
    _searchController.dispose();
    _searchFocusNode.dispose();
    _scrollDebounceTimer?.cancel();
    _deleteAllHoldTimer?.cancel();
    _pdfGeneration++;
    final oldDocument = _pdfDocument;
    _pdfDocument = null;
    if (oldDocument != null) unawaited(oldDocument.close());
    _clearAllStrokePictures();
    _strokeRepaintTick.dispose();
    _viewportRepaintTick.dispose();
    _transformationController.removeListener(_onScrollChanged);
    _transformationController.dispose();
    _keyboardShiftAnimController.dispose();
    _penChannel.setMethodCallHandler(null);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// Klavye açılıp kapandığında (veya döndürme/pencere yeniden boyutlanınca)
  /// tetiklenir. Aktif bir metin/checklist düzenleyicisi varsa, yeni görünür
  /// yüksekliğe göre gerekirse tuvali kaydırır (madde 7).
  @override
  void didChangeMetrics() {
    super.didChangeMetrics();
    if (_activeEditingTextId == null && _activeEditingChecklistId == null) {
      if (_preKeyboardShiftTransform != null) {
        final restore = _preKeyboardShiftTransform!;
        _preKeyboardShiftTransform = null;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          setState(() => _transformationController.value = restore);
        });
      }
      return;
    }
    // Metrikler değiştiği anda layout henüz yeni boyutla oturmamış olabilir
    // (klavye animasyonu birden çok kare sürebilir); birkaç kare boyunca
    // tekrar kontrol ederek _viewportHeight'ın güncellenmesini garanti et.
    _scheduleKeyboardVisibilityCheck();
  }

  /// KATI KURAL: aktif düzenlenen metin/checklist satırı HİÇBİR ZAMAN
  /// klavyenin altında kalmamalıdır. Bu, bunu garanti etmenin TEK giriş
  /// noktasıdır — aşağıdaki HER yer bunu çağırır, başka hiçbir yerden
  /// doğrudan `_adjustForKeyboard()` çağrılmamalıdır:
  ///   • klavye açılıp kapanınca / döndürme-boyut değişince (didChangeMetrics)
  ///   • bir metin kutusu/checklist satırı odağı alınca (_focusTextNode,
  ///     _focusChecklistRow — klavye ZATEN açıkken bir alandan diğerine
  ///     geçiş `didChangeMetrics`'i hiç tetiklemez, bu yüzden bu çağrı şart)
  ///   • düzenlenen içerik her değiştiğinde VEYA imleç taşındığında
  ///     (_onTextSuggestionChanged, _onChecklistSuggestionChanged — ikisi de
  ///     controller'ın her bildiriminde çalışır, salt seçim/imleç
  ///     hareketlerini de kapsar, yalnızca metin değişikliğini değil)
  /// `retries` birden fazla kare boyunca tekrar dener (klavye animasyonu/IME
  /// gösterimi bazı cihazlarda tek kareye sığmayabilir); her çağrı ucuzdur
  /// (bkz. _adjustForKeyboard) ve idempotenttir, bu yüzden fazladan
  /// çağrılması zararsızdır.
  void _scheduleKeyboardVisibilityCheck([int retries = 4]) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _adjustForKeyboard();
      if (retries > 1) _scheduleKeyboardVisibilityCheck(retries - 1);
    });
  }

  /// Klavyenin OLABİLECEK EN GÜNCEL (şu anki) açık/kapalı durumu. Yalnızca
  /// "klavye zaten açıkken odak/imleç/içerik değişti" giriş noktalarını
  /// (_focusTextNode, _focusChecklistRow, _onTextSuggestionChanged,
  /// _onChecklistSuggestionChanged) koşullamak için kullanılır — klavyenin
  /// YENİ açılması/kapanması zaten didChangeMetrics tarafından koşulsuz
  /// yönetilir. Bu ayrım önemli: klavye henüz kapalıyken (ör. bir kutuya
  /// yeni odaklanılan ama klavyenin daha açılmadığı o kısa an) burada erkenden
  /// bir kontrol çalıştırmak, _viewportHeight hâlâ eski (tam) boyuttayken
  /// yanlış bir temel alınmasına ve didChangeMetrics'in asıl, doğru
  /// hesaplamasıyla çakışıp hatalı bir kaydırma tetiklenmesine yol açabilir.
  bool get _isKeyboardCurrentlyVisible =>
      MediaQuery.of(context).viewInsets.bottom > 0;

  /// Aktif düzenlenen metin kutusunda imlecin (caret) kutu içindeki yerel
  /// (dx, dy) konumu — gerçek düzenleyici TextField'la BİREBİR aynı
  /// stil/strut/genişlik/textScaler ile ölçülür (bkz. _measureTextContentHeight
  /// ve _kCanvasTextScaler dokümanı) ki kırılma noktaları hiç sapmasın.
  /// Checklist'teki satır-bazlı `_caretLineIndex` eşdeğeridir; ama burada
  /// metin `\n` olmadan da sarmalanabildiğinden tam piksel ofseti gerekir.
  Offset _textCaretLocalOffset(model.TextData t, String text, int caretOffset) {
    final painter =
        TextPainter(
          text: TextSpan(
            text: text.isEmpty ? ' ' : text,
            style: _noteTextStyle(t),
          ),
          textDirection: TextDirection.ltr,
          textScaler: _kCanvasTextScaler,
          strutStyle: StrutStyle(
            fontFamily: kNoteFontFamily,
            fontSize: _getVisualFontSize(t.fontSize),
            height: _kTextLineHeightMultiplier,
            forceStrutHeight: true,
          ),
        )..layout(
          maxWidth: (_kTextBoxWidth - 2 * _kTextHorizontalPadding).clamp(
            1.0,
            double.infinity,
          ),
        );
    final clamped = caretOffset.clamp(0, text.length);
    return painter.getOffsetForCaret(TextPosition(offset: clamped), Rect.zero);
  }

  /// Aktif düzenleyicinin ekran konumunu geçerli görünür yüksekliğe
  /// ([_viewportHeight]) göre kontrol eder; klavye tarafından
  /// kapatılıyorsa tuvali yukarı kaydırır, artık kapatılmıyorsa (klavye
  /// kapandı) önceki konuma döner. Kıyaslama her zaman kaydırma öncesi
  /// (orijinal) matrise göre yapılır — aksi hâlde kendi düzeltmemizin
  /// etkisini ölçüp yanlışlıkla geri alırız.
  ///
  /// Her iki dal da (metin kutusu VE checklist) imlecin bulunduğu SATIRI
  /// hedefler, bloğun tamamını değil — eskiden metin kutusu dalı kutunun
  /// TEPESİNİ ve TÜM yüksekliğini kullanıyordu, bu da uzun/çok satırlı
  /// kutularda her tuş vuruşunda alakasız, büyük ve ANINDA (animasyonsuz)
  /// bir kaydırmaya yol açıyordu — bildirilen "imleç zıplıyor" hatasının
  /// kök nedeni buydu.
  void _adjustForKeyboard() {
    if (!mounted) return;
    final activeNote = ref.read(activeNoteProvider);
    if (activeNote == null) return;

    Offset? localPos;
    double lineHeight = _kChecklistRowHeight;
    if (_activeEditingTextId != null) {
      final t = activeNote.texts
          .where((t) => t.id == _activeEditingTextId)
          .firstOrNull;
      if (t != null) {
        final caret = _textCaretLocalOffset(
          t,
          _textController.text,
          _textController.selection.baseOffset,
        );
        localPos = Offset(
          t.x + _kTextHorizontalPadding + caret.dx,
          t.y + _kTextVerticalPadding + caret.dy,
        );
        lineHeight =
            _getVisualFontSize(t.fontSize) * _kTextLineHeightMultiplier;
      }
    } else if (_activeEditingChecklistId != null) {
      final c = _findChecklist(activeNote, _activeEditingChecklistId!);
      if (c != null) {
        // İmlecin bulunduğu satırın üstündeki tüm satırların toplam yüksekliği.
        final caretLine = _caretLineIndex();
        final heights = _measureChecklistRowHeights(c);
        var offsetY = 0.0;
        for (var i = 0; i < caretLine && i < heights.length; i++) {
          offsetY += heights[i];
        }
        localPos = Offset(c.x, c.y + offsetY);
        lineHeight = _kChecklistRowHeight;
      }
    }
    if (localPos == null) return;

    final baseMatrix =
        _preKeyboardShiftTransform ?? _transformationController.value;
    final screenPos = MatrixUtils.transformPoint(baseMatrix, localPos);
    final editorScale = baseMatrix.entry(1, 1).abs().clamp(0.5, 4.0);
    final fieldBottom = screenPos.dy + lineHeight * editorScale;
    // Kelime önerisi çubuğu gösteriliyorsa (bkz. _kWordSuggestionBarHeight),
    // o da klavyenin üstünde yer kaplar — imlecin satırı yalnızca klavyenin
    // değil, çubuğun da üstünde kalmalı; aksi hâlde satır çubuğun ARKASINDA
    // kalıp üst üste biner.
    final reservedBottom = _wordSuggestions.value != null
        ? _kWordSuggestionBarHeight
        : 0.0;
    final effectiveViewportHeight = _viewportHeight - reservedBottom;

    if (fieldBottom > effectiveViewportHeight) {
      final overlap = fieldBottom - effectiveViewportHeight + 12.0;
      final shifted = baseMatrix.clone();
      shifted.setEntry(1, 3, baseMatrix.entry(1, 3) - overlap);
      _preKeyboardShiftTransform ??= baseMatrix.clone();
      _animateCanvasShiftTo(shifted);
    } else if (_preKeyboardShiftTransform != null) {
      final restore = _preKeyboardShiftTransform!;
      _preKeyboardShiftTransform = null;
      _animateCanvasShiftTo(restore);
    }
  }

  /// [target]'a (yalnızca Y-ötelemesi farklı bir matrise) yumuşak geçiş —
  /// bkz. _keyboardShiftAnimController dokümanı. Zaten devam eden bir
  /// animasyon varsa onun güncel (henüz tamamlanmamış) konumundan devam eder,
  /// böylece art arda hızlı tuş vuruşları animasyonu sıfırlayıp tekrar
  /// başlatmaz — pürüzsüz tek bir hareket gibi hissettirir.
  void _animateCanvasShiftTo(Matrix4 target) {
    final currentTy = _transformationController.value.entry(1, 3);
    final targetTy = target.entry(1, 3);
    if ((currentTy - targetTy).abs() < 0.5) {
      _transformationController.value = target;
      return;
    }
    _keyboardShiftBaseMatrix = target;
    _keyboardShiftAnim = Tween<double>(begin: currentTy, end: targetTy).animate(
      CurvedAnimation(
        parent: _keyboardShiftAnimController,
        curve: Curves.easeOutCubic,
      ),
    );
    _keyboardShiftAnimController
      ..stop()
      ..forward(from: 0.0);
  }

  /// Düzenleme commit edilirken (klavye henüz `didChangeMetrics` ile
  /// bildirmeden) kaydırma uygulanmış durumdaysa eski konuma döner.
  void _restoreKeyboardShiftIfNeeded() {
    final restore = _preKeyboardShiftTransform;
    if (restore == null) return;
    _preKeyboardShiftTransform = null;
    _transformationController.value = restore;
  }

  /// Geçerli dikey kaydırma ofsetine ([currentOffset]) en yakın sayfanın
  /// 0-tabanlı indeksini (`0 .. totalPages - 1`) döndürür.
  int _currentPageIndexForOffset({
    required double currentOffset,
    required double pageExtent,
    required double maxOffset,
    required int totalPages,
  }) {
    if (totalPages <= 1 || pageExtent <= 0 || maxOffset <= 0) return 0;
    int bestIndex = 0;
    double bestDist = double.infinity;
    for (int i = 0; i < totalPages; i++) {
      final double offset = (i * pageExtent).clamp(0.0, maxOffset);
      final double dist = (currentOffset - offset).abs();
      if (dist <= bestDist) {
        bestDist = dist;
        bestIndex = i;
      }
    }
    return bestIndex;
  }

  void _clearAndroidPageSwipeTracking({bool clearHorizontalLock = true}) {
    _pageSwipePointer = null;
    _pageSwipeStartPos = null;
    _pageSwipeStartTx = null;
    _pageSwipeStartTy = null;
    if (clearHorizontalLock && _isHorizontalPageSwiping) {
      if (mounted) {
        setState(() => _isHorizontalPageSwiping = false);
      } else {
        _isHorizontalPageSwiping = false;
      }
    }
  }

  void _handleAndroidPageSwipePointerDown(
    PointerDownEvent event,
    model.InknoteModel activeNote,
    double minScale,
  ) {
    if (!_isAndroidPageSwipeEnabled) return;
    if (event.kind != PointerDeviceKind.touch) return;

    _pageSwipeTouchPointers.add(event.pointer);
    if (_pageSwipeTouchPointers.length > 1) {
      _clearAndroidPageSwipeTracking();
      return;
    }

    final int totalPages = _hasPdf ? _pdfPageCount : activeNote.pageCount;
    if (totalPages <= 1) return;
    if (_cropImageId != null ||
        _isManipulatingImage ||
        _isManipulatingMathBlock ||
        _isPdfTextSelectMode) {
      return;
    }
    if (!_isReadOnly &&
        _shouldDraw(event) &&
        !_isTextMode &&
        !_isChecklistMode) {
      return;
    }

    final Matrix4 currentMatrix =
        _keyboardShiftAnimController.isAnimating &&
            _keyboardShiftBaseMatrix != null
        ? _keyboardShiftBaseMatrix!
        : _transformationController.value;
    final double scale = currentMatrix.entry(0, 0);
    // Kullanıcı sayfayı yakınlaştırmışsa yatay sürükleme sayfa içi pan yapmalı.
    if (scale > minScale * 1.05) return;

    _pageSwipePointer = event.pointer;
    _pageSwipeStartPos = event.position;
    _pageSwipeStartTx = currentMatrix.entry(0, 3);
    _pageSwipeStartTy = currentMatrix.entry(1, 3);
  }

  void _handleAndroidPageSwipePointerMove(PointerMoveEvent event) {
    if (!_isAndroidPageSwipeEnabled) return;
    if (event.pointer != _pageSwipePointer || _pageSwipeStartPos == null) {
      return;
    }
    if (_pageSwipeTouchPointers.length > 1 ||
        _cropImageId != null ||
        _isManipulatingImage ||
        _isManipulatingMathBlock ||
        _isDrawing) {
      _clearAndroidPageSwipeTracking();
      return;
    }

    final double dx = event.position.dx - _pageSwipeStartPos!.dx;
    final double dy = event.position.dy - _pageSwipeStartPos!.dy;

    if (!_isHorizontalPageSwiping) {
      if (dy.abs() > 28.0 && dy.abs() > dx.abs()) {
        // Dikey kaydırma: yatay sayfa geçişi takibini iptal et.
        _clearAndroidPageSwipeTracking();
        return;
      }
      if (dx.abs() >= _kAndroidPageSwipeLockDistance &&
          dx.abs() > dy.abs() * _kAndroidPageSwipeHorizontalRatio) {
        setState(() {
          _isHorizontalPageSwiping = true;
          if (_selectedTextObjectId != null &&
              _textDragWasPreSelected == false) {
            _selectedTextObjectId = null;
          }
        });
      }
    }

    if (_isHorizontalPageSwiping &&
        _pageSwipeStartTx != null &&
        _pageSwipeStartTy != null &&
        !_keyboardShiftAnimController.isAnimating) {
      final Matrix4 m = _transformationController.value;
      if ((m.entry(0, 3) - _pageSwipeStartTx!).abs() > 0.5 ||
          (m.entry(1, 3) - _pageSwipeStartTy!).abs() > 0.5) {
        final Matrix4 locked = m.clone()
          ..setEntry(0, 3, _pageSwipeStartTx!)
          ..setEntry(1, 3, _pageSwipeStartTy!);
        _transformationController.value = locked;
      }
    }
  }

  void _handleAndroidPageSwipePointerUp(
    PointerUpEvent event,
    model.InknoteModel activeNote,
    double canvasHeight,
  ) {
    _pageSwipeTouchPointers.remove(event.pointer);
    if (!_isAndroidPageSwipeEnabled) return;
    if (event.pointer != _pageSwipePointer || _pageSwipeStartPos == null) {
      return;
    }

    final Offset startPos = _pageSwipeStartPos!;
    final double? startTx = _pageSwipeStartTx;
    final double? startTy = _pageSwipeStartTy;
    final bool wasHorizontalLocked = _isHorizontalPageSwiping;
    _clearAndroidPageSwipeTracking(clearHorizontalLock: false);

    final double dx = event.position.dx - startPos.dx;
    final double dy = event.position.dy - startPos.dy;
    final int totalPages = _hasPdf ? _pdfPageCount : activeNote.pageCount;

    final bool isHorizontalSwipe =
        totalPages > 1 &&
        dx.abs() >= _kAndroidPageSwipeTriggerDistance &&
        dx.abs() > dy.abs() * _kAndroidPageSwipeHorizontalRatio;

    if (isHorizontalSwipe) {
      final Matrix4 baseMatrix =
          _keyboardShiftAnimController.isAnimating &&
              _keyboardShiftBaseMatrix != null
          ? _keyboardShiftBaseMatrix!
          : _transformationController.value;
      final double scale = baseMatrix.entry(0, 0);
      final double pageExtent = _kPdfCanvasPageHeight * scale;
      final double maxOffset = math.max(
        0.0,
        canvasHeight * scale - _viewportHeight,
      );
      final double refTy = startTy ?? baseMatrix.entry(1, 3);
      final double currentOffset = (-refTy).clamp(0.0, maxOffset);
      final int currentPageIndex = _currentPageIndexForOffset(
        currentOffset: currentOffset,
        pageExtent: pageExtent,
        maxOffset: maxOffset,
        totalPages: totalPages,
      );
      // Sola kaydırma (dx < 0) -> sıradaki (sonraki) sayfa; sağa (dx > 0) -> önceki sayfa.
      final int targetPageIndex = dx < 0
          ? currentPageIndex + 1
          : currentPageIndex - 1;

      if (targetPageIndex >= 0 && targetPageIndex < totalPages) {
        _commitAnyActiveEdit(activeNote);
        if (_selectedTextObjectId != null) {
          setState(() => _selectedTextObjectId = null);
        }
        final double targetOffset = (targetPageIndex * pageExtent).clamp(
          0.0,
          maxOffset,
        );
        final Matrix4 targetMatrix = _transformationController.value.clone()
          ..setEntry(0, 3, startTx ?? baseMatrix.entry(0, 3))
          ..setEntry(1, 3, -targetOffset);
        _animateCanvasShiftTo(targetMatrix);
      } else if (startTx != null && startTy != null) {
        final Matrix4 restoreMatrix = _transformationController.value.clone()
          ..setEntry(0, 3, startTx)
          ..setEntry(1, 3, startTy);
        _animateCanvasShiftTo(restoreMatrix);
      }
    }

    if (wasHorizontalLocked) {
      Future.microtask(() {
        if (mounted && _isHorizontalPageSwiping) {
          setState(() => _isHorizontalPageSwiping = false);
        } else {
          _isHorizontalPageSwiping = false;
        }
      });
    }
  }

  void _handleAndroidPageSwipePointerCancel(PointerCancelEvent event) {
    _pageSwipeTouchPointers.remove(event.pointer);
    if (event.pointer == _pageSwipePointer) {
      _clearAndroidPageSwipeTracking();
    }
  }

  Future<dynamic> _handlePenChannel(MethodCall call) async {
    if (call.method == 'penDebug') {
      final map = call.arguments as Map;
      final penFlags = map['penFlags'] as int;
      final ptrFlags = map['pointerFlags'] as int;
      final btnChange = map['buttonChange'] as int;
      final msg = map['message'] as int;
      print(
        '=== RAW PEN DEBUG === [msg:$msg] penFlags: 0x${penFlags.toRadixString(16)} | pointerFlags: 0x${ptrFlags.toRadixString(16)} | btnChange: $btnChange',
      );
    } else if (call.method == 'barrelButton') {
      final bool pressed = call.arguments as bool;
      setState(() {
        _isBarrelEraserActive = pressed;
        _debugPenState = "Barrel: $pressed (native)";
      });
      print('>>> NATIVE BARREL BUTTON: $pressed');
    } else if (call.method == 'secondButton') {
      final bool pressed = call.arguments as bool;
      print('>>> NATIVE SECOND BUTTON (Highlighter): $pressed');
      setState(() {
        _isSecondBtnHighlighter = pressed;
        _debugPenState = "Highlighter: $pressed";
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final activeNote = ref.watch(activeNoteProvider);
    _latestNote = activeNote;
    // Okuma modu açıkken (bkz. canvasReadOnlyProvider) tüm düzenleme/çizim
    // giriş noktaları _isReadOnly ile korunur; burada sadece değişince bu
    // widget'ın yeniden çizilmesi (ör. araç çubuğu/ikon) tetiklenir.
    _isReadOnly = ref.watch(canvasReadOnlyProvider);
    // Yukarıdaki guard'lar sadece YENİ bir düzenlemeye girişi engeller.
    // Kullanıcı zaten bir metin/checklist/vb. kutusunu düzenlerken (klavye
    // açıkken) okuma moduna geçerse, o oturum guard'lardan habersiz açık
    // kalır ve yazmaya devam edilebilir. false->true geçişini burada
    // yakalayıp açık kalan düzenlemeyi kaydedip kapatıyoruz (klavye kapanır).
    ref.listen<bool>(canvasReadOnlyProvider, (previous, next) {
      if (next && previous == false) {
        final note = _latestNote;
        if (note != null) {
          setState(() => _commitAnyActiveEdit(note));
        }
      }
    });

    // CanvasScreen'in AppBar'daki üç-nokta menüsünden "Ara" seçilince
    // (bkz. canvasSearchRequestProvider) burada yerel arama modunu açar.
    ref.listen<int>(canvasSearchRequestProvider, (previous, next) {
      if (previous == null || _ocrIndexing) return;
      final note = _latestNote;
      if (note != null) _commitAnyActiveEdit(note);
      setState(() {
        _isSearchMode = true;
        _searchFocusNode.requestFocus();
      });
    });

    if (activeNote == null) {
      return const Center(
        child: Text('Select or create a note to start drawing'),
      );
    }

    if (activeNote.pdfPath != null && activeNote.pdfPath != _currentPdfPath) {
      _currentPdfPath = activeNote.pdfPath;
      _pdfPages = [];
      _hasPdf = false;
      _hasImage = false;
      _currentImagePath = null;
      _initPdfController(activeNote.pdfPath!);
    } else if (activeNote.pdfPath == null && _currentPdfPath != null) {
      _currentPdfPath = null;
      _hasPdf = false;
      _pdfGeneration++;
      final oldDocument = _pdfDocument;
      _pdfDocument = null;
      if (oldDocument != null) unawaited(oldDocument.close());
      _loadingPages.clear();
      _pdfPages = [];
      _pdfRenderedWidths = [];
      _loadedPdfPages.clear();
    }

    if (activeNote.imagePath != null &&
        activeNote.imagePath != _currentImagePath) {
      _currentImagePath = activeNote.imagePath;
      _currentPdfPath = null;
      _hasPdf = false;
      _pdfGeneration++;
      final oldDocument = _pdfDocument;
      _pdfDocument = null;
      if (oldDocument != null) unawaited(oldDocument.close());
      _loadingPages.clear();
      _pdfPages = [];
      _pdfRenderedWidths = [];
      _loadedPdfPages.clear();
      _initImage(activeNote.imagePath!, activeNote);
    } else if (activeNote.imagePath == null && _currentImagePath != null) {
      _currentImagePath = null;
      _hasImage = false;
    }

    final settings = ref.watch(settingsProvider);
    final canvasBackgroundColor =
        widget.overrideBackgroundColor ?? settings.backgroundColor;

    if (_cachedDrawingBackgroundColor != canvasBackgroundColor ||
        _cachedDrawingHasPdf != _hasPdf) {
      _cachedDrawingBackgroundColor = canvasBackgroundColor;
      _cachedDrawingHasPdf = _hasPdf;
      for (final picture in _pageStrokePictures.values) {
        picture.dispose();
      }
      _pageStrokePictures.clear();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _ensureVisibleStrokePictures(activeNote);
      });
    }

    return Column(
      // Varsayılan (center) çapraz eksen hizalaması, Expanded'in çocuğuna
      // GEVŞEK bir genişlik kısıtı verir. İçindeki Stack'in tüm çocukları
      // Positioned olduğundan (doğal boyut belirleyen bir çocuk yok), Stack
      // kendini genişlik=0 olarak boyutlandırır — bu da hem tuvalin
      // görünmemesine hem de dokunuşların hiç ulaşmamasına yol açıyordu.
      // stretch, Expanded'e tam genişlik (sıkı kısıt) vererek bunu düzeltir.
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!widget.isMinimal) ...[
          _buildToolbar(activeNote, canvasBackgroundColor),
          const Divider(height: 1),
        ],
        if (_showRecorderPanel) ...[
          InlineVoiceRecorderPanel(
            onDone: (result) => _saveRecordedAudio(result, activeNote),
            onCancel: () => setState(() => _showRecorderPanel = false),
          ),
          const Divider(height: 1),
        ],
        // Canvas Area
        Expanded(
          child: CallbackShortcuts(
            bindings: {
              const SingleActivator(
                LogicalKeyboardKey.keyZ,
                control: true,
              ): () =>
                  _undo(activeNote),
              const SingleActivator(
                LogicalKeyboardKey.keyY,
                control: true,
              ): () =>
                  _redo(activeNote),
              const SingleActivator(
                LogicalKeyboardKey.keyZ,
                control: true,
                shift: true,
              ): () =>
                  _redo(activeNote),

              const SingleActivator(
                LogicalKeyboardKey.keyF,
                control: true,
              ): () {
                if (_ocrIndexing) return;
                setState(() {
                  _isSearchMode = true;
                  _searchFocusNode.requestFocus();
                });
              },
              const SingleActivator(
                LogicalKeyboardKey.keyS,
                control: true,
              ): () {
                ref.read(notesProvider.notifier).updateNote(activeNote);
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text('Saved manually!'),
                    duration: Duration(seconds: 1),
                  ),
                );
              },
              // Tümünü Seç: aktif bir metin/checklist satırı odaktaysa bu
              // binding'e hiç ulaşılmaz — Flutter, en yakın Shortcuts
              // widget'ı olan TextField'ın kendi native "alan içinde tümünü
              // seç" davranışını önce çözer (bkz. Shortcuts/Actions çözüm
              // sırası). Buraya ulaşıyorsa odak canvas'tadır: sayfadaki tüm
              // metin/checklist bloklarını blok-düzeyinde seçime al.
              const SingleActivator(
                LogicalKeyboardKey.keyA,
                control: true,
              ): () =>
                  _selectAllBlocks(activeNote),
              // Blok seçimi varken Ctrl+C: seçili blokları panoya kopyala.
              // Metin düzenlenirken bu binding'e ulaşılmaz (native kopyalama).
              const SingleActivator(
                LogicalKeyboardKey.keyC,
                control: true,
              ): () {
                if (_isBulkSelecting) {
                  unawaited(_copySelectedBlocks(activeNote));
                }
              },
              // Blok seçimi varken Ctrl+X: kopyala + sil. Metin
              // düzenlenirken bu binding'e ulaşılmaz (native kesme).
              const SingleActivator(
                LogicalKeyboardKey.keyX,
                control: true,
              ): () {
                if (_isBulkSelecting) {
                  unawaited(_cutSelectedBlocks(activeNote));
                }
              },
              // Ctrl+V: blok arabelleğinde bir şey varsa (bkz.
              // _blockClipboardTexts) yapıştır. Metin düzenlenirken bu
              // binding'e ulaşılmaz (native yapıştırma alanın içine gider).
              const SingleActivator(
                LogicalKeyboardKey.keyV,
                control: true,
              ): () =>
                  _pasteBlockClipboard(activeNote),
            },
            child: Focus(
              autofocus: true,
              onKeyEvent: (node, event) {
                final isDeleteKey =
                    event.logicalKey == LogicalKeyboardKey.delete ||
                    event.logicalKey == LogicalKeyboardKey.backspace;
                if (!isDeleteKey ||
                    _textFocusNode.hasFocus ||
                    _checklistRowFocusNode.hasFocus) {
                  return KeyEventResult.ignored;
                }
                // Basılı tutma algısı: tuş bırakılmadan _kDeleteAllHoldDuration
                // geçerse sayfadaki TÜM metin kutuları silinir (bkz.
                // _deleteAllHoldTimer dokümanı). Kısa (hızlı) basışta ise
                // önceki davranış korunur: yalnızca seçili tek nesne silinir.
                if (event is KeyDownEvent) {
                  _deleteAllHoldTimer?.cancel();
                  _deleteAllHoldTriggered = false;
                  _deleteAllHoldTimer = Timer(_kDeleteAllHoldDuration, () {
                    _deleteAllHoldTriggered = true;
                    _deleteAllTextsOnPage(activeNote);
                  });
                  return KeyEventResult.handled;
                }
                if (event is KeyUpEvent) {
                  _deleteAllHoldTimer?.cancel();
                  _deleteAllHoldTimer = null;
                  if (!_deleteAllHoldTriggered &&
                      _selectedTextObjectId != null) {
                    _deleteSelectedTextObject(activeNote);
                  }
                  _deleteAllHoldTriggered = false;
                  return KeyEventResult.handled;
                }
                // KeyRepeatEvent: platformun kendi tuş tekrarı yoksayılır —
                // "basılı tutma" yalnızca yukarıdaki Timer ile algılanır,
                // tekrarlanan olaylar ek silme tetiklemesin.
                return KeyEventResult.handled;
              },
              child: Container(
                color: Theme.of(context).colorScheme.surfaceContainerHighest,
                child: ClipRect(
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      // Navigator geçiş animasyonu sırasında LayoutBuilder bir
                      // kare için 0 genişlik/yükseklik bildirebilir. Bu karede
                      // devam edilirse minScale=0 hesaplanır ve aşağıdaki
                      // "ilk zoom" bloğu _transformationController'a KALICI
                      // olarak sıfır ölçekli bir matris yazar (_isZoomInitialized
                      // bir daha güncellenmediği için) — tüm tuval o notta bir
                      // daha asla görünmez hale gelir. Bu geçersiz kareyi atla.
                      if (constraints.maxWidth <= 0 ||
                          constraints.maxHeight <= 0) {
                        return const SizedBox.shrink();
                      }

                      _viewportHeight = constraints.maxHeight;
                      _viewportWidth = constraints.maxWidth;
                      final double viewportWidth = constraints.maxWidth;
                      // Katlanabilir cihazda kapak ekranı ↔ iç ekran geçişinde genişlik
                      // değişir; fit-to-width ölçeği yeniden uygulanmazsa sayfa ekranın
                      // yarısında kalır.
                      if ((viewportWidth - _zoomViewportWidth).abs() > 1) {
                        _zoomViewportWidth = viewportWidth;
                        _isZoomInitialized = false;
                      }
                      _ensureStrokeBuckets(activeNote);
                      // Base paper width: 800px always (desktop stretches to fill when wider)
                      final double paperWidth =
                          (viewportWidth >= 800 && !_hasPdf && !_hasImage)
                          ? viewportWidth
                          : 800.0;

                      // Minimum scale: canvas can never be narrower than the viewport
                      final double minScale = viewportWidth / paperWidth;

                      double canvasHeight =
                          1131.0 *
                          (_hasPdf ? _pdfPageCount : activeNote.pageCount);
                      if (!_hasPdf) {
                        final double minHeight = _viewportHeight / minScale;
                        if (canvasHeight < minHeight) {
                          canvasHeight = minHeight;
                        }
                      }

                      if (!_hasPdf && !_isZoomInitialized) {
                        _isZoomInitialized = true;
                        WidgetsBinding.instance.addPostFrameCallback((_) {
                          if (!mounted) return;
                          // Scale to fit-to-width. When paperWidth > viewportWidth (mobile),
                          // InteractiveViewer with constrained:false does NOT auto-center,
                          // so we compute the horizontal offset manually.
                          final double scaledWidth = paperWidth * minScale;
                          final double centerTx =
                              (viewportWidth - scaledWidth) / 2.0;
                          _transformationController.value = Matrix4.identity()
                            ..scale(minScale, minScale, 1.0)
                            ..setTranslationRaw(centerTx, 0.0, 0.0);
                          _ensureVisibleStrokePictures(activeNote);
                        });
                      }

                      return Stack(
                        children: [
                          Positioned.fill(
                            child: Listener(
                              behavior: HitTestBehavior.translucent,
                              onPointerDown: (event) =>
                                  _handleAndroidPageSwipePointerDown(
                                    event,
                                    activeNote,
                                    minScale,
                                  ),
                              onPointerMove: _handleAndroidPageSwipePointerMove,
                              onPointerUp: (event) =>
                                  _handleAndroidPageSwipePointerUp(
                                    event,
                                    activeNote,
                                    canvasHeight,
                                  ),
                              onPointerCancel:
                                  _handleAndroidPageSwipePointerCancel,
                              child: InteractiveViewer(
                                // Use topLeft so we can manually control centering via transformation matrix
                                alignment: Alignment.topLeft,
                                clipBehavior: Clip.none,
                                transformationController:
                                    _transformationController,
                                minScale: minScale,
                                maxScale: 20.0,
                                // Yalnızca Windows'ta tek parmak dokunmatik
                                // kaydırma sırasında (_isWindowsTouchPan)
                                // dinamik/düşük bir sürtünme katsayısı
                                // kullanılır; her başka durumda (fare
                                // tekerleği, kalem, Android/iOS dokunmatik,
                                // pinch/zoom) InteractiveViewer'ın varsayılan
                                // davranışı korunur.
                                interactionEndFrictionCoefficient:
                                    _isWindowsTouchPan
                                    ? _winTouchFriction
                                    : _kDefaultPanFriction,
                                // Lock left and top; bottom allows the
                                // "pull-to-add-page" gesture. Right gets a
                                // NEGATIVE margin (shrinks the pannable area
                                // instead of extending it — see
                                // InteractiveViewer.boundaryMargin docs) so the
                                // page's right edge can never be panned flush
                                // against the viewport's physical right edge,
                                // regardless of zoom: that's what let Android's
                                // edge-gesture zone intercept touches meant for
                                // text selection (bkz. _kTextBoxWidth dokümanı
                                // — bu, aynı sorunun ekran-uzayı/pan tarafı).
                                // The margin is computed in content-space from
                                // a fixed on-screen distance divided by
                                // [minScale] (the worst case: a fixed content
                                // margin shrinks on screen as zoom decreases,
                                // so sizing for minScale keeps >= the desired
                                // screen margin at every zoom level).
                                boundaryMargin: EdgeInsets.only(
                                  right:
                                      -math.max(
                                        _kChecklistDeleteWidth,
                                        MediaQuery.of(
                                          context,
                                        ).systemGestureInsets.right,
                                      ) /
                                      minScale,
                                  bottom: 300.0, // allow scrolling past bottom
                                ),
                                onInteractionUpdate: (details) {
                                  if (_hasPdf) return;

                                  final Matrix4 m =
                                      _transformationController.value;
                                  final double scale = m.entry(0, 0);
                                  double tx = m.entry(0, 3);
                                  double ty = m.entry(1, 3);

                                  // The InteractiveViewer naturally clamps to boundaryMargin,
                                  // but we calculate unscaledOverscroll to trigger pull-to-add.
                                  final double scaledHeight =
                                      canvasHeight * scale;
                                  double normalMinTy =
                                      _viewportHeight - scaledHeight;
                                  if (normalMinTy > 0) normalMinTy = 0;
                                  final double unscaledOverscroll =
                                      (normalMinTy - ty) / scale;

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
                                    if (_pullStatus != "none") {
                                      setState(() => _pullStatus = "none");
                                    }
                                  }
                                },
                                onInteractionEnd: (details) {
                                  if (_pullStatus == "release") {
                                    HapticFeedback.heavyImpact();
                                    setState(() {
                                      activeNote.pageCount += 1;
                                      _pullStatus = "none";
                                    });
                                    ref
                                        .read(notesProvider.notifier)
                                        .updateNote(activeNote);
                                  } else {
                                    if (_pullStatus != "none") {
                                      setState(() => _pullStatus = "none");
                                    }
                                  }
                                },
                                // Disable pan while actively drawing to prevent the
                                // canvas from drifting during stroke input.
                                panEnabled:
                                    _cropImageId == null &&
                                    !_isDrawing &&
                                    !_isManipulatingImage &&
                                    !_isManipulatingTextObject &&
                                    !_isManipulatingMathBlock &&
                                    !_isPdfTextSelectMode &&
                                    !_isHorizontalPageSwiping,
                                scaleEnabled:
                                    _cropImageId == null &&
                                    !_isDrawing &&
                                    !_isManipulatingImage &&
                                    !_isManipulatingTextObject &&
                                    !_isManipulatingMathBlock,
                                constrained: false,
                                child: Container(
                                  width: paperWidth,
                                  height: canvasHeight,
                                  color: Theme.of(
                                    context,
                                  ).colorScheme.surfaceContainerHighest,
                                  child: Stack(
                                    alignment: Alignment.topLeft,
                                    children: [
                                      Container(
                                        width: paperWidth,
                                        height: canvasHeight,
                                        color: canvasBackgroundColor,
                                        child: Stack(
                                          clipBehavior: Clip.none,
                                          children: [
                                            // 0. PDF Background Layer
                                            // Yalnızca render edilmiş sayfaları widget ağacına ekle.
                                            // Binlerce sayfalı PDF'te yüzlerce Expanded/Image yaratılmaz.
                                            if (_hasPdf && _pdfPages.isNotEmpty)
                                              Positioned.fill(
                                                child: IgnorePointer(
                                                  child: Stack(
                                                    clipBehavior: Clip.hardEdge,
                                                    children: [
                                                      for (final pageIndex
                                                          in _loadedPdfPages) ...[
                                                        Positioned(
                                                          left: 0,
                                                          top:
                                                              pageIndex *
                                                              1131.0,
                                                          width: paperWidth,
                                                          height: 1131.0,
                                                          child: RepaintBoundary(
                                                            child: Image.memory(
                                                              _pdfPages[pageIndex]!,
                                                              width: paperWidth,
                                                              height: 1131.0,
                                                              fit: BoxFit.fill,
                                                              filterQuality:
                                                                  FilterQuality
                                                                      .medium,
                                                              gaplessPlayback:
                                                                  true,
                                                            ),
                                                          ),
                                                        ),

                                                        if (_searchQuery
                                                            .isNotEmpty)
                                                          ..._searchResults
                                                              .where(
                                                                (r) =>
                                                                    r.isPdf &&
                                                                    r.pageIndex ==
                                                                        pageIndex,
                                                              )
                                                              .map((r) {
                                                                final isSelected =
                                                                    _searchResults
                                                                        .indexOf(
                                                                          r,
                                                                        ) ==
                                                                    _currentSearchIndex;
                                                                return Positioned(
                                                                  left: r
                                                                      .bounds
                                                                      .left,
                                                                  top:
                                                                      pageIndex *
                                                                          1131.0 +
                                                                      r
                                                                          .bounds
                                                                          .top,
                                                                  width: r
                                                                      .bounds
                                                                      .width,
                                                                  height: r
                                                                      .bounds
                                                                      .height,
                                                                  child: Container(
                                                                    color:
                                                                        isSelected
                                                                        ? Colors.orange.withValues(
                                                                            alpha:
                                                                                0.5,
                                                                          )
                                                                        : Colors.yellow.withValues(
                                                                            alpha:
                                                                                0.4,
                                                                          ),
                                                                  ),
                                                                );
                                                              }),
                                                      ],
                                                    ],
                                                  ),
                                                ),
                                              ),
                                            // 0.1 Images Layer
                                            ...activeNote.images.map((img) {
                                              return ImageTransformBox(
                                                imageData: img,
                                                isSelected:
                                                    _selectedImageId == img.id,
                                              );
                                            }),
                                            // 0.1.1 Matematik blokları: resimler gibi Listener'ın
                                            // ALTINDA olmalı ki taşıma/boyutlandırma dokunuşu ham
                                            // Listener'a ulaşsın (bkz. _handleMathBlockPointerDown).
                                            _buildMathBlockOverlays(activeNote),
                                            // 0.15. In-place Crop Overlay
                                            if (_cropImageId != null)
                                              _buildInPlaceCropOverlay(
                                                activeNote,
                                              ),

                                            // 0.5. Watermark Layer
                                            if (!_hasPdf && !_hasImage)
                                              Positioned.fill(
                                                child: IgnorePointer(
                                                  child: Stack(
                                                    children: List.generate(
                                                      activeNote.pageCount,
                                                      (index) {
                                                        return Positioned(
                                                          bottom:
                                                              canvasHeight -
                                                              (1131.0 *
                                                                  (index + 1)) +
                                                              20,
                                                          right: 30,
                                                          child: Text(
                                                            'Sayfa ${index + 1}',
                                                            style: TextStyle(
                                                              fontSize: 48,
                                                              fontWeight:
                                                                  FontWeight
                                                                      .bold,
                                                              color:
                                                                  (canvasBackgroundColor ==
                                                                              Colors.black
                                                                          ? Colors.white
                                                                          : Colors.black)
                                                                      .withValues(
                                                                        alpha:
                                                                            0.1,
                                                                      ),
                                                            ),
                                                          ),
                                                        );
                                                      },
                                                    ),
                                                  ),
                                                ),
                                              ),
                                            // 1. Background Grid Layer
                                            Positioned.fill(
                                              child: RepaintBoundary(
                                                child: CustomPaint(
                                                  painter: GridPainter(
                                                    gridColor:
                                                        canvasBackgroundColor ==
                                                            Colors.black
                                                        ? Colors.white12
                                                        : Colors.black12,
                                                  ),
                                                ),
                                              ),
                                            ),
                                            // 2. Drawing Layer
                                            Positioned.fill(
                                              child: RepaintBoundary(
                                                child: GestureDetector(
                                                  behavior: HitTestBehavior
                                                      .translucent,
                                                  onLongPress: () {
                                                    if (_isReadOnly) return;
                                                    if (!ImageManipulationHelper
                                                        .hasClipboardImage) {
                                                      return;
                                                    }
                                                    if (_selectedImageId !=
                                                        null) {
                                                      return;
                                                    }
                                                    if (_cropImageId != null) {
                                                      return;
                                                    }
                                                    if (_isDrawing) {
                                                      setState(() {
                                                        _currentStroke = null;
                                                        _isDrawing = false;
                                                      });
                                                    }
                                                    _pasteAtCanvasPos(
                                                      _lastPointerPos ??
                                                          const Offset(
                                                            100,
                                                            100,
                                                          ),
                                                      activeNote,
                                                    );
                                                  },
                                                  child: Listener(
                                                    behavior: HitTestBehavior
                                                        .translucent,
                                                    onPointerDown: (event) {
                                                      _lastPointerPos =
                                                          event.localPosition;
                                                      // PDF metin seçim
                                                      // modundayken bu Listener
                                                      // hiçbir çizim/obje
                                                      // etkileşimi başlatmamalı —
                                                      // dokunuş/sürükleme
                                                      // tamamen üstteki
                                                      // _buildPdfTextSelectionOverlay
                                                      // tarafından ele alınır.
                                                      if (_isPdfTextSelectMode) {
                                                        return;
                                                      }
                                                      // Okuma modu: hiçbir
                                                      // çizim/obje etkileşimi
                                                      // başlatılmaz; pan/zoom
                                                      // InteractiveViewer
                                                      // tarafından ayrıca ele
                                                      // alındığından burada
                                                      // etkilenmez.
                                                      if (_isReadOnly) {
                                                        return;
                                                      }
                                                      // Blok-düzeyinde çoklu
                                                      // seçim aktifken boş
                                                      // alana dokunmak seçimi
                                                      // temizler (bir bloğun
                                                      // ÜZERİNE dokunuş, bu
                                                      // Listener'a hiç ulaşmaz
                                                      // — bkz.
                                                      // _buildBulkSelectionOverlay,
                                                      // üstte olduğu için
                                                      // dokunuşu önce o alır).
                                                      if (_isBulkSelecting) {
                                                        _clearBulkSelection();
                                                        return;
                                                      }
                                                      // Kırpma modunda Listener, köşe sürüklemeyi yönetir
                                                      if (_cropImageId !=
                                                          null) {
                                                        _handleCropPointerDown(
                                                          event,
                                                          activeNote,
                                                        );
                                                        return; // Çizimi her koşulda engelle
                                                      }
                                                      if (_handleMathBlockPointerDown(
                                                        event,
                                                        activeNote,
                                                      )) {
                                                        return;
                                                      }
                                                      if (_handleImagePointerDown(
                                                        event,
                                                        activeNote,
                                                      )) {
                                                        return;
                                                      }
                                                      if (_handleTextObjectPointerDown(
                                                        event,
                                                        activeNote,
                                                      )) {
                                                        return;
                                                      }

                                                      if (event.kind ==
                                                          PointerDeviceKind
                                                              .touch) {
                                                        if (Platform
                                                                .isWindows &&
                                                            _activeTouchPointers
                                                                .isEmpty) {
                                                          // Tek parmak kaydırma
                                                          // başlıyor: bkz.
                                                          // _trackWindowsTouchVelocity.
                                                          _isWindowsTouchPan =
                                                              true;
                                                          _winTouchVelocityTracker =
                                                              VelocityTracker.withKind(
                                                                PointerDeviceKind
                                                                    .touch,
                                                              );
                                                          _winTouchVelocityTracker!
                                                              .addPosition(
                                                                event.timeStamp,
                                                                event.position,
                                                              );
                                                        }
                                                        _activeTouchPointers
                                                            .add(event.pointer);
                                                        if (_activeTouchPointers
                                                                .length >=
                                                            2) {
                                                          // İki parmak = pinch/
                                                          // zoom/kaydırma: tek
                                                          // parmakla devam eden
                                                          // olası bir çizim
                                                          // (dokunmatik çizim
                                                          // açıkken) burada iptal
                                                          // edilir ki
                                                          // InteractiveViewer'ın
                                                          // kendi pan/scale
                                                          // jesti sayfayı
                                                          // kaydırabilsin (bkz.
                                                          // panEnabled: !_isDrawing).
                                                          setState(() {
                                                            _multiTouchGesture =
                                                                true;
                                                            _isWindowsTouchPan =
                                                                false;
                                                            _winTouchVelocityTracker =
                                                                null;
                                                            _currentStroke =
                                                                null;
                                                            _isDrawing = false;
                                                          });
                                                          return;
                                                        }
                                                      }

                                                      if (event.kind ==
                                                              PointerDeviceKind
                                                                  .stylus ||
                                                          event.kind ==
                                                              PointerDeviceKind
                                                                  .invertedStylus) {
                                                        if (!_isStylusActive) {
                                                          setState(
                                                            () =>
                                                                _isStylusActive =
                                                                    true,
                                                          );
                                                        }
                                                      }

                                                      if (_isTextMode) {
                                                        // Metin aracındayken boş
                                                        // alana her dokunuş yeni
                                                        // satıra geçmeli: önce
                                                        // açık kalan metin/
                                                        // checklist satırı
                                                        // düzenlemesini kaydedip
                                                        // odağı bırak, sonra
                                                        // dokunulan konumda
                                                        // yeni kutuyu aç. Eskiden
                                                        // burada aktif bir
                                                        // düzenleme varsa dokunuş
                                                        // sessizce yok
                                                        // sayılıyordu — odak eski
                                                        // kutuda takılı kalıyor
                                                        // ve yeni satıra tıklamak
                                                        // hiçbir şey yapmıyordu.
                                                        _commitAnyActiveEdit(
                                                          activeNote,
                                                        );
                                                        _createNewText(
                                                          event.localPosition,
                                                          activeNote,
                                                        );
                                                        return;
                                                      }

                                                      if (_isChecklistMode) {
                                                        // Metin aracıyla aynı
                                                        // desen: checklist
                                                        // aracı da artık
                                                        // sayfanın herhangi bir
                                                        // satırına dokunularak
                                                        // yeni blok açabilir
                                                        // (eskiden yalnızca
                                                        // toolbar butonuyla
                                                        // sabit bir konuma
                                                        // ekleniyordu).
                                                        _commitAnyActiveEdit(
                                                          activeNote,
                                                        );
                                                        _createNewChecklist(
                                                          event.localPosition,
                                                          activeNote,
                                                        );
                                                        return;
                                                      }

                                                      if (_activeEditingTextId !=
                                                              null ||
                                                          _activeEditingChecklistId !=
                                                              null) {
                                                        return;
                                                      }
                                                      _onPointerDown(
                                                        event,
                                                        activeNote,
                                                      );
                                                    },
                                                    onPointerMove: (event) {
                                                      if (_cropImageId !=
                                                          null) {
                                                        _handleCropPointerMove(
                                                          event,
                                                          activeNote,
                                                        );
                                                        return;
                                                      }
                                                      if (_handleMathBlockPointerMove(
                                                        event,
                                                        activeNote,
                                                      )) {
                                                        return;
                                                      }
                                                      if (_handleImagePointerMove(
                                                        event,
                                                        activeNote,
                                                      )) {
                                                        return;
                                                      }
                                                      if (_handleTextObjectPointerMove(
                                                        event,
                                                        activeNote,
                                                      )) {
                                                        return;
                                                      }
                                                      if (_multiTouchGesture) {
                                                        return;
                                                      }
                                                      if (_isWindowsTouchPan &&
                                                          event.kind ==
                                                              PointerDeviceKind
                                                                  .touch) {
                                                        _trackWindowsTouchVelocity(
                                                          event,
                                                        );
                                                      }
                                                      if (!_shouldDraw(event)) {
                                                        return;
                                                      }
                                                      _onPointerMove(
                                                        event,
                                                        activeNote,
                                                      );
                                                    },
                                                    onPointerUp: (event) {
                                                      if (_cropImageId !=
                                                          null) {
                                                        _handleCropPointerUp(
                                                          event,
                                                        );
                                                        return;
                                                      }
                                                      final consumedMath =
                                                          _handleMathBlockPointerUp(
                                                            event,
                                                            activeNote,
                                                          );
                                                      final consumedImage =
                                                          _handleImagePointerUp(
                                                            event,
                                                            activeNote,
                                                          );
                                                      final consumedText =
                                                          _handleTextObjectPointerUp(
                                                            event,
                                                            activeNote,
                                                          );
                                                      if (event.kind ==
                                                          PointerDeviceKind
                                                              .touch) {
                                                        _activeTouchPointers
                                                            .remove(
                                                              event.pointer,
                                                            );
                                                        if (_activeTouchPointers
                                                            .isEmpty) {
                                                          _multiTouchGesture =
                                                              false;
                                                          // Parmak kaldırıldı:
                                                          // izleyiciyi temizle.
                                                          // InteractiveViewer'ın
                                                          // kendi fling animasyonu
                                                          // bu event ile aynı anda
                                                          // zaten son build'teki
                                                          // _winTouchFriction
                                                          // değerini kullanmış
                                                          // olacak; bu reset bir
                                                          // sonraki jest içindir.
                                                          _isWindowsTouchPan =
                                                              false;
                                                          _winTouchVelocityTracker =
                                                              null;
                                                          _winTouchFriction =
                                                              _kDefaultPanFriction;
                                                        }
                                                      } else if (event.kind ==
                                                              PointerDeviceKind
                                                                  .stylus ||
                                                          event.kind ==
                                                              PointerDeviceKind
                                                                  .invertedStylus) {
                                                        if (_isStylusActive) {
                                                          setState(
                                                            () =>
                                                                _isStylusActive =
                                                                    false,
                                                          );
                                                        }
                                                      }
                                                      if (consumedImage ||
                                                          consumedText ||
                                                          consumedMath ||
                                                          _multiTouchGesture) {
                                                        return;
                                                      }
                                                      _onPointerUp(
                                                        event,
                                                        activeNote,
                                                      );
                                                    },
                                                    onPointerCancel: (event) {
                                                      final consumedMath =
                                                          _handleMathBlockPointerUp(
                                                            event,
                                                            activeNote,
                                                          );
                                                      final consumedImage =
                                                          _handleImagePointerUp(
                                                            event,
                                                            activeNote,
                                                          );
                                                      final consumedText =
                                                          _handleTextObjectPointerUp(
                                                            event,
                                                            activeNote,
                                                          );
                                                      if (event.kind ==
                                                          PointerDeviceKind
                                                              .touch) {
                                                        _activeTouchPointers
                                                            .remove(
                                                              event.pointer,
                                                            );
                                                        if (_activeTouchPointers
                                                            .isEmpty) {
                                                          _multiTouchGesture =
                                                              false;
                                                          // Parmak kaldırıldı:
                                                          // izleyiciyi temizle.
                                                          // InteractiveViewer'ın
                                                          // kendi fling animasyonu
                                                          // bu event ile aynı anda
                                                          // zaten son build'teki
                                                          // _winTouchFriction
                                                          // değerini kullanmış
                                                          // olacak; bu reset bir
                                                          // sonraki jest içindir.
                                                          _isWindowsTouchPan =
                                                              false;
                                                          _winTouchVelocityTracker =
                                                              null;
                                                          _winTouchFriction =
                                                              _kDefaultPanFriction;
                                                        }
                                                      } else if (event.kind ==
                                                              PointerDeviceKind
                                                                  .stylus ||
                                                          event.kind ==
                                                              PointerDeviceKind
                                                                  .invertedStylus) {
                                                        if (_isStylusActive) {
                                                          setState(
                                                            () =>
                                                                _isStylusActive =
                                                                    false,
                                                          );
                                                        }
                                                      }
                                                      if (consumedImage ||
                                                          consumedText ||
                                                          consumedMath ||
                                                          _multiTouchGesture) {
                                                        return;
                                                      }
                                                      _onPointerUp(
                                                        event,
                                                        activeNote,
                                                      );
                                                    },
                                                    onPointerSignal: (event) {
                                                      if (Platform.isWindows &&
                                                          event
                                                              is PointerScrollEvent) {
                                                        final bool
                                                        isCtrlPressed =
                                                            HardwareKeyboard
                                                                .instance
                                                                .logicalKeysPressed
                                                                .contains(
                                                                  LogicalKeyboardKey
                                                                      .controlLeft,
                                                                ) ||
                                                            HardwareKeyboard
                                                                .instance
                                                                .logicalKeysPressed
                                                                .contains(
                                                                  LogicalKeyboardKey
                                                                      .controlRight,
                                                                );

                                                        if (!isCtrlPressed) {
                                                          final Matrix4
                                                          originalMatrix =
                                                              _transformationController
                                                                  .value
                                                                  .clone();
                                                          final double scale =
                                                              originalMatrix
                                                                  .entry(0, 0);
                                                          // Adjust scroll sensitivity. dy is often 100 per tick.
                                                          // We can multiply by a factor if needed, but 1.0 is standard.
                                                          final double dy =
                                                              event
                                                                  .scrollDelta
                                                                  .dy;

                                                          double canvasHeight =
                                                              1131.0 *
                                                              (_hasPdf
                                                                  ? _pdfPageCount
                                                                  : activeNote
                                                                        .pageCount);
                                                          if (!_hasPdf) {
                                                            final double
                                                            viewportWidth =
                                                                _viewportWidth;
                                                            final double
                                                            paperWidth =
                                                                (viewportWidth >=
                                                                    800)
                                                                ? viewportWidth
                                                                : 800.0;
                                                            final double
                                                            minScale =
                                                                viewportWidth /
                                                                paperWidth;
                                                            final double
                                                            minHeight =
                                                                _viewportHeight /
                                                                minScale;
                                                            if (canvasHeight <
                                                                minHeight) {
                                                              canvasHeight =
                                                                  minHeight;
                                                            }
                                                          }

                                                          final double
                                                          scaledHeight =
                                                              canvasHeight *
                                                              scale;
                                                          double normalMinTy =
                                                              _viewportHeight -
                                                              scaledHeight;
                                                          if (normalMinTy > 0) {
                                                            normalMinTy = 0;
                                                          }

                                                          // allow 300px unscaled bottom margin
                                                          final double minTy =
                                                              normalMinTy -
                                                              (300.0 * scale);

                                                          double ty =
                                                              originalMatrix
                                                                  .entry(1, 3);
                                                          double newTy =
                                                              ty - dy;

                                                          if (newTy > 0.0) {
                                                            newTy = 0.0;
                                                          }
                                                          if (newTy < minTy) {
                                                            newTy = minTy;
                                                          }

                                                          final Matrix4
                                                          desiredMatrix =
                                                              originalMatrix
                                                                  .clone()
                                                                ..setEntry(
                                                                  1,
                                                                  3,
                                                                  newTy,
                                                                );

                                                          // Try to consume it standardly
                                                          GestureBinding
                                                              .instance
                                                              .pointerSignalResolver
                                                              .register(
                                                                event,
                                                                (
                                                                  PointerSignalEvent
                                                                  e,
                                                                ) {},
                                                              );

                                                          // Force the correct matrix in a microtask.
                                                          // This ensures that even if InteractiveViewer ignores the resolver
                                                          // and applies a zoom synchronously, we overwrite it before the frame renders.
                                                          Future.microtask(() {
                                                            if (_transformationController
                                                                    .value !=
                                                                desiredMatrix) {
                                                              _transformationController
                                                                      .value =
                                                                  desiredMatrix;
                                                            }
                                                          });
                                                        }
                                                      }
                                                    },
                                                    child: Container(
                                                      key: _canvasKey,
                                                      color: Colors.transparent,
                                                      width: double.infinity,
                                                      height: double.infinity,
                                                      child: CustomPaint(
                                                        painter: CachedDrawingPainter(
                                                          pagePictures:
                                                              _pageStrokePictures,
                                                          pageCount: _hasPdf
                                                              ? _pdfPageCount
                                                              : activeNote
                                                                    .pageCount,
                                                          strokes: activeNote
                                                              .strokes,
                                                          currentStroke:
                                                              _currentStroke,
                                                          backgroundColor:
                                                              canvasBackgroundColor,
                                                          hasPdf: _hasPdf,
                                                          transformationController:
                                                              _transformationController,
                                                          viewportSize: Size(
                                                            _viewportWidth,
                                                            _viewportHeight,
                                                          ),
                                                          repaint:
                                                              _drawingRepaint,
                                                        ),
                                                      ),
                                                    ),
                                                  ),
                                                ), // GestureDetector (LongPress paste)
                                              ),
                                            ),

                                            // 3. Text Layer
                                            _buildTextOverlays(
                                              activeNote,
                                              canvasBackgroundColor,
                                              _hasPdf,
                                            ),
                                            // 3.1 Checklist Layer
                                            _buildChecklistOverlays(activeNote),
                                            // 3.1.1 "/" blok menüsünden eklenen Ayırıcı bloklar
                                            _buildDividerOverlays(activeNote),
                                            // 3.1.2 "/" blok menüsünden eklenen Katlanır liste bloklar
                                            _buildToggleOverlays(activeNote),
                                            // 3.1.3 "/" blok menüsünden eklenen Tablo bloklar
                                            _buildTableOverlays(activeNote),
                                            // 3.1.4 "/" blok menüsünden eklenen Kod bloğu bloklar
                                            _buildCodeBlockOverlays(activeNote),
                                            // 3.1.5 "/" blok menüsünden eklenen Yer işareti bloklar
                                            _buildBookmarkOverlays(activeNote),
                                            // 3.1.6 "/" blok menüsünden eklenen Gömülü içerik bloklar
                                            _buildEmbedOverlays(activeNote),
                                            // 3.1.7 "/" blok menüsünden eklenen Dosya eki bloklar
                                            _buildFileAttachmentOverlays(
                                              activeNote,
                                            ),
                                            // 3.2 Blok-düzeyinde çoklu seçim vurgusu
                                            _buildBulkSelectionOverlay(
                                              activeNote,
                                            ),
                                            // 3.3 PDF metin seçimi (satır bazlı, kopyalama için)
                                            _buildPdfTextSelectionOverlay(
                                              activeNote,
                                            ),
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),

                          // In-place Kırpma: Onayla / İptal butonları
                          if (_cropImageId != null)
                            Positioned(
                              bottom: 80,
                              right: 16,
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                crossAxisAlignment: CrossAxisAlignment.end,
                                children: [
                                  FloatingActionButton(
                                    heroTag: 'crop_confirm',
                                    backgroundColor: Colors.green,
                                    onPressed: () =>
                                        _confirmInPlaceCrop(activeNote),
                                    child: const Icon(
                                      Icons.check,
                                      color: Colors.white,
                                    ),
                                  ),
                                  const SizedBox(height: 12),
                                  FloatingActionButton.small(
                                    heroTag: 'crop_cancel',
                                    backgroundColor: Colors.red.shade700,
                                    onPressed: _cancelInPlaceCrop,
                                    child: const Icon(
                                      Icons.close,
                                      color: Colors.white,
                                    ),
                                  ),
                                ],
                              ),
                            ),

                          // VARDİYA RAPORU modu: yalnızca mobilde, notun sol alt
                          // köşesinde. Mod açıkken uygulama içi öneri çubuğu
                          // kapanır ve klavyenin kendi kelime tahminleri geri
                          // gelir (bkz. _refreshWordSuggestions ve metin
                          // kutusunun enableSuggestions ayarı). Klavye açıkken
                          // düğme gizlenir; yazarken tuvalin üstünü kapatmaz.
                          if (_isMobilePlatform && !_isKeyboardCurrentlyVisible)
                            Positioned(
                              left: 16,
                              bottom: 80,
                              child: _buildVardiyaRaporuModeButton(),
                            ),

                          // Pull-to-add Indicator
                          if (_pullStatus != "none")
                            Positioned(
                              bottom: 40,
                              left: 0,
                              right: 0,
                              child: Center(
                                child: AnimatedContainer(
                                  duration: const Duration(milliseconds: 200),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 24,
                                    vertical: 12,
                                  ),
                                  decoration: BoxDecoration(
                                    color: _pullStatus == "release"
                                        ? Colors.blueAccent
                                        : Colors.black54,
                                    borderRadius: BorderRadius.circular(30),
                                    boxShadow: const [
                                      BoxShadow(
                                        color: Colors.black26,
                                        blurRadius: 10,
                                        offset: Offset(0, 4),
                                      ),
                                    ],
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(
                                        _pullStatus == "release"
                                            ? Icons.check_circle_outline
                                            : Icons.arrow_downward,
                                        color: Colors.white,
                                        size: 24,
                                      ),
                                      const SizedBox(width: 12),
                                      Text(
                                        _pullStatus == "release"
                                            ? "Sayfa eklemek için bırakın"
                                            : "Yeni sayfa için kaydırın...",
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontWeight: FontWeight.bold,
                                          fontSize: 16,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),

                          // Aktif metin düzenleyici: ekran uzayında, InteractiveViewer
                          // transformunun dışında (bkz. _buildActiveTextEditorOverlay).
                          _buildActiveTextEditorOverlay(
                            activeNote,
                            canvasBackgroundColor,
                            _hasPdf,
                          ),
                          // "/" blok ekleme menüsü: aynı ekran-uzayı katmanı,
                          // aktif metin düzenleyicinin hemen üstünde (bkz.
                          // _buildSlashMenuOverlay).
                          _buildSlashMenuOverlay(activeNote),
                          _buildActiveChecklistEditorOverlay(activeNote),
                          _buildActiveToggleEditorOverlay(activeNote),
                          _buildActiveTableCellEditorOverlay(activeNote),
                          _buildActiveCodeBlockEditorOverlay(activeNote),
                          _buildActiveBookmarkEditorOverlay(activeNote),
                          _buildActiveEmbedEditorOverlay(activeNote),
                          _buildBulkSelectionActionBar(activeNote),
                          _buildPdfTextSelectionActionBar(activeNote),
                          _buildWordSuggestionBar(activeNote),

                          // Özel Kaydırma Çubuğu (Custom Scrollbar)
                          AnimatedBuilder(
                            animation: _transformationController,
                            builder: (context, child) {
                              final Matrix4 m = _transformationController.value;
                              final double scale = m.entry(0, 0);
                              final double ty = m.entry(1, 3);
                              final double scaledHeight = canvasHeight * scale;

                              if (scaledHeight <= _viewportHeight) {
                                return const SizedBox.shrink();
                              }

                              final double maxOffset =
                                  scaledHeight - _viewportHeight;
                              double currentOffset = -ty;
                              if (currentOffset < 0) currentOffset = 0;
                              if (currentOffset > maxOffset) {
                                currentOffset = maxOffset;
                              }

                              // Google Drive style fixed height thumb
                              final double thumbHeight = 48.0;
                              final double maxThumbTop =
                                  _viewportHeight - thumbHeight;
                              final double scrollRatio = maxOffset == 0
                                  ? 0
                                  : currentOffset / maxOffset;
                              final double thumbTop = scrollRatio * maxThumbTop;

                              int totalPages = _hasPdf
                                  ? _pdfPageCount
                                  : activeNote.pageCount;
                              if (totalPages < 1) totalPages = 1;
                              final double pageExtent =
                                  _kPdfCanvasPageHeight * scale;
                              final int currentPage =
                                  _currentPageIndexForOffset(
                                    currentOffset: currentOffset,
                                    pageExtent: pageExtent,
                                    maxOffset: maxOffset,
                                    totalPages: totalPages,
                                  ) +
                                  1;

                              return Positioned(
                                right: 0,
                                top: 0,
                                bottom: 0,
                                width: 120, // Badge + thumb için geniş alan
                                child: Stack(
                                  children: [
                                    // Dokunma (Touch) Alanı
                                    // Not: Bu alan dar tutulmalı — sayfanın sağ
                                    // kenarına yakın bir yere (örn. kelime
                                    // düzeltmek için imleci konumlandırmak)
                                    // dokunulduğunda yanlışlıkla scrollbar'ı
                                    // tetiklememesi için.
                                    Positioned(
                                      right: 0,
                                      top: 0,
                                      bottom: 0,
                                      width: 18,
                                      child: GestureDetector(
                                        behavior: HitTestBehavior.opaque,
                                        onVerticalDragUpdate: (details) {
                                          final double newThumbTop =
                                              thumbTop + details.delta.dy;
                                          double newScrollRatio =
                                              maxThumbTop > 0
                                              ? newThumbTop / maxThumbTop
                                              : 0;
                                          if (newScrollRatio < 0) {
                                            newScrollRatio = 0;
                                          }
                                          if (newScrollRatio > 1) {
                                            newScrollRatio = 1;
                                          }

                                          final double newOffset =
                                              newScrollRatio * maxOffset;
                                          final Matrix4 newMatrix =
                                              _transformationController.value
                                                  .clone();
                                          newMatrix.setEntry(1, 3, -newOffset);
                                          _transformationController.value =
                                              newMatrix;
                                        },
                                        onTapDown: (details) {
                                          double tapY =
                                              details.localPosition.dy;
                                          double newThumbTop =
                                              tapY - (thumbHeight / 2);
                                          double newScrollRatio =
                                              maxThumbTop > 0
                                              ? newThumbTop / maxThumbTop
                                              : 0;
                                          if (newScrollRatio < 0) {
                                            newScrollRatio = 0;
                                          }
                                          if (newScrollRatio > 1) {
                                            newScrollRatio = 1;
                                          }

                                          final double newOffset =
                                              newScrollRatio * maxOffset;
                                          final Matrix4 newMatrix =
                                              _transformationController.value
                                                  .clone();
                                          newMatrix.setEntry(1, 3, -newOffset);
                                          _transformationController.value =
                                              newMatrix;
                                        },
                                      ),
                                    ),
                                    // Görsel Thumb & Badge (Drive stili)
                                    Positioned(
                                      right: 0,
                                      top: thumbTop,
                                      child: IgnorePointer(
                                        child: Row(
                                          mainAxisAlignment:
                                              MainAxisAlignment.end,
                                          crossAxisAlignment:
                                              CrossAxisAlignment.center,
                                          children: [
                                            // Sayfa Badge
                                            Container(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                    horizontal: 12,
                                                    vertical: 8,
                                                  ),
                                              decoration: BoxDecoration(
                                                color: const Color(
                                                  0xFF303030,
                                                ).withValues(alpha: 0.9),
                                                borderRadius:
                                                    BorderRadius.circular(16),
                                              ),
                                              child: Text(
                                                '$currentPage / $totalPages',
                                                style: const TextStyle(
                                                  color: Colors.white,
                                                  fontSize: 13,
                                                  fontWeight: FontWeight.w600,
                                                  letterSpacing: 0.5,
                                                ),
                                              ),
                                            ),
                                            const SizedBox(width: 8),
                                            // Thumb (Yarım hap şeklinde)
                                            Container(
                                              width: 32,
                                              height: thumbHeight,
                                              decoration: BoxDecoration(
                                                color: const Color(
                                                  0xFF303030,
                                                ).withValues(alpha: 0.9),
                                                borderRadius:
                                                    const BorderRadius.only(
                                                      topLeft: Radius.circular(
                                                        24,
                                                      ),
                                                      bottomLeft:
                                                          Radius.circular(24),
                                                    ),
                                              ),
                                              child: const Center(
                                                child: Icon(
                                                  Icons.unfold_more,
                                                  color: Colors.white,
                                                  size: 20,
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              );
                            },
                          ),
                          if (_isSearchMode)
                            Positioned(
                              top: 16,
                              right: 16,
                              width: 350,
                              child: Material(
                                elevation: 4,
                                borderRadius: BorderRadius.circular(24),
                                color: Theme.of(
                                  context,
                                ).colorScheme.surfaceContainerHighest,
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 16,
                                    vertical: 8,
                                  ),
                                  child: Row(
                                    children: [
                                      const Icon(
                                        Icons.search,
                                        size: 20,
                                        color: Colors.grey,
                                      ),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        child: TextField(
                                          controller: _searchController,
                                          focusNode: _searchFocusNode,
                                          autofocus: true,
                                          contextMenuBuilder:
                                              buildEnlargedTextSelectionToolbar,
                                          textInputAction:
                                              TextInputAction.search,
                                          decoration: const InputDecoration(
                                            hintText: 'Search...',
                                            border: InputBorder.none,
                                            isDense: true,
                                          ),
                                          onChanged: (val) =>
                                              _scheduleSearch(val, activeNote),
                                          onSubmitted: (val) {
                                            _searchDebounce?.cancel();
                                            _performSearch(val, activeNote);
                                          },
                                        ),
                                      ),
                                      if (_isSearching) ...[
                                        const SizedBox(
                                          width: 16,
                                          height: 16,
                                          child: CircularProgressIndicator(
                                            strokeWidth: 2,
                                          ),
                                        ),
                                        const SizedBox(width: 6),
                                        Text(
                                          _searchPhase == 'ocr' ||
                                                  _isIndexingOcr
                                              ? 'OCR yapılıyor...'
                                              : _searchPhase == 'extracting'
                                              ? 'Metin çıkarılıyor...'
                                              : _searchPhase == 'driveCache'
                                              ? 'Bulut önbelleği kontrol ediliyor...'
                                              : 'Aranıyor...',
                                          style: const TextStyle(
                                            fontSize: 11,
                                            color: Colors.grey,
                                          ),
                                        ),
                                      ],
                                      if (!_isSearching &&
                                          _searchQuery.isNotEmpty)
                                        Text(
                                          '${_searchResults.isEmpty ? 0 : _currentSearchIndex + 1}/${_searchResults.length}',
                                          style: const TextStyle(fontSize: 12),
                                        ),
                                      IconButton(
                                        icon: const Icon(
                                          Icons.keyboard_arrow_up,
                                          size: 20,
                                        ),
                                        padding: EdgeInsets.zero,
                                        constraints: const BoxConstraints(),
                                        onPressed: _searchResults.isEmpty
                                            ? null
                                            : () {
                                                setState(() {
                                                  _currentSearchIndex =
                                                      (_currentSearchIndex -
                                                          1) %
                                                      _searchResults.length;
                                                  if (_currentSearchIndex < 0) {
                                                    _currentSearchIndex =
                                                        _searchResults.length -
                                                        1;
                                                  }
                                                  _jumpToSearchResult(
                                                    _currentSearchIndex,
                                                  );
                                                });
                                              },
                                      ),
                                      const SizedBox(width: 8),
                                      IconButton(
                                        icon: const Icon(
                                          Icons.keyboard_arrow_down,
                                          size: 20,
                                        ),
                                        padding: EdgeInsets.zero,
                                        constraints: const BoxConstraints(),
                                        onPressed: _searchResults.isEmpty
                                            ? null
                                            : () {
                                                setState(() {
                                                  _currentSearchIndex =
                                                      (_currentSearchIndex +
                                                          1) %
                                                      _searchResults.length;
                                                  _jumpToSearchResult(
                                                    _currentSearchIndex,
                                                  );
                                                });
                                              },
                                      ),
                                      const SizedBox(width: 8),
                                      IconButton(
                                        icon: const Icon(Icons.close, size: 20),
                                        padding: EdgeInsets.zero,
                                        constraints: const BoxConstraints(),
                                        onPressed: _closeSearch,
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          if (_ocrIndexing && !_isSearchMode)
                            Positioned(
                              top: 16,
                              right: 16,
                              child: _OcrProgressBadge(
                                done: _ocrDone,
                                total: _ocrTotal,
                                remaining: _ocrRemaining,
                              ),
                            ),
                        ],
                      );
                    },
                  ),
                ),
              ),
            ),
          ),
        ),
        if (!widget.isMinimal) ...[
          const Divider(height: 1),
          _buildBottomToolbar(activeNote, canvasBackgroundColor),
        ],
      ],
    );
  }

  /// Sayfadaki her metin kutusunu sabit [_kPageContentLeft]/[_kTextBoxWidth]
  /// içinde, kendi y/height'ında çizer. Madde 16: images ile aynı desen — bu
  /// katman tamamen [IgnorePointer]'dır, gerçek dokunma/seçim paylaşılan ham
  /// [Listener]'dan (`_handleTextObjectPointerDown/Move/Up`) yönetilir;
  /// burada kutu başına bir [GestureDetector] YOK. Kutu görünmez bir
  /// kenarlıkla (`Colors.transparent`) çizilir — sürükleme/boyutlandırma
  /// yok, dolayısıyla seçili durumda da gösterilecek bir kenarlık/tutamaç
  /// katmanı yok (bkz. requirements: "Görünmez Çerçeve", "Sabit Konum").
  Widget _buildTextOverlays(
    model.InknoteModel activeNote,
    Color canvasBackgroundColor,
    bool hasPdf,
  ) {
    final duplicateCodes = _duplicateCodesInNote(activeNote);
    final theme = Theme.of(context);
    return Positioned.fill(
      child: IgnorePointer(
        child: Stack(
          clipBehavior: Clip.none,
          children: activeNote.texts.expand((textData) {
            final isEditing = textData.id == _activeEditingTextId;
            // Düzenleme sırasında gerçek TextField, InteractiveViewer'ın
            // transform edilen alt ağacının DIŞINDA, ekran koordinatlarında
            // _buildActiveTextEditorOverlay tarafından çizilir (bkz. o metod).
            if (isEditing) return const [SizedBox.shrink()];

            final height = _effectiveTextHeight(textData);
            final badge = _textGutterBadge(textData);

            return [
              Positioned(
                left: _kPageContentLeft,
                top: textData.y,
                width: _kTextBoxWidth,
                height: height,
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    Container(
                      width: _kTextBoxWidth,
                      height: height,
                      padding: const EdgeInsets.symmetric(
                        horizontal: _kTextHorizontalPadding,
                        vertical: _kTextVerticalPadding,
                      ),
                      decoration: _textBoxDecoration(textData, theme),
                      child: Text.rich(
                        TextSpan(
                          children: _buildColoredTextSpans(
                            textData,
                            canvasBackgroundColor,
                            hasPdf,
                            duplicateCodes,
                          ),
                        ),
                        textScaler: _kCanvasTextScaler,
                        textHeightBehavior: const TextHeightBehavior(
                          applyHeightToFirstAscent: true,
                          applyHeightToLastDescent: true,
                        ),
                        strutStyle: StrutStyle(
                          fontFamily: kNoteFontFamily,
                          fontSize: _getVisualFontSize(textData.fontSize),
                          height: _kTextLineHeightMultiplier,
                          forceStrutHeight: true,
                        ),
                      ),
                    ),
                    ?badge,
                  ],
                ),
              ),
            ];
          }).toList(),
        ),
      ),
    );
  }

  /// Notun tüm metin kutuları ve checklist satırları arasında TOPLAMDA birden
  /// fazla yerde geçen bakım kodlarını (bkz. DuplicateCodeDetector) döndürür.
  /// Yalnızca VARDİYA RAPORU açıkken hesaplanır; kapalıyken boş küme döner ve
  /// hiçbir şey kırmızı gösterilmez.
  Set<String> _duplicateCodesInNote(model.InknoteModel note) {
    if (!ref.read(settingsProvider).isVardiyaRaporuEnabled) {
      return const <String>{};
    }
    final allTexts = <String>[
      for (final t in note.texts) t.text,
      for (final c in note.checklists)
        for (final r in c.rows) r.text,
    ];
    return DuplicateCodeDetector.findDuplicates(allTexts);
  }

  /// Sabit tek stilli bir metni, [duplicateCodes] ile eşleşen alt dizileri
  /// [_kDuplicateCodeColor] olacak şekilde bölen `TextSpan` listesi
  /// (checklist satırları için — bunların [TextData.colorRanges] gibi elle
  /// renklendirme özelliği yok, bkz. _buildColoredTextSpans).
  List<TextSpan> _buildDuplicateHighlightedSpans(
    String text,
    TextStyle style,
    Set<String> duplicateCodes,
  ) {
    final ranges = DuplicateCodeDetector.matchRangesIn(text, duplicateCodes);
    if (ranges.isEmpty) return [TextSpan(text: text, style: style)];
    final spans = <TextSpan>[];
    var cursor = 0;
    for (final r in ranges) {
      if (r.start > cursor) {
        spans.add(
          TextSpan(text: text.substring(cursor, r.start), style: style),
        );
      }
      spans.add(
        TextSpan(
          text: text.substring(r.start, r.end),
          style: style.copyWith(color: _kDuplicateCodeColor),
        ),
      );
      cursor = r.end;
    }
    if (cursor < text.length) {
      spans.add(TextSpan(text: text.substring(cursor), style: style));
    }
    return spans;
  }

  /// [TextData.colorValue] (ve karanlık arka planda siyah→beyaz tersine
  /// çevirme kuralı) tek bir karakter aralığı için uygulanır — hem tüm blok
  /// tek renkliyken hem de [TextColorRange] ile kısmen renklendirilmişken
  /// aynı kural geçerli olsun diye ortak yardımcı.
  Color _resolveRenderedTextColor(
    int colorValue,
    Color canvasBackgroundColor,
    bool hasPdf,
  ) {
    if (!hasPdf &&
        canvasBackgroundColor == Colors.black &&
        colorValue == Colors.black.toARGB32()) {
      return Colors.white;
    }
    return Color(colorValue);
  }

  /// Bir metin kutusunu, [TextData.colorRanges] ile boyanmış alt
  /// aralıklarını kendi renginde, kalanını [TextData.colorValue] ile
  /// gösterecek `TextSpan` listesine böler (bkz. requirements: "Seçili
  /// Metin Rengini Değiştirme"). [duplicateCodes] boş değilse, eşleşen
  /// mükerrer kod aralıkları (bkz. DuplicateCodeDetector) bu rengin ÜZERİNE
  /// geçerek [_kDuplicateCodeColor] ile çizilir — elle seçilmiş renk bile
  /// olsa, mükerrer kod uyarısı önceliklidir.
  List<TextSpan> _buildColoredTextSpans(
    model.TextData textData,
    Color canvasBackgroundColor,
    bool hasPdf,
    Set<String> duplicateCodes,
  ) {
    final baseStyle = TextStyle(
      fontFamily: kNoteFontFamily,
      fontWeight: textData.isBold ? FontWeight.bold : FontWeight.normal,
      fontStyle: textData.isItalic ? FontStyle.italic : FontStyle.normal,
      fontSize: _getVisualFontSize(textData.fontSize),
    );
    final text = textData.text;
    final baseColor = _resolveRenderedTextColor(
      textData.colorValue,
      canvasBackgroundColor,
      hasPdf,
    );
    final duplicateRanges = DuplicateCodeDetector.matchRangesIn(
      text,
      duplicateCodes,
    );
    if (text.isEmpty) {
      return [
        TextSpan(
          text: text,
          style: baseStyle.copyWith(color: baseColor),
        ),
      ];
    }
    if (textData.colorRanges.isEmpty && duplicateRanges.isEmpty) {
      return [
        TextSpan(
          text: text,
          style: baseStyle.copyWith(color: baseColor),
        ),
      ];
    }

    Color colorAt(int offset) {
      for (final r in textData.colorRanges) {
        if (offset >= r.start && offset < r.end) {
          return _resolveRenderedTextColor(
            r.colorValue,
            canvasBackgroundColor,
            hasPdf,
          );
        }
      }
      return baseColor;
    }

    bool isDuplicateAt(int offset) =>
        duplicateRanges.any((r) => offset >= r.start && offset < r.end);

    // Sınır noktaları: colorRanges + duplicateRanges sınırları (+ 0/uzunluk).
    // Her aralık, bu sınırlar arasında TEK bir renge sahiptir.
    final cuts = <int>{0, text.length};
    for (final r in textData.colorRanges) {
      cuts.add(r.start.clamp(0, text.length));
      cuts.add(r.end.clamp(0, text.length));
    }
    for (final r in duplicateRanges) {
      cuts.add(r.start);
      cuts.add(r.end);
    }
    final sortedCuts = cuts.toList()..sort();

    final spans = <TextSpan>[];
    for (var i = 0; i < sortedCuts.length - 1; i++) {
      final s = sortedCuts[i];
      final e = sortedCuts[i + 1];
      if (e <= s) continue;
      final color = isDuplicateAt(s) ? _kDuplicateCodeColor : colorAt(s);
      spans.add(
        TextSpan(
          text: text.substring(s, e),
          style: baseStyle.copyWith(color: color),
        ),
      );
    }
    if (spans.isEmpty) {
      spans.add(
        TextSpan(
          text: text,
          style: baseStyle.copyWith(color: baseColor),
        ),
      );
    }
    return spans;
  }

  /// Checklist bloklarını çizer: her satır (checkbox + wrap'li metin + sil) ve
  /// en altta boş "satır ekle" alanı. Düzenlenmekte olan blok burada GİZLENİR;
  /// yerine `_buildActiveChecklistEditorOverlay` ekran-uzayında tek bir metin
  /// kutusu olarak çizilir (bkz. o metodun dokümantasyonu).
  Widget _buildChecklistOverlays(model.InknoteModel activeNote) {
    final theme = Theme.of(context);
    final duplicateCodes = _duplicateCodesInNote(activeNote);
    return Positioned.fill(
      child: Stack(
        clipBehavior: Clip.none,
        children: activeNote.checklists.map((c) {
          if (c.id == _activeEditingChecklistId) {
            return const SizedBox.shrink();
          }
          final heights = _measureChecklistRowHeights(c);
          return Positioned(
            left: 0,
            right: 0,
            top: c.y,
            child: GestureDetector(
              // Uzun basınca blok silme menüsü
              onLongPress: () async {
                final confirm = await showDialog<bool>(
                  context: context,
                  builder: (ctx) => AlertDialog(
                    title: const Text('Yapılacaklar Listesi'),
                    content: const Text(
                      'Bu yapılacaklar listesini silmek istiyor musunuz?',
                    ),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.pop(ctx, false),
                        child: const Text('İptal'),
                      ),
                      TextButton(
                        onPressed: () => Navigator.pop(ctx, true),
                        child: Text(
                          'Sil',
                          style: TextStyle(color: theme.colorScheme.error),
                        ),
                      ),
                    ],
                  ),
                );
                if (confirm == true) {
                  _deleteChecklistBlock(activeNote, c.id);
                }
              },
              child: SizedBox(
                width: _kChecklistBlockWidth,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (var i = 0; i < c.rows.length; i++)
                      _buildChecklistRow(
                        activeNote,
                        c,
                        i,
                        heights[i],
                        theme,
                        duplicateCodes,
                      ),
                    // Samsung Notes tarzı boş alan: dokunmak listenin sonuna
                    // yeni bir satır ekler ve düzenlemeyi açar.
                    InkWell(
                      onTap: () => _addRowToChecklist(activeNote, c.id),
                      child: SizedBox(
                        height: _kChecklistFooterHeight,
                        child: Row(
                          children: [
                            SizedBox(
                              width: _kChecklistCheckboxWidth,
                              height: _kChecklistFooterHeight,
                              child: Center(
                                child: Icon(
                                  Icons.check_box_outline_blank,
                                  size: 20,
                                  color: theme.colorScheme.onSurfaceVariant
                                      .withValues(alpha: 0.35),
                                ),
                              ),
                            ),
                            const Expanded(child: SizedBox.shrink()),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        }).toList(),
      ),
    );
  }

  /// Görüntüdeki tek bir checklist satırı. [height] satırın wrap sonrası
  /// ölçülmüş yüksekliğidir; checkbox ve sil düğmesi ilk görsel satır hizasında
  /// durur, metin birden çok satıra kırılabilir.
  Widget _buildChecklistRow(
    model.InknoteModel activeNote,
    model.ChecklistData c,
    int index,
    double height,
    ThemeData theme,
    Set<String> duplicateCodes,
  ) {
    final row = c.rows[index];
    // Madde işaretli/numaralı listede "checked" anlamsızdır: çizgi/
    // soluklaştırma yok, checkbox yerine bir işaret gösterilir (bkz.
    // ChecklistData.isBulletList/isNumberedList).
    final showChecked = !c.isBulletList && !c.isNumberedList && row.checked;
    return SizedBox(
      height: height,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: _kChecklistCheckboxWidth,
            height: _kChecklistRowHeight,
            child: Center(
              child: c.isNumberedList
                  ? _buildNumberMarker(theme, index)
                  : c.isBulletList
                  ? _buildBulletMarker(theme)
                  : Checkbox(
                      value: row.checked,
                      shape: const RoundedRectangleBorder(
                        borderRadius: BorderRadius.zero,
                      ),
                      visualDensity: VisualDensity.standard,
                      materialTapTargetSize: MaterialTapTargetSize.padded,
                      onChanged: (_) =>
                          _toggleChecklistRow(activeNote, c.id, row.id),
                    ),
            ),
          ),
          Expanded(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => _startEditingChecklistAt(activeNote, c, index),
              child: Text.rich(
                TextSpan(
                  children: _buildDuplicateHighlightedSpans(
                    row.text.isEmpty ? ' ' : row.text,
                    _checklistTextStyle().copyWith(
                      decoration: showChecked
                          ? TextDecoration.lineThrough
                          : null,
                      decorationColor: theme.colorScheme.onSurfaceVariant,
                      color: showChecked
                          ? theme.colorScheme.onSurfaceVariant.withValues(
                              alpha: 0.5,
                            )
                          : theme.colorScheme.onSurface,
                    ),
                    duplicateCodes,
                  ),
                ),
                strutStyle: _checklistStrutStyle(),
                textScaler: _kCanvasTextScaler,
              ),
            ),
          ),
          GestureDetector(
            onTap: () => _deleteChecklistRow(activeNote, c.id, row.id),
            child: SizedBox(
              width: _kChecklistDeleteWidth,
              height: _kChecklistRowHeight,
              child: Icon(
                Icons.close,
                size: 16,
                color: theme.colorScheme.onSurfaceVariant.withValues(
                  alpha: 0.4,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// Madde işaretli liste (bkz. ChecklistData.isBulletList) satırı için
  /// checkbox yerine gösterilen sabit madde noktası.
  Widget _buildBulletMarker(ThemeData theme) {
    return Container(
      width: 6,
      height: 6,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: theme.colorScheme.onSurface,
      ),
    );
  }

  /// Numaralı liste (bkz. ChecklistData.isNumberedList) satırı için checkbox
  /// yerine gösterilen "1." biçimli sıra numarası.
  Widget _buildNumberMarker(ThemeData theme, int index) {
    return Text(
      '${index + 1}.',
      style: TextStyle(
        fontSize: 14,
        fontWeight: FontWeight.w600,
        color: theme.colorScheme.onSurface,
      ),
    );
  }

  /// `_transformationController`'ın güncel matrisiyle içerik-uzayı bir
  /// noktayı (örn. bir bloğun x/y'si) ekran-uzayına çevirir ve o anki
  /// ölçeği döndürür. Her `_buildActiveXxxEditorOverlay`'de tekrarlanan
  /// `final double scale = m.entry(0, 0); final screenPos =
  /// MatrixUtils.transformPoint(m, ...)` ikilisinin ortak yeri — davranış
  /// aynı, sadece 7 blok tipinde tekrarlanan kod tek yerden sağlanıyor.
  (double scale, Offset screenPos) _screenPosAndScale(
    Matrix4 m,
    Offset contentPos,
  ) => (m.entry(0, 0), MatrixUtils.transformPoint(m, contentPos));

  /// Aktif düzenlenen metin kutusu için TextField'ı, InteractiveViewer'ın
  /// zoom/pan transformunun DIŞINDA, ekran koordinatlarında çizer.
  ///
  /// Neden: TextField, InteractiveViewer'ın transform edilen alt ağacında
  /// yaşarsa, Flutter'ın kes/kopyala/yapıştır araç çubuğu ve seçim
  /// tutamaçlarının konum/boyut hesaplaması (RenderEditable.getTransformTo)
  /// ambient ölçekle çakışıyor — Android'de küçük/bozuk görünen ve
  /// tıklamaların isabet etmediği araç çubuğunun kök nedeni budur.
  /// Metni ekran uzayına taşımak bu hesaplamayı normale döndürür.
  Widget _buildActiveTextEditorOverlay(
    model.InknoteModel activeNote,
    Color canvasBackgroundColor,
    bool hasPdf,
  ) {
    if (_activeEditingTextId == null) return const SizedBox.shrink();

    final matches = activeNote.texts.where((t) => t.id == _activeEditingTextId);
    if (matches.isEmpty) return const SizedBox.shrink();
    final textData = matches.first;

    return AnimatedBuilder(
      animation: _transformationController,
      builder: (context, _) {
        final Matrix4 m = _transformationController.value;
        final (scale, screenPos) = _screenPosAndScale(
          m,
          Offset(_kPageContentLeft, textData.y),
        );

        final badge = _textGutterBadge(textData);
        return Positioned(
          left: screenPos.dx,
          top: screenPos.dy,
          child: Transform.scale(
            scale: scale,
            alignment: Alignment.topLeft,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                SizedBox(
                  width: _kTextBoxWidth,
                  child: TapRegion(
                    onTapOutside: (_) {
                      if (!_textFocusNode.hasFocus) return;
                      WidgetsBinding.instance.addPostFrameCallback((_) {
                        if (!mounted || _textFocusNode.hasFocus) return;
                        _commitActiveTextEdit(activeNote);
                      });
                    },
                    child: ValueListenableBuilder<TextEditingValue>(
                      valueListenable: _textController,
                      builder: (context, value, _) {
                        final editorHeight = _measureTextContentHeight(
                          text: value.text,
                          textData: textData,
                        );

                        // The editor is intentionally allowed to grow with the
                        // actual text. It is never clipped to the remaining
                        // viewport; _adjustForKeyboard() shifts the canvas instead.
                        return Container(
                          height: editorHeight,
                          padding: const EdgeInsets.symmetric(
                            horizontal: _kTextHorizontalPadding,
                            vertical: _kTextVerticalPadding,
                          ),
                          decoration: _activeTextEditorDecoration(
                            textData,
                            Theme.of(context),
                            canvasBackgroundColor,
                          ),
                          // MediaQuery override: bkz. _kCanvasTextScaler dokümanı —
                          // TextField'ın kendi textScaler parametresi yok, ambient
                          // MediaQuery'den miras alır; bu sarmalama olmadan ölçüm
                          // (_measureTextContentHeight) ve imleç takibi
                          // (_adjustForKeyboard) cihazın sistem yazı tipi
                          // ölçeğinde sapabilir.
                          child: Actions(
                            actions: {
                              CopySelectionTextIntent:
                                  CallbackAction<CopySelectionTextIntent>(
                                    onInvoke: (intent) =>
                                        _handleRichCopyOrCutIntent(
                                          activeNote,
                                          textData,
                                          intent,
                                        ),
                                  ),
                            },
                            child: MediaQuery(
                              data: MediaQuery.of(
                                context,
                              ).copyWith(textScaler: _kCanvasTextScaler),
                              child: TextField(
                                controller: _textController,
                                focusNode: _textFocusNode,
                                autofocus: true,
                                minLines: 1,
                                maxLines: null,
                                autocorrect: false,
                                // VARDİYA RAPORU modu açıkken klavyenin kendi
                                // kelime tahmin önizlemesi gösterilir; uygulama
                                // içi öneri çubuğu ise kapatılır (bkz.
                                // _refreshWordSuggestions). Mod kapalıyken
                                // klavye tahminleri kapalıdır ve önerileri
                                // uygulama çubuğu verir.
                                enableSuggestions: ref
                                    .read(settingsProvider)
                                    .isVardiyaRaporuEnabled,
                                // VARDİYA RAPORU açıkken yazılan harfler anında büyük harfe çevrilir.
                                // Harfleri klavye büyütür (tahmin çubuğu bozulmaz); formatter
                                // yalnızca kelime bittikten sonra kalan küçük harfleri düzeltir.
                                textCapitalization:
                                    ref
                                        .read(settingsProvider)
                                        .isVardiyaRaporuEnabled
                                    ? TextCapitalization.characters
                                    : TextCapitalization.none,
                                inputFormatters: [
                                  if (ref
                                      .read(settingsProvider)
                                      .isVardiyaRaporuEnabled)
                                    const TurkishUpperCaseFormatter(),
                                ],
                                keyboardType: TextInputType.multiline,
                                textAlignVertical: TextAlignVertical.top,
                                strutStyle: StrutStyle(
                                  fontFamily: kNoteFontFamily,
                                  fontSize: _getVisualFontSize(
                                    textData.fontSize,
                                  ),
                                  height: _kTextLineHeightMultiplier,
                                  forceStrutHeight: true,
                                ),
                                scrollPadding: EdgeInsets.zero,
                                selectionControls:
                                    EnlargedTextSelectionControls(),
                                contextMenuBuilder:
                                    (menuContext, editableTextState) =>
                                        _buildTextEditorContextMenu(
                                          menuContext,
                                          editableTextState,
                                          activeNote,
                                        ),
                                style: _noteTextStyle(textData).copyWith(
                                  color:
                                      (!hasPdf &&
                                          canvasBackgroundColor ==
                                              Colors.black &&
                                          textData.colorValue ==
                                              Colors.black.toARGB32())
                                      ? Colors.white
                                      : Color(textData.colorValue),
                                ),
                                decoration: const InputDecoration(
                                  border: InputBorder.none,
                                  isDense: true,
                                  contentPadding: EdgeInsets.zero,
                                ),
                                onChanged: (value) => _handleActiveTextChanged(
                                  activeNote,
                                  textData,
                                  value,
                                ),
                                onSubmitted: (_) =>
                                    _commitActiveTextEdit(activeNote),
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ),
                ?badge,
              ],
            ),
          ),
        );
      },
    );
  }

  /// Aktif metin kutusu için seçim araç çubuğu: standart Kes/Kopyala/
  /// Yapıştır/Tümünü Seç düğmelerine, bir seçim varken "Renk" düğmesi ekler
  /// (bkz. requirements: "Seçili Metin Rengini Değiştirme"). Araç çubuğu
  /// kök `Overlay`'e eklenir ve tuvalin zoom'undan etkilenmez (bkz.
  /// buildFixedSizeSelectionToolbar dokümantasyonu) — bu yüzden zoom'a göre
  /// boyut telafisi GEREKMEZ.
  Widget _buildTextEditorContextMenu(
    BuildContext context,
    EditableTextState editableTextState,
    model.InknoteModel activeNote,
  ) {
    final selection = editableTextState.textEditingValue.selection;
    final items = List<ContextMenuButtonItem>.of(
      editableTextState.contextMenuButtonItems,
    );
    // Kopyala: düz metnin yanında renk bilgisini de HTML olarak panoya yazar.
    for (var i = 0; i < items.length; i++) {
      if (items[i].type != ContextMenuButtonType.copy) continue;
      items[i] = ContextMenuButtonItem(
        type: ContextMenuButtonType.copy,
        onPressed: () {
          _copyActiveTextSelectionRich(
            activeNote,
            editableTextState.textEditingValue,
          );
          editableTextState.hideToolbar();
        },
      );
    }
    if (selection.isValid && !selection.isCollapsed) {
      items.add(
        ContextMenuButtonItem(
          label: 'Renk',
          onPressed: () {
            ContextMenuController.removeAny();
            _showTextColorPicker(activeNote, selection);
          },
        ),
      );
    }
    return buildFixedSizeSelectionToolbar(
      context,
      editableTextState.contextMenuAnchors,
      items,
    );
  }

  /// Seçili metin aralığına uygulanacak rengi sormak için küçük bir renk
  /// paleti gösterir — mevcut kalem renk seçici ile aynı görsel dil (bkz.
  /// _buildToolbar'daki "Renk Seç" diyaloğu).
  Future<void> _showTextColorPicker(
    model.InknoteModel activeNote,
    TextSelection selection,
  ) async {
    final selected = await showDialog<Color>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Metin Rengi'),
        content: Wrap(
          spacing: 12,
          runSpacing: 12,
          children: [..._colors, ...Colors.primaries].map((color) {
            return GestureDetector(
              onTap: () => Navigator.pop(dialogContext, color),
              child: Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(color: color, shape: BoxShape.circle),
              ),
            );
          }).toList(),
        ),
      ),
    );
    if (selected == null || !mounted) return;
    _applyColorToSelection(activeNote, selection, selected);
  }

  /// Seçili aralığı [color]'a boyar ve düzenlemeyi kapatır: canlı düzenleme
  /// alanı tek renkli düz metindir (bkz. TextField kısıtı — EditableText
  /// karışık renkli metni yerel olarak desteklemez), bu yüzden kullanıcının
  /// rengin uygulandığını HEMEN görebilmesi için düzenleme kapatılır ve
  /// `_buildTextOverlays`'teki zengin metin (Text.rich) gösterimine geçilir.
  void _applyColorToSelection(
    model.InknoteModel activeNote,
    TextSelection selection,
    Color color,
  ) {
    final id = _activeEditingTextId;
    if (id == null) return;
    final textData = activeNote.texts.where((t) => t.id == id).firstOrNull;
    if (textData == null) return;

    final oldRanges = textData.colorRanges
        .map(
          (r) => model.TextColorRange(
            start: r.start,
            end: r.end,
            colorValue: r.colorValue,
          ),
        )
        .toList();
    textData.setColorForRange(selection.start, selection.end, color.toARGB32());
    final newRanges = textData.colorRanges
        .map(
          (r) => model.TextColorRange(
            start: r.start,
            end: r.end,
            colorValue: r.colorValue,
          ),
        )
        .toList();

    ref
        .read(canvasHistoryProvider.notifier)
        .push(
          UndoableAction(
            undo: () => _setColorRanges(activeNote, id, oldRanges),
            redo: () => _setColorRanges(activeNote, id, newRanges),
          ),
        );

    _commitActiveTextEdit(activeNote);
  }

  void _setColorRanges(
    model.InknoteModel activeNote,
    String id,
    List<model.TextColorRange> ranges,
  ) {
    if (!mounted) return;
    final t = activeNote.texts.where((x) => x.id == id).firstOrNull;
    if (t == null) return;
    setState(() {
      t.colorRanges = ranges
          .map(
            (r) => model.TextColorRange(
              start: r.start,
              end: r.end,
              colorValue: r.colorValue,
            ),
          )
          .toList();
      activeNote.updatedAt = DateTime.now();
    });
    ref.read(notesProvider.notifier).updateNote(activeNote);
  }

  /// Düzenlenen checklist bloğunu ekran uzayında TEK bir çok satırlı metin
  /// kutusu olarak çizer — metin kutusuyla aynı sebep/desen (bkz.
  /// _buildActiveTextEditorOverlay): seçim araç çubuğu ambient canvas ölçeğiyle
  /// çakışmasın. Satır başındaki checkbox'lar ve sil düğmeleri, metnin her
  /// satırının (wrap sonrası) yüksekliğine göre yan kolonlarda hizalanır.
  Widget _buildActiveChecklistEditorOverlay(model.InknoteModel activeNote) {
    final checklistId = _activeEditingChecklistId;
    if (checklistId == null) return const SizedBox.shrink();
    final c = _findChecklist(activeNote, checklistId);
    if (c == null) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final localOffset = Offset(c.x, c.y);

    return AnimatedBuilder(
      animation: _transformationController,
      builder: (context, _) {
        final Matrix4 m = _transformationController.value;
        final (scale, screenPos) = _screenPosAndScale(m, localOffset);

        return Positioned(
          left: screenPos.dx,
          top: screenPos.dy,
          child: Transform.scale(
            scale: scale,
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: _kChecklistBlockWidth,
              child: TapRegion(
                onTapOutside: (_) {
                  if (!_checklistRowFocusNode.hasFocus) return;
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    if (!mounted || _checklistRowFocusNode.hasFocus) return;
                    _commitChecklistSession(activeNote);
                  });
                },
                child: ValueListenableBuilder<TextEditingValue>(
                  valueListenable: _checklistRowController,
                  builder: (context, value, _) {
                    final current = _findChecklist(activeNote, checklistId);
                    if (current == null) return const SizedBox.shrink();
                    final lineHeights = _measureChecklistTextHeights(
                      value.text,
                    );
                    final rows = current.rows;
                    return Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // Sol kolon: satır işaretleri
                        Column(
                          children: [
                            for (var i = 0; i < lineHeights.length; i++)
                              SizedBox(
                                width: _kChecklistCheckboxWidth,
                                height: lineHeights[i],
                                child: Align(
                                  alignment: Alignment.topCenter,
                                  child: SizedBox(
                                    width: _kChecklistCheckboxWidth,
                                    height: _kChecklistRowHeight,
                                    child: Center(
                                      child: current.isNumberedList
                                          ? _buildNumberMarker(theme, i)
                                          : current.isBulletList
                                          ? _buildBulletMarker(theme)
                                          : Checkbox(
                                              value:
                                                  i < rows.length &&
                                                  rows[i].checked,
                                              shape:
                                                  const RoundedRectangleBorder(
                                                    borderRadius:
                                                        BorderRadius.zero,
                                                  ),
                                              visualDensity:
                                                  VisualDensity.standard,
                                              materialTapTargetSize:
                                                  MaterialTapTargetSize.padded,
                                              onChanged: i < rows.length
                                                  ? (_) =>
                                                        _toggleChecklistRowInSession(
                                                          activeNote,
                                                          i,
                                                        )
                                                  : null,
                                            ),
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                        // Orta: tek çok satırlı metin kutusu
                        Expanded(
                          child: Focus(
                            canRequestFocus: false,
                            skipTraversal: true,
                            // Metin tamamen boşken Backspace bloğu siler; dolu
                            // metinde Backspace normal silmedir ve satırları birleştirir.
                            onKeyEvent: (node, event) {
                              if (event is! KeyDownEvent &&
                                  event is! KeyRepeatEvent) {
                                return KeyEventResult.ignored;
                              }
                              if (event.logicalKey !=
                                  LogicalKeyboardKey.backspace) {
                                return KeyEventResult.ignored;
                              }
                              if (_checklistRowController.text.isNotEmpty) {
                                return KeyEventResult.ignored;
                              }
                              _deleteChecklistBlock(activeNote, checklistId);
                              return KeyEventResult.handled;
                            },
                            // MediaQuery override: TextField kendi textScaler
                            // parametresine sahip değil, ambient MediaQuery'den
                            // miras alır — bu yüzden sarmalamak, ölçüm
                            // TextPainter'ı ve görüntü Text'leriyle aynı sabit
                            // ölçeği (_kCanvasTextScaler) garanti etmenin tek
                            // yolu (bkz. o sabitin dokümantasyonu).
                            child: MediaQuery(
                              data: MediaQuery.of(
                                context,
                              ).copyWith(textScaler: _kCanvasTextScaler),
                              child: TextField(
                                controller: _checklistRowController,
                                focusNode: _checklistRowFocusNode,
                                autofocus: true,
                                minLines: 1,
                                maxLines: null,
                                keyboardType: TextInputType.multiline,
                                // Bkz. ana metin kutusu TextField'ındaki aynı ayarın
                                // yorumu: otomatik düzeltme composing bölgesi Backspace'i
                                // yutabiliyor.
                                autocorrect: false,
                                // Bkz. ana metin kutusu TextField'ındaki aynı ayarın
                                // yorumu: VARDİYA RAPORU modu açıkken klavyenin
                                // kendi kelime tahminleri gösterilir.
                                enableSuggestions: ref
                                    .read(settingsProvider)
                                    .isVardiyaRaporuEnabled,
                                textCapitalization:
                                    ref
                                        .read(settingsProvider)
                                        .isVardiyaRaporuEnabled
                                    ? TextCapitalization.characters
                                    : TextCapitalization.none,
                                inputFormatters: [
                                  if (ref
                                      .read(settingsProvider)
                                      .isVardiyaRaporuEnabled)
                                    const TurkishUpperCaseFormatter(),
                                ],
                                textAlignVertical: TextAlignVertical.top,
                                scrollPadding: EdgeInsets.zero,
                                strutStyle: _checklistStrutStyle(),
                                style: _checklistTextStyle().copyWith(
                                  color: theme.colorScheme.onSurface,
                                ),
                                selectionControls:
                                    EnlargedTextSelectionControls(),
                                contextMenuBuilder:
                                    buildEnlargedTextSelectionToolbar,
                                decoration: const InputDecoration(
                                  border: InputBorder.none,
                                  isDense: true,
                                  contentPadding: EdgeInsets.zero,
                                ),
                              ),
                            ),
                          ),
                        ),
                        // Sağ kolon: satır silme düğmeleri
                        Column(
                          children: [
                            for (var i = 0; i < lineHeights.length; i++)
                              SizedBox(
                                width: _kChecklistDeleteWidth,
                                height: lineHeights[i],
                                child: Align(
                                  alignment: Alignment.topCenter,
                                  child: SizedBox(
                                    height: _kChecklistRowHeight,
                                    child: Center(
                                      child: GestureDetector(
                                        onTap: () => _removeLineInSession(i),
                                        child: Icon(
                                          Icons.close,
                                          size: 16,
                                          color: theme
                                              .colorScheme
                                              .onSurfaceVariant
                                              .withValues(alpha: 0.4),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ],
                    );
                  },
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  void _commitActiveTextEdit(model.InknoteModel activeNote) {
    _hideWordSuggestions();
    _closeSlashMenu();
    if (_activeEditingTextId == null) return;
    try {
      final id = _activeEditingTextId!;
      final currentText = activeNote.texts.firstWhere((t) => t.id == id);
      final isFreshlyCreated = _newlyCreatedTextId == id;
      final oldValue = currentText.text;
      final newValue = _textController.text;

      if (newValue.trim().isEmpty) {
        activeNote.texts.remove(currentText);
        if (isFreshlyCreated) {
          // Hiç içerik girilmeden vazgeçildi: create action'ı da history'den
          // kaldır, undo/redo'da anlamsız bir "hayalet kutu" bırakmasın.
          ref.read(canvasHistoryProvider.notifier).cancelIfLast(id);
        } else {
          ref
              .read(canvasHistoryProvider.notifier)
              .push(
                UndoableAction(
                  undo: () {
                    currentText.text = oldValue;
                    _reinsertText(activeNote, currentText);
                  },
                  redo: () => _removeTextById(activeNote, currentText),
                ),
              );
        }
      } else {
        final oldHeight = _effectiveTextHeight(currentText);
        currentText.text = newValue;
        final newHeight = _requiredTextHeight(currentText);
        currentText.height = newHeight;
        _shiftBlocksBelow(activeNote, currentText.y, newHeight - oldHeight);
        if (oldValue != newValue && currentText.colorRanges.isNotEmpty) {
          // İçerik değiştiyse eski renk aralıklarının karakter konumları
          // (ekleme/silme offset'leri kaydırdığı için) artık yanlış kelimeleri
          // işaret ediyor olabilir — yanlış boyamaktansa temiz başlanır.
          currentText.colorRanges = [];
        }
        if (!isFreshlyCreated && oldValue != newValue) {
          ref
              .read(canvasHistoryProvider.notifier)
              .push(
                UndoableAction(
                  undo: () => _setTextValue(activeNote, id, oldValue),
                  redo: () => _setTextValue(activeNote, id, newValue),
                ),
              );
        }
      }

      _restoreKeyboardShiftIfNeeded();
      setState(() {
        _activeEditingTextId = null;
        _newlyCreatedTextId = null;
        activeNote.updatedAt = DateTime.now();
      });
      ref.read(notesProvider.notifier).updateNote(activeNote);
    } catch (_) {}
  }

  void _removeTextById(model.InknoteModel activeNote, model.TextData text) {
    if (!mounted) return;
    setState(() {
      activeNote.texts.removeWhere((t) => t.id == text.id);
      if (_activeEditingTextId == text.id) _activeEditingTextId = null;
      if (_selectedTextObjectId == text.id) _selectedTextObjectId = null;
      activeNote.updatedAt = DateTime.now();
    });
    ref.read(notesProvider.notifier).updateNote(activeNote);
  }

  /// Seçili (move mode'daki, düzenlenmeyen) tek bir metin kutusunu Delete/
  /// Backspace ile siler — madde 11'de eklenen resize/taşıma yeteneğinin
  /// doğal tamamlayıcısı: fare/klavye kullanıcıları için toplu seçime
  /// girmeden tek bir kutuyu kaldırabilme (bkz. _deleteSelectedBlocks, bu
  /// aynı undo/redo şeklini tek bir nesne için kullanır).
  void _deleteSelectedTextObject(model.InknoteModel activeNote) {
    final id = _selectedTextObjectId;
    if (id == null) return;
    final text = activeNote.texts.where((t) => t.id == id).firstOrNull;
    if (text == null) return;
    _removeTextById(activeNote, text);
    ref
        .read(canvasHistoryProvider.notifier)
        .push(
          UndoableAction(
            undo: () => _reinsertText(activeNote, text),
            redo: () => _removeTextById(activeNote, text),
          ),
        );
  }

  void _reinsertText(model.InknoteModel activeNote, model.TextData text) {
    if (!mounted) return;
    setState(() {
      if (!activeNote.texts.any((t) => t.id == text.id)) {
        activeNote.texts.add(text);
      }
      activeNote.updatedAt = DateTime.now();
    });
    ref.read(notesProvider.notifier).updateNote(activeNote);
  }

  /// Backspace/Delete basılı tutulunca (bkz. _deleteAllHoldTimer) sayfadaki
  /// TÜM metin kutularını tek bir undo/redo adımıyla siler — checklist
  /// blokları kasıtlı olarak etkilenmez (kullanıcı talebi yalnızca "metin
  /// kutuları" içindi).
  void _deleteAllTextsOnPage(model.InknoteModel activeNote) {
    if (activeNote.texts.isEmpty) return;
    final deleted = List<model.TextData>.of(activeNote.texts);
    _removeAllTexts(activeNote, deleted);
    ref
        .read(canvasHistoryProvider.notifier)
        .push(
          UndoableAction(
            undo: () => _reinsertAllTexts(activeNote, deleted),
            redo: () => _removeAllTexts(activeNote, deleted),
          ),
        );
  }

  void _removeAllTexts(
    model.InknoteModel activeNote,
    List<model.TextData> texts,
  ) {
    if (!mounted) return;
    final ids = texts.map((t) => t.id).toSet();
    setState(() {
      activeNote.texts.removeWhere((t) => ids.contains(t.id));
      if (ids.contains(_activeEditingTextId)) _activeEditingTextId = null;
      if (ids.contains(_selectedTextObjectId)) _selectedTextObjectId = null;
      activeNote.updatedAt = DateTime.now();
    });
    ref.read(notesProvider.notifier).updateNote(activeNote);
  }

  void _reinsertAllTexts(
    model.InknoteModel activeNote,
    List<model.TextData> texts,
  ) {
    if (!mounted) return;
    setState(() {
      for (final text in texts) {
        if (!activeNote.texts.any((t) => t.id == text.id)) {
          activeNote.texts.add(text);
        }
      }
      activeNote.updatedAt = DateTime.now();
    });
    ref.read(notesProvider.notifier).updateNote(activeNote);
  }

  void _setTextValue(model.InknoteModel activeNote, String id, String value) {
    if (!mounted) return;
    final match = activeNote.texts.where((t) => t.id == id).firstOrNull;
    if (match == null) return;
    setState(() {
      final oldHeight = _effectiveTextHeight(match);
      match.text = value;
      final newHeight = _requiredTextHeight(match);
      match.height = newHeight;
      _shiftBlocksBelow(activeNote, match.y, newHeight - oldHeight);
      activeNote.updatedAt = DateTime.now();
    });
    ref.read(notesProvider.notifier).updateNote(activeNote);
  }

  TextStyle _noteTextStyle(model.TextData t) {
    return TextStyle(
      fontFamily: kNoteFontFamily,
      fontWeight: t.isBold ? FontWeight.bold : FontWeight.normal,
      fontStyle: t.isItalic ? FontStyle.italic : FontStyle.normal,
      fontSize: _getVisualFontSize(t.fontSize),
      height: _kTextLineHeightMultiplier,
    );
  }

  double _measureTextContentHeight({
    required String text,
    required model.TextData textData,
  }) {
    final painter =
        TextPainter(
          text: TextSpan(
            text: text.isEmpty ? ' ' : text,
            style: _noteTextStyle(textData),
          ),
          textDirection: TextDirection.ltr,
          textScaler: _kCanvasTextScaler,
          textHeightBehavior: const TextHeightBehavior(
            applyHeightToFirstAscent: true,
            applyHeightToLastDescent: true,
          ),
          strutStyle: StrutStyle(
            fontFamily: kNoteFontFamily,
            fontSize: _getVisualFontSize(textData.fontSize),
            height: _kTextLineHeightMultiplier,
            forceStrutHeight: true,
          ),
        )..layout(
          maxWidth: (_kTextBoxWidth - 2 * _kTextHorizontalPadding).clamp(
            1.0,
            double.infinity,
          ),
        );

    return math.max(
      _kLineHeight - 4.0,
      painter.height + 2 * _kTextVerticalPadding,
    );
  }

  double _requiredTextHeight(model.TextData t) {
    return _measureTextContentHeight(text: t.text, textData: t);
  }

  /// Alıntı/Not kutusu (bkz. TextData.isQuote/calloutEmoji) için dekorasyon.
  /// Kasıtlı olarak metnin SARMALAMA GENİŞLİĞİNİ hiç değiştirmez — bu yüzden
  /// _measureTextContentHeight/_textCaretLocalOffset (ve bunlara bağlı
  /// _adjustForKeyboard ile "/" blok menüsü konumlandırması) HİÇ etkilenmez.
  /// Not kutusu emoji'si bu yüzden kutunun içinde değil, solundaki boşlukta
  /// ayrı bir rozet olarak çizilir (bkz. _textGutterBadge).
  BoxDecoration _textBoxDecoration(model.TextData t, ThemeData theme) {
    if (t.calloutEmoji != null) {
      return BoxDecoration(
        color: theme.colorScheme.secondaryContainer.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(6),
      );
    }
    if (t.isQuote) {
      return BoxDecoration(
        border: Border(
          left: BorderSide(color: theme.colorScheme.primary, width: 3),
        ),
      );
    }
    return const BoxDecoration(
      border: Border.fromBorderSide(BorderSide(color: Colors.transparent)),
    );
  }

  /// _textBoxDecoration ile aynı görsel, ama aktif düzenleyici katmanında
  /// (bkz. _buildActiveTextEditorOverlay) kutunun TÜM alanını dokunulabilir
  /// tutan neredeyse-saydam dolgu rengini (eskiden burada her zaman vardı)
  /// quote/callout olmayan durumda korur — aksi hâlde düz metin kutularının
  /// mevcut dokunma davranışı bozulurdu.
  BoxDecoration _activeTextEditorDecoration(
    model.TextData t,
    ThemeData theme,
    Color canvasBackgroundColor,
  ) {
    if (t.calloutEmoji != null) {
      return BoxDecoration(
        color: theme.colorScheme.secondaryContainer.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(6),
      );
    }
    if (t.isQuote) {
      return BoxDecoration(
        color: canvasBackgroundColor.withValues(alpha: 0.001),
        border: Border(
          left: BorderSide(color: theme.colorScheme.primary, width: 3),
        ),
      );
    }
    return BoxDecoration(color: canvasBackgroundColor.withValues(alpha: 0.001));
  }

  /// Not kutusu emoji rozetini, metin kutusunun SOLUNDAKİ boşluğa (0 ile
  /// _kPageContentLeft arasına) çizer — bkz. _textBoxDecoration dokümanı.
  Widget? _textGutterBadge(model.TextData t) {
    if (t.calloutEmoji == null) return null;
    return Positioned(
      left: -20,
      top: _kTextVerticalPadding - 2,
      child: Text(t.calloutEmoji!, style: const TextStyle(fontSize: 16)),
    );
  }

  void _setTextEditorValue(
    String text, {
    bool placeCaretAtEnd = true,
    int? caretOffset,
  }) {
    final offset =
        caretOffset?.clamp(0, text.length) ??
        (placeCaretAtEnd ? text.length : 0);
    _textController.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: offset),
      composing: TextRange.empty,
    );
  }

  /// Bir metin kutusuna dokunulan/tıklanan ekran-uzayı konumunu, o kutunun
  /// gerçek render stiliyle (bkz. _noteTextStyle) ölçüp en yakın karakter
  /// ofsetine çevirir — düzenlemeye geçerken imleç her zaman metnin SONUNA
  /// değil, kullanıcının parmağını/işaretçisini bıraktığı noktaya gider.
  int _caretOffsetForTapOnText(model.TextData t, Offset localPos) {
    final text = t.text;
    if (text.isEmpty) return 0;
    final withinText =
        localPos -
        Offset(
          _kPageContentLeft + _kTextHorizontalPadding,
          t.y + _kTextVerticalPadding,
        );
    final painter =
        TextPainter(
          text: TextSpan(text: text, style: _noteTextStyle(t)),
          textDirection: TextDirection.ltr,
          textScaler: _kCanvasTextScaler,
        )..layout(
          maxWidth: (_kTextBoxWidth - 2 * _kTextHorizontalPadding).clamp(
            1.0,
            double.infinity,
          ),
        );
    final position = painter.getPositionForOffset(withinText);
    return position.offset.clamp(0, text.length);
  }

  /// Modelde gerçek font boyutu 12 pt (Calibri 12) olarak saklanır.
  /// 800px genişliğindeki sanal tuvalde ve mobil ekran ölçeklemesinde
  /// metnin rahat ve belirgin okunabilmesi için görsel tasarım boyutu ölçeklendirilir.
  double _getVisualFontSize(double modelFontSize) {
    // Eskiden 14pt üstü her değer düz 36px'e sabitlenirdi (bu dal hiçbir
    // zaman tetiklenmiyordu — mevcut notların fontSize'ı her zaman 12.0'dır).
    // Başlık ön ayarları (bkz. _kHeadingFontSizePresets) artık gerçekten
    // büyük render edilsin diye ölçek her değerde doğrusal uygulanır.
    return modelFontSize * 3.0;
  }

  void _focusTextNode() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _textFocusNode.requestFocus();
    });
    // Klavye zaten açıkken bir kutudan diğerine odak geçişi didChangeMetrics'i
    // hiç tetiklemez (bkz. _scheduleKeyboardVisibilityCheck dokümanı) — bu
    // yüzden klavye ZATEN açıksa burada da açıkça kontrol edilir. Klavye
    // henüz kapalıysa (yeni açılıyorsa) bu kasıtlı olarak atlanır: o geçişi
    // zaten didChangeMetrics, tam da bu testteki gibi "imlecin satırı hâlâ
    // görünürdeyse kaydırma" ayrımını doğru yaparak yönetir — burada erkenden
    // (klavye henüz açılmadan, _viewportHeight hâlâ eski/tam boyuttayken)
    // tekrar bir kontrol çalıştırmak o hesaplamayla çakışıp yanlış bir
    // kaydırmayı tetikleyebilir.
    if (_isKeyboardCurrentlyVisible) _scheduleKeyboardVisibilityCheck();
  }

  /// Verilen ham dokunma konumunu geçerli sayfanın satır ızgarasına oturtur:
  /// Y en yakın satıra snap edilir, X her zaman sayfa içerik hizasına
  /// sabitlenir. Hem YENİ CHECKLIST bloğu hem YENİ METİN KUTUSU oluştururken
  /// kullanılır (bkz. _createNewChecklist, _createNewText) — kullanıcı
  /// sayfanın ortasına serbestçe dokunup oraya yazmaya başlayamaz, giriş
  /// noktası her zaman bir satır başına sabitlenir.
  Offset _snapToLineStart(Offset tap, model.InknoteModel activeNote) {
    final maxPageIndex = (_hasPdf ? _pdfPageCount : activeNote.pageCount) - 1;
    var pageIndex = (tap.dy / _kPdfCanvasPageHeight).floor();
    if (pageIndex < 0) pageIndex = 0;
    if (pageIndex > maxPageIndex) pageIndex = maxPageIndex;
    final pageTop = pageIndex * _kPdfCanvasPageHeight;

    final maxWithinPage = _kPdfCanvasPageHeight - _kLineHeight;
    final withinPage = (tap.dy - pageTop).clamp(
      0.0,
      maxWithinPage > 0 ? maxWithinPage : 0.0,
    );
    final lineIndex = (withinPage / _kLineHeight).round();
    final snappedY = pageTop + lineIndex * _kLineHeight;
    return Offset(_kPageContentLeft, snappedY);
  }

  /// Bir metin kutusunun gerçek render yüksekliği. Ölçüm, editörde kullanılan
  /// TextStyle + strut + ascent/descent kurallarıyla aynı olduğu için çok
  /// satırlı metinlerde alt satırın alt kısmı artık kırpılmaz.
  double _effectiveTextHeight(model.TextData t) {
    return math.max(t.height, _requiredTextHeight(t));
  }

  /// Mevcut bir metin kutusunun GERÇEK render edilmiş alanı (checklist
  /// oluşturma sırasındaki çakışma kontrolü için kullanılır — bkz.
  /// _findFreeSpot). Kutu her zaman [_kPageContentLeft]'te başlar.
  Rect _measureTextBounds(model.TextData t) {
    return Rect.fromLTWH(
      _kPageContentLeft,
      t.y,
      _kTextBoxWidth,
      _effectiveTextHeight(t),
    );
  }

  /// Bir metin kutusunun yüksekliği değiştiğinde (yazarken satır sayısı
  /// artıp azaldıkça, veya font/başlık boyutu değiştiğinde), [aboveY]'nin
  /// (değişen kutunun KENDİ y'si) altındaki TÜM blokları aynı miktarda aşağı
  /// (büyürken) ya da yukarı (küçülürken) kaydırır. Sayfa, her biri
  /// [_kPageContentLeft]'te başlayan tam genişlikte bloklardan oluşan tek
  /// sütunlu bir akış olduğundan (bkz. TextData/_kTextBoxWidth dokümanı),
  /// bu basit dikey kaydırma yeterli — aksi hâlde büyüyen bir kutu bir
  /// sonraki bloğun üstüne biniyordu (bkz. kullanıcı raporu: "farklı
  /// satırlardaki veriler düzenleme esnasında iç içe girebiliyor").
  void _shiftBlocksBelow(model.InknoteModel note, double aboveY, double delta) {
    if (delta == 0) return;
    const eps = 0.5;
    for (final t in note.texts) {
      if (t.y > aboveY + eps) t.y += delta;
    }
    for (final c in note.checklists) {
      if (c.y > aboveY + eps) c.y += delta;
    }
    for (final d in note.dividers) {
      if (d.y > aboveY + eps) d.y += delta;
    }
    for (final tg in note.toggles) {
      if (tg.y > aboveY + eps) tg.y += delta;
    }
    for (final tb in note.tables) {
      if (tb.y > aboveY + eps) tb.y += delta;
    }
    for (final cb in note.codeBlocks) {
      if (cb.y > aboveY + eps) cb.y += delta;
    }
    for (final bm in note.bookmarks) {
      if (bm.y > aboveY + eps) bm.y += delta;
    }
    for (final em in note.embeds) {
      if (em.y > aboveY + eps) em.y += delta;
    }
    for (final fa in note.fileAttachments) {
      if (fa.y > aboveY + eps) fa.y += delta;
    }
    for (final img in note.images) {
      if (img.y > aboveY + eps) img.y += delta;
    }
    for (final mb in note.mathBlocks) {
      if (mb.y > aboveY + eps) mb.y += delta;
    }
  }

  Rect _measureMathBlockBounds(model.MathBlockData m) =>
      Rect.fromLTWH(m.x, m.y, m.width, m.height);

  Rect _measureDividerBounds(model.DividerData d) {
    return Rect.fromLTWH(
      _kPageContentLeft,
      d.y,
      _kTextBoxWidth,
      _kDividerHeight,
    );
  }

  /// Checklist metninin yazı stili. Düzenleyici (TextField), görüntü (Text) ve
  /// ölçüm (TextPainter) AYNI stil ve strut'ı kullanır; böylece satır
  /// kırılmaları ve yükseklikler üçünde birebir aynı olur. Her görsel satır
  /// [_kChecklistRowHeight] yüksekliğindedir (forceStrutHeight).
  double get _checklistFontSize => _getVisualFontSize(12.0);

  TextStyle _checklistTextStyle() => TextStyle(
    fontFamily: kNoteFontFamily,
    fontSize: _checklistFontSize,
    height: _kChecklistRowHeight / _checklistFontSize,
  );

  StrutStyle _checklistStrutStyle() => StrutStyle(
    fontFamily: kNoteFontFamily,
    fontSize: _checklistFontSize,
    height: _kChecklistRowHeight / _checklistFontSize,
    forceStrutHeight: true,
  );

  /// Tek bir metnin wrap sonrası kaç görsel satıra kırıldığı.
  int _checklistWrappedLineCount(String text) {
    final painter = TextPainter(
      text: TextSpan(
        text: text.isEmpty ? ' ' : text,
        style: _checklistTextStyle(),
      ),
      textDirection: TextDirection.ltr,
      strutStyle: _checklistStrutStyle(),
      textScaler: _kCanvasTextScaler,
    )..layout(maxWidth: _kChecklistTextWidth);
    return math.max(1, painter.computeLineMetrics().length);
  }

  /// Bir checklist bloğunun her satırının render yüksekliği (wrap dahil).
  List<double> _measureChecklistRowHeights(model.ChecklistData c) => [
    for (final row in c.rows)
      _checklistWrappedLineCount(row.text) * _kChecklistRowHeight,
  ];

  /// Düzenleyici metnindeki her satırın render yüksekliği (wrap dahil);
  /// checkbox ve sil kolonlarını metinle hizalamak için kullanılır.
  List<double> _measureChecklistTextHeights(String text) => [
    for (final line in text.split('\n'))
      _checklistWrappedLineCount(line) * _kChecklistRowHeight,
  ];

  /// Bir checklist bloğunun render edilmiş alanı: satırların (wrap dahil)
  /// toplam yüksekliği + alt boş alan. Genişlik sayfa genişliğidir.
  Rect _measureChecklistBounds(model.ChecklistData c) {
    final rowsHeight = _measureChecklistRowHeights(
      c,
    ).fold<double>(0.0, (sum, h) => sum + h);
    return Rect.fromLTWH(
      c.x,
      c.y,
      _kChecklistBlockWidth,
      rowsHeight + _kChecklistFooterHeight,
    );
  }

  /// [proposed] konumunda [size] boyutunda yeni bir kutu mevcut içerikle
  /// çakışıyorsa, sırasıyla (1) aynı satırda çakışan kutunun sağında,
  /// (2) sonraki uygun satırda, (3) sayfanın en alt uygun satırında boş bir
  /// yer bulur (madde 8). Gerçek render edilmiş alanlar karşılaştırılır,
  /// sadece başlangıç koordinatı değil.
  Offset _findFreeSpot(
    Offset proposed,
    Size size,
    model.InknoteModel activeNote,
  ) {
    final occupied = <Rect>[
      for (final t in activeNote.texts) _measureTextBounds(t),
      for (final c in activeNote.checklists) _measureChecklistBounds(c),
      for (final d in activeNote.dividers) _measureDividerBounds(d),
      for (final tg in activeNote.toggles) _measureToggleBounds(tg),
      for (final tb in activeNote.tables) _measureTableBounds(tb),
      for (final cb in activeNote.codeBlocks) _measureCodeBlockBounds(cb),
      for (final bm in activeNote.bookmarks) _measureBookmarkBounds(bm),
      for (final em in activeNote.embeds) _measureEmbedBounds(em),
      for (final fa in activeNote.fileAttachments)
        _measureFileAttachmentBounds(fa),
      for (final mb in activeNote.mathBlocks) _measureMathBlockBounds(mb),
    ];
    bool overlapsAny(Rect r) => occupied.any((o) => o.overlaps(r));

    final maxPageIndex = (_hasPdf ? _pdfPageCount : activeNote.pageCount) - 1;
    var pageIndex = (proposed.dy / _kPdfCanvasPageHeight).floor();
    if (pageIndex < 0) pageIndex = 0;
    if (pageIndex > maxPageIndex) pageIndex = maxPageIndex;
    final pageTop = pageIndex * _kPdfCanvasPageHeight;
    final pageBottom = pageTop + _kPdfCanvasPageHeight;

    final initial = Rect.fromLTWH(
      proposed.dx,
      proposed.dy,
      size.width,
      size.height,
    );
    if (!overlapsAny(initial)) return proposed;

    // 1. Aynı satırda, çakışan kutu(lar)ın sağında boşluk var mı?
    final sameLineBlockers = occupied.where(
      (o) => o.top < initial.bottom && o.bottom > initial.top,
    );
    for (final blocker in sameLineBlockers) {
      final rightOf = Rect.fromLTWH(
        blocker.right + 8,
        proposed.dy,
        size.width,
        size.height,
      );
      if (rightOf.right <= _kPdfCanvasPageWidth && !overlapsAny(rightOf)) {
        return Offset(rightOf.left, rightOf.top);
      }
    }

    // 2. Sonraki uygun satır, sayfa sonuna kadar tara.
    var y = pageTop;
    while (y + size.height <= pageBottom) {
      final tryRect = Rect.fromLTWH(
        _kPageContentLeft,
        y,
        size.width,
        size.height,
      );
      if (!overlapsAny(tryRect)) return Offset(_kPageContentLeft, y);
      y += _kLineHeight;
    }

    // 3. Sayfa doluysa en alttaki uygun satıra sabitle.
    final lastLineY = pageBottom - size.height;
    return Offset(_kPageContentLeft, lastLineY < pageTop ? pageTop : lastLineY);
  }

  /// Yeni bir metin kutusunu dokunulan noktanın satırına, sayfanın boş/
  /// sıradaki satır başına yerleştirir — checklist bloğuyla aynı desen (bkz.
  /// _createNewChecklist, _snapToLineStart, _findFreeSpot): kullanıcı
  /// sayfanın ortasına veya mevcut bir satırın içine serbestçe dokunup oraya
  /// yazmaya başlayamaz, giriş noktası her zaman bir satır başına sabitlenir.
  /// Kutu her zaman [_kPageContentLeft]'te başlar ve [_kTextBoxWidth]
  /// genişliğindedir — mevcut hiçbir kutunun konumunu/boyutunu değiştirmez.
  void _createNewText(Offset position, model.InknoteModel activeNote) {
    // Çağıran taraf zaten commit etmiş olabilir (bkz. pointerDown handler);
    // yine de burada tekrar çağırmak, ileride eklenecek başka bir çağıran
    // için de güvenli hâle getirir (aktif düzenleme yoksa no-op).
    _commitAnyActiveEdit(activeNote);

    const defaultHeight = _kLineHeight - 4;
    final snapped = _snapToLineStart(position, activeNote);
    final placed = _findFreeSpot(
      snapped,
      const Size(_kTextBoxWidth, defaultHeight),
      activeNote,
    );

    final newText = model.TextData(
      id: DateTime.now().millisecondsSinceEpoch.toString(),
      text: "",
      x: placed.dx,
      y: placed.dy,
      width: _kTextBoxWidth,
      height: defaultHeight,
      colorValue: _selectedColor.toARGB32(),
      fontSize: _textFontSize,
      isBold: _isTextBold,
      isItalic: _isTextItalic,
    );
    setState(() {
      activeNote.texts.add(newText);
      _activeEditingTextId = newText.id;
      _newlyCreatedTextId = newText.id;
      _setTextEditorValue("", placeCaretAtEnd: true);
      // Önceden seçili (düzenlenmeyen) başka bir kutu olabilir; temizlenmezse
      // o kutunun id'si yanlışlıkla yeni kutu düzenlenirken Backspace/Delete
      // ile silinebilir (bkz. CallbackShortcuts binding'leri).
      _selectedTextObjectId = null;
    });
    _focusTextNode();

    ref
        .read(canvasHistoryProvider.notifier)
        .push(
          UndoableAction(
            tag: newText.id,
            undo: () => _removeTextById(activeNote, newText),
            redo: () => _reinsertText(activeNote, newText),
          ),
        );
  }

  // ------------------------------------------------------------------
  // Checklist ("Yapılacaklar") — madde 1
  //
  // Tek bir grup blok olarak yerleşir (kullanıcı kararı: Samsung Notes /
  // Google Keep tarzı). Blok tek bir nesne olarak sürüklenir; satırlar
  // (checkbox + metin) blok içinde ayrı ayrı eklenir/silinir/işaretlenir/
  // düzenlenir. Metin kutusuyla aynı "taze oluşturma" ve "ekran-uzayında
  // düzenleme" desenlerini paylaşır (bkz. _newlyCreatedTextId, yukarıda).

  void _focusChecklistRow() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _checklistRowFocusNode.requestFocus();
    });
    // Bkz. _focusTextNode'daki aynı çağrının yorumu.
    if (_isKeyboardCurrentlyVisible) _scheduleKeyboardVisibilityCheck();
  }

  model.ChecklistData? _findChecklist(
    model.InknoteModel activeNote,
    String id,
  ) => activeNote.checklists.where((c) => c.id == id).firstOrNull;

  void _createNewChecklist(Offset position, model.InknoteModel activeNote) {
    // Madde 11: Hızlı/çoklu tıklama koruması.
    // (a) Race condition: aynı aksiyon zaten işleniyorsa erken dön.
    if (_isChecklistCreating) return;
    // (b) Açık, henüz içerik girilmemiş taze bir blok varsa yenisini açma.
    if (_activeEditingChecklistId != null &&
        _newlyCreatedChecklistId != null &&
        _checklistRowController.text.trim().isEmpty) {
      return;
    }
    // Aktif düzenleme (metin kutusu veya checklist) önce kaydedilir: yazılan
    // metin sessizce kaybolmasın, odak eski alanda takılı kalmasın.
    _commitAnyActiveEdit(activeNote);

    _isChecklistCreating = true;
    try {
      final snapped = _snapToLineStart(position, activeNote);
      const estimatedSize = Size(
        _kChecklistDefaultWidth,
        _kChecklistVerticalPadding +
            _kChecklistHeaderHeight +
            _kChecklistRowHeight +
            _kChecklistFooterHeight,
      );
      final placed = _findFreeSpot(snapped, estimatedSize, activeNote);

      // Inline tasarım: her zaman sayfa sol kenarından başla, tam genişlikte.
      // Y için `snapped.dy` DEĞİL `placed.dy` kullanılır — aksi hâlde çakışma
      // kontrolü (_findFreeSpot) hesaplanıp tamamen göz ardı edilir ve yeni
      // blok mevcut metin/checklist'lerin üzerine biner (madde 1 hatası).
      final newChecklist = model.ChecklistData(
        id: DateTime.now().millisecondsSinceEpoch.toString(),
        x: 0.0, // Sol kenar (inline)
        y: placed.dy,
        width: _kChecklistDefaultWidth, // 780 - tam sayfa genişliği
        colorValue: _selectedColor.toARGB32(),
        rows: [model.ChecklistRow(id: _newChecklistRowId(), text: '')],
      );

      setState(() {
        activeNote.checklists.add(newChecklist);
        _newlyCreatedChecklistId = newChecklist.id;
        _activeEditingChecklistId = newChecklist.id;
        _checklistSessionBefore = _copyChecklistRows(newChecklist.rows);
        _checklistRowController.text = '';
      });
      _focusChecklistRow();

      ref
          .read(canvasHistoryProvider.notifier)
          .push(
            UndoableAction(
              tag: newChecklist.id,
              undo: () =>
                  _removeChecklistBlockById(activeNote, newChecklist.id),
              redo: () => _addChecklistBlock(activeNote, newChecklist),
            ),
          );
    } finally {
      // Bayrak bir sonraki frame'de sıfırlanır — bu sayede aynı frame içindeki
      // touch + mouse gibi çift event'ler de engellenir ama kullanıcı geçerli
      // yeni bir checklist oluşturabilir.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _isChecklistCreating = false;
      });
    }
  }

  /// Aktif düzenlenen metin kutusunu checklist bloğuna çevirir: her metin
  /// satırı ayrı bir checklist satırı olur ve düzenlemeye blok içinde devam
  /// edilir (madde: düz metin/checklist tek tıkla dönüştürülebilmeli).
  /// [asBulletList] true ise blok checkbox yerine madde işaretli liste olarak
  /// açılır (bkz. toolbar'daki "Liste" düğmesi).
  void _convertActiveTextToChecklist(
    model.InknoteModel activeNote, {
    bool asBulletList = false,
    bool asNumberedList = false,
  }) {
    final id = _activeEditingTextId;
    if (id == null) return;
    final textData = activeNote.texts.where((t) => t.id == id).firstOrNull;
    if (textData == null) return;

    // Ekrandaki controller değeri henüz modele commit edilmemiş olabilir —
    // dönüşümde yazılan son hâli kullan.
    final snapshotText = model.TextData(
      id: textData.id,
      text: _textController.text,
      x: textData.x,
      y: textData.y,
      width: textData.width,
      height: textData.height,
      colorValue: textData.colorValue,
      fontSize: textData.fontSize,
      isBold: textData.isBold,
      isItalic: textData.isItalic,
    );

    activeNote.texts.removeWhere((t) => t.id == id);

    final rows = [
      for (final line in snapshotText.text.split('\n'))
        model.ChecklistRow(id: _newChecklistRowId(), text: line),
    ];
    final newChecklist = model.ChecklistData(
      id: DateTime.now().millisecondsSinceEpoch.toString(),
      x: 0.0,
      y: snapshotText.y,
      width: _kChecklistDefaultWidth,
      colorValue: snapshotText.colorValue,
      rows: rows,
      isBulletList: asBulletList,
      isNumberedList: asNumberedList,
    );

    setState(() {
      activeNote.checklists.add(newChecklist);
      _activeEditingTextId = null;
      _newlyCreatedTextId = null;
      _activeEditingChecklistId = newChecklist.id;
      _checklistSessionBefore = _copyChecklistRows(rows);
      // Boş bir metin kutusu çevrilirse blok "taze" sayılır; hiçbir şey
      // yazmadan uzaklaşınca hayalet bir checklist bloğu kalmaz.
      _newlyCreatedChecklistId = snapshotText.text.trim().isEmpty
          ? newChecklist.id
          : null;
      _checklistRowController.value = TextEditingValue(
        text: snapshotText.text,
        selection: TextSelection.collapsed(offset: snapshotText.text.length),
      );
      activeNote.updatedAt = DateTime.now();
    });
    _textFocusNode.unfocus();
    _focusChecklistRow();
    ref.read(notesProvider.notifier).updateNote(activeNote);

    ref
        .read(canvasHistoryProvider.notifier)
        .push(
          UndoableAction(
            undo: () {
              _removeChecklistBlockById(activeNote, newChecklist.id);
              _reinsertText(activeNote, snapshotText);
            },
            redo: () {
              _removeTextById(activeNote, snapshotText);
              _addChecklistBlock(activeNote, newChecklist);
            },
          ),
        );
  }

  /// Ters yön: aktif düzenlenen checklist bloğunu tek bir metin kutusuna
  /// çevirir (satırlar yeni satırlarla birleştirilir).
  void _convertActiveChecklistToText(model.InknoteModel activeNote) {
    final checklistId = _activeEditingChecklistId;
    if (checklistId == null) return;
    // Oturum önce kaydedilir: son metin, satırlar ve geri alma kaydı tamamlanır.
    _commitChecklistSession(activeNote);
    final c = _findChecklist(activeNote, checklistId);
    if (c == null) return;

    final joinedText = c.rows.map((r) => r.text).join('\n');
    final snapshotChecklist = model.ChecklistData(
      id: c.id,
      x: c.x,
      y: c.y,
      width: c.width,
      colorValue: c.colorValue,
      rows: _copyChecklistRows(c.rows),
    );

    activeNote.checklists.removeWhere((x) => x.id == checklistId);

    final newText = model.TextData(
      id: DateTime.now().millisecondsSinceEpoch.toString(),
      text: joinedText,
      x: _kPageContentLeft,
      y: c.y,
      width: c.width,
      colorValue: c.colorValue,
      fontSize: 12.0,
    );

    setState(() {
      activeNote.texts.add(newText);
      _activeEditingTextId = newText.id;
      // Tüm satırlar boşsa yeni kutu da "taze/boş" sayılmalı; aksi hâlde
      // hiçbir şey yazmadan uzaklaşınca hayalet bir metin kutusu kalır.
      _newlyCreatedTextId = joinedText.trim().isEmpty ? newText.id : null;
      _setTextEditorValue(newText.text, placeCaretAtEnd: true);
      activeNote.updatedAt = DateTime.now();
    });
    _checklistRowFocusNode.unfocus();
    _focusTextNode();
    ref.read(notesProvider.notifier).updateNote(activeNote);

    ref
        .read(canvasHistoryProvider.notifier)
        .push(
          UndoableAction(
            undo: () {
              _removeTextById(activeNote, newText);
              _addChecklistBlock(activeNote, snapshotChecklist);
            },
            redo: () {
              _removeChecklistBlockById(activeNote, snapshotChecklist.id);
              _reinsertText(activeNote, newText);
            },
          ),
        );
  }

  void _addChecklistBlock(
    model.InknoteModel activeNote,
    model.ChecklistData block,
  ) {
    if (!mounted) return;
    setState(() {
      if (!activeNote.checklists.any((c) => c.id == block.id)) {
        activeNote.checklists.add(block);
      }
      activeNote.updatedAt = DateTime.now();
    });
    ref.read(notesProvider.notifier).updateNote(activeNote);
  }

  void _removeChecklistBlockById(model.InknoteModel activeNote, String id) {
    if (!mounted) return;
    setState(() {
      activeNote.checklists.removeWhere((c) => c.id == id);
      if (_activeEditingChecklistId == id) _finishChecklistSessionState();
      activeNote.updatedAt = DateTime.now();
    });
    ref.read(notesProvider.notifier).updateNote(activeNote);
  }

  void _setChecklistPosition(
    model.InknoteModel activeNote,
    String id,
    Offset pos,
  ) {
    if (!mounted) return;
    final c = _findChecklist(activeNote, id);
    if (c == null) return;
    setState(() {
      c.x = pos.dx;
      c.y = pos.dy;
      activeNote.updatedAt = DateTime.now();
    });
    ref.read(notesProvider.notifier).updateNote(activeNote);
  }

  void _setChecklistRowChecked(
    model.InknoteModel activeNote,
    String checklistId,
    String rowId,
    bool checked,
  ) {
    if (!mounted) return;
    final row = _findChecklist(
      activeNote,
      checklistId,
    )?.rows.where((r) => r.id == rowId).firstOrNull;
    if (row == null) return;
    setState(() {
      row.checked = checked;
      activeNote.updatedAt = DateTime.now();
    });
    ref.read(notesProvider.notifier).updateNote(activeNote);
  }

  void _toggleChecklistRow(
    model.InknoteModel activeNote,
    String checklistId,
    String rowId,
  ) {
    if (_isReadOnly) return;
    final row = _findChecklist(
      activeNote,
      checklistId,
    )?.rows.where((r) => r.id == rowId).firstOrNull;
    if (row == null) return;
    final next = !row.checked;
    _setChecklistRowChecked(activeNote, checklistId, rowId, next);
    ref
        .read(canvasHistoryProvider.notifier)
        .push(
          UndoableAction(
            undo: () =>
                _setChecklistRowChecked(activeNote, checklistId, rowId, !next),
            redo: () =>
                _setChecklistRowChecked(activeNote, checklistId, rowId, next),
          ),
        );
  }

  /// Bir bloğun satırlarını verilen görüntüye çevirir (geri alma / yineleme).
  void _setChecklistRows(
    model.InknoteModel activeNote,
    String checklistId,
    List<model.ChecklistRow> rows,
  ) {
    if (!mounted) return;
    final c = _findChecklist(activeNote, checklistId);
    if (c == null) return;
    setState(() {
      c.rows = _copyChecklistRows(rows);
      activeNote.updatedAt = DateTime.now();
    });
    ref.read(notesProvider.notifier).updateNote(activeNote);
  }

  void _insertChecklistRow(
    model.InknoteModel activeNote,
    String checklistId,
    model.ChecklistRow row,
    int index,
  ) {
    if (!mounted) return;
    final c = _findChecklist(activeNote, checklistId);
    if (c == null) return;
    setState(() {
      if (!c.rows.any((r) => r.id == row.id)) {
        c.rows.insert(index.clamp(0, c.rows.length), row);
      }
      activeNote.updatedAt = DateTime.now();
    });
    ref.read(notesProvider.notifier).updateNote(activeNote);
  }

  void _removeChecklistRowOnly(
    model.InknoteModel activeNote,
    String checklistId,
    String rowId,
  ) {
    if (!mounted) return;
    final c = _findChecklist(activeNote, checklistId);
    if (c == null) return;
    setState(() {
      c.rows.removeWhere((r) => r.id == rowId);
      activeNote.updatedAt = DateTime.now();
    });
    ref.read(notesProvider.notifier).updateNote(activeNote);
  }

  /// Bloğun sonuna yeni bir satır ekler ve düzenlemeyi açar (listenin altındaki
  /// boş alana dokunulunca). Son satır zaten boşsa yalnızca oraya imleç konur.
  void _addRowToChecklist(model.InknoteModel activeNote, String checklistId) {
    final c = _findChecklist(activeNote, checklistId);
    if (c == null) return;
    if (_activeEditingChecklistId != checklistId) {
      _commitAnyActiveEdit(activeNote);
      _startChecklistSession(c);
    }
    final text = _checklistRowController.text;
    if (text.split('\n').last.trim().isEmpty) {
      _checklistRowController.selection = TextSelection.collapsed(
        offset: text.length,
      );
    } else {
      _checklistRowController.value = TextEditingValue(
        text: '$text\n',
        selection: TextSelection.collapsed(offset: text.length + 1),
      );
    }
    _focusChecklistRow();
  }

  /// Bir satırı açıkça siler (madde 1: "silinebilmeli"). Silinen tek satırsa
  /// (blokta başka satır kalmıyorsa) boş kalan blok da kaldırılır — ikisi TEK
  /// undo action'ı olarak izlenir.
  void _deleteChecklistRow(
    model.InknoteModel activeNote,
    String checklistId,
    String rowId,
  ) {
    final c = _findChecklist(activeNote, checklistId);
    if (c == null) return;
    final index = c.rows.indexWhere((r) => r.id == rowId);
    if (index == -1) return;
    final row = c.rows[index];

    if (c.rows.length == 1) {
      final blockSnapshot = model.ChecklistData(
        id: c.id,
        x: c.x,
        y: c.y,
        width: c.width,
        colorValue: c.colorValue,
        rows: [row],
      );
      _removeChecklistBlockById(activeNote, checklistId);
      ref
          .read(canvasHistoryProvider.notifier)
          .push(
            UndoableAction(
              undo: () => _addChecklistBlock(activeNote, blockSnapshot),
              redo: () => _removeChecklistBlockById(activeNote, checklistId),
            ),
          );
    } else {
      _removeChecklistRowOnly(activeNote, checklistId, rowId);
      ref
          .read(canvasHistoryProvider.notifier)
          .push(
            UndoableAction(
              undo: () =>
                  _insertChecklistRow(activeNote, checklistId, row, index),
              redo: () =>
                  _removeChecklistRowOnly(activeNote, checklistId, rowId),
            ),
          );
    }
  }

  void _deleteChecklistBlock(
    model.InknoteModel activeNote,
    String checklistId,
  ) {
    final c = _findChecklist(activeNote, checklistId);
    if (c == null) return;
    _removeChecklistBlockById(activeNote, checklistId);
    ref
        .read(canvasHistoryProvider.notifier)
        .push(
          UndoableAction(
            undo: () => _addChecklistBlock(activeNote, c),
            redo: () => _removeChecklistBlockById(activeNote, checklistId),
          ),
        );
  }

  /// Görüntüdeki bir satıra dokunulunca bloğu düzenlemeye açar; imleç o
  /// satırın sonuna gelir.
  void _startEditingChecklistAt(
    model.InknoteModel activeNote,
    model.ChecklistData c,
    int rowIndex,
  ) {
    if (_isReadOnly) return;
    var offset = 0;
    for (var i = 0; i < rowIndex && i < c.rows.length; i++) {
      offset += c.rows[i].text.length + 1; // +1: satır sonu ('\n')
    }
    if (rowIndex < c.rows.length) offset += c.rows[rowIndex].text.length;
    _commitAnyActiveEdit(activeNote);
    _startChecklistSession(c, caretOffset: offset);
  }

  /// Bir checklist bloğunda düzenleme oturumu başlatır: bloğun satırları tek
  /// bir metin olarak düzenleyiciye ([_checklistRowController]) yüklenir.
  void _startChecklistSession(model.ChecklistData c, {int? caretOffset}) {
    final text = c.rows.map((r) => r.text).join('\n');
    final caret = math.min(caretOffset ?? text.length, text.length);
    setState(() {
      _activeEditingChecklistId = c.id;
      _checklistSessionBefore = _copyChecklistRows(c.rows);
      _checklistRowController.value = TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(offset: caret),
      );
    });
    _focusChecklistRow();
  }

  /// Düzenleme oturumunu kaydeder. Sondaki boş satırlar atılır; tüm metin
  /// silinmişse blok kaldırılır. Oturumdaki değişiklikler TEK bir geri alma
  /// kaydı olarak işlenir.
  void _commitChecklistSession(model.InknoteModel activeNote) {
    _hideWordSuggestions();
    final checklistId = _activeEditingChecklistId;
    if (checklistId == null) return;
    final before = _checklistSessionBefore;
    final wasFresh = _newlyCreatedChecklistId == checklistId;
    final c = _findChecklist(activeNote, checklistId);
    if (mounted) setState(_finishChecklistSessionState);
    _restoreKeyboardShiftIfNeeded();
    if (c == null) return;

    _removeTrailingEmptyRows(c);

    if (c.rows.every((r) => r.text.trim().isEmpty)) {
      if (wasFresh) {
        // Hiç içerik girilmeden vazgeçildi — hayalet blok bırakma.
        activeNote.checklists.removeWhere((x) => x.id == checklistId);
        ref.read(canvasHistoryProvider.notifier).cancelIfLast(checklistId);
      } else {
        // Tüm metin silindi: bloğu kaldır; geri alınabilir olsun.
        final snapshot = model.ChecklistData(
          id: c.id,
          x: c.x,
          y: c.y,
          width: c.width,
          colorValue: c.colorValue,
          rows: before ?? _copyChecklistRows(c.rows),
        );
        activeNote.checklists.removeWhere((x) => x.id == checklistId);
        ref
            .read(canvasHistoryProvider.notifier)
            .push(
              UndoableAction(
                undo: () => _addChecklistBlock(activeNote, snapshot),
                redo: () => _removeChecklistBlockById(activeNote, checklistId),
              ),
            );
      }
    } else if (before != null && !_checklistRowsEqual(before, c.rows)) {
      final undoRows = _copyChecklistRows(before);
      final redoRows = _copyChecklistRows(c.rows);
      ref
          .read(canvasHistoryProvider.notifier)
          .push(
            UndoableAction(
              undo: () => _setChecklistRows(activeNote, checklistId, undoRows),
              redo: () => _setChecklistRows(activeNote, checklistId, redoRows),
            ),
          );
    }
    activeNote.updatedAt = DateTime.now();
    ref.read(notesProvider.notifier).updateNote(activeNote);
  }

  /// Düzenleme durumunu sıfırlar. setState dışından da çağrılabilir.
  void _finishChecklistSessionState() {
    _activeEditingChecklistId = null;
    _checklistSessionBefore = null;
    _newlyCreatedChecklistId = null;
    _checklistRowController.text = '';
  }

  /// Düzenleyici metni ile satır modelini eşler. Ortak önek ve sonek satırları
  /// olduğu gibi kalır; aradaki değişen satırlar sırayla eşlenir: mevcut satırın
  /// kimliği ve işareti korunur, fazla yeni satırlar eklenir, fazla eski satırlar
  /// kaldırılır. Böylece iki satırı birleştirmek ilk satırın işaretini korur.
  void _syncChecklistRowsFromText(model.InknoteModel activeNote) {
    final checklistId = _activeEditingChecklistId;
    if (checklistId == null) return;
    final c = _findChecklist(activeNote, checklistId);
    if (c == null) return;

    final next = reconcileChecklistRows(
      rows: c.rows,
      text: _checklistRowController.text,
      newRowId: _newChecklistRowId,
    );
    if (_checklistRowsEqual(c.rows, next)) return;
    c.rows = next;
    activeNote.updatedAt = DateTime.now();
    ref.read(notesProvider.notifier).updateNote(activeNote);
  }

  String _newChecklistRowId() =>
      '${DateTime.now().microsecondsSinceEpoch}_${_rowIdSeq++}';

  List<model.ChecklistRow> _copyChecklistRows(List<model.ChecklistRow> rows) =>
      [
        for (final r in rows)
          model.ChecklistRow(id: r.id, text: r.text, checked: r.checked),
      ];

  bool _checklistRowsEqual(
    List<model.ChecklistRow> a,
    List<model.ChecklistRow> b,
  ) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i].id != b[i].id ||
          a[i].text != b[i].text ||
          a[i].checked != b[i].checked) {
        return false;
      }
    }
    return true;
  }

  /// Sondaki boş satırları atar (en az bir satır kalır).
  void _removeTrailingEmptyRows(model.ChecklistData c) {
    while (c.rows.length > 1 && c.rows.last.text.trim().isEmpty) {
      c.rows.removeLast();
    }
  }

  /// Düzenleyicide imlecin bulunduğu satırın dizini.
  int _caretLineIndex() {
    final text = _checklistRowController.text;
    final offset = _checklistRowController.selection.baseOffset;
    if (offset < 0) return 0;
    final before = text.substring(0, math.min(offset, text.length));
    return '\n'.allMatches(before).length;
  }

  /// Düzenleme sırasında bir satırın işaretini değiştirir. Geri alma kaydı
  /// oturum sonunda tek seferde yazılır.
  void _toggleChecklistRowInSession(model.InknoteModel activeNote, int index) {
    final checklistId = _activeEditingChecklistId;
    final c = checklistId == null
        ? null
        : _findChecklist(activeNote, checklistId);
    if (c == null || index >= c.rows.length) return;
    setState(() {
      c.rows[index].checked = !c.rows[index].checked;
    });
  }

  /// Düzenleyicide i. satırı (metnin ilgili satırını) kaldırır.
  void _removeLineInSession(int index) {
    final lines = _checklistRowController.text.split('\n');
    if (index < 0 || index >= lines.length) return;
    lines.removeAt(index);
    final text = lines.join('\n');
    final caret = math.max(
      0,
      math.min(_checklistRowController.selection.baseOffset, text.length),
    );
    _checklistRowController.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: caret),
    );
    _focusChecklistRow();
  }

  /// Aktif metin kutusu ya da checklist bloğu düzenlemesi varsa kaydeder ve
  /// odağı bırakır. `_textController`/`_checklistRowController` tüm kutular
  /// arasında paylaşıldığı için, yeni bir düzenleme başlatan HER yol önce bunu
  /// çağırmalı — aksi hâlde önceki kutudaki henüz kaydedilmemiş metin sessizce
  /// kaybolur ve odak eski alanda takılı kalır.
  void _commitAnyActiveEdit(model.InknoteModel activeNote) {
    if (_activeEditingTextId != null) {
      _commitActiveTextEdit(activeNote);
      _textFocusNode.unfocus();
    }
    if (_activeEditingChecklistId != null) {
      _commitChecklistSession(activeNote);
      _checklistRowFocusNode.unfocus();
    }
    if (_activeEditingToggleId != null) {
      _commitActiveToggleEdit(activeNote);
      _toggleTitleFocusNode.unfocus();
      _toggleBodyFocusNode.unfocus();
    }
    if (_activeEditingTableId != null) {
      _commitActiveTableCellEdit(activeNote);
      _tableCellFocusNode.unfocus();
    }
    if (_activeEditingCodeBlockId != null) {
      _commitActiveCodeBlockEdit(activeNote);
      _codeBlockFocusNode.unfocus();
    }
    if (_activeEditingBookmarkId != null) {
      _commitActiveBookmarkEdit(activeNote);
      _bookmarkUrlFocusNode.unfocus();
    }
    if (_activeEditingEmbedId != null) {
      _commitActiveEmbedEdit(activeNote);
      _embedUrlFocusNode.unfocus();
    }
  }

  // ------------------------------------------------------------------
  // Blok-düzeyinde çoklu seçim ("Tümünü Seç") — sayfadaki tüm metin
  // kutuları ve checklist bloklarını tek bir seçime alıp toplu taşıma/
  // silme/kopyalama yapabilmek için. Flutter'ın standart TextField'ları
  // bloklar arası kesintisiz TEK bir metin seçim aralığını desteklemez;
  // bunun yerine her blok ayrı ayrı "seçili" olarak işaretlenir.

  /// Ctrl+A: sayfadaki tüm metin/checklist bloklarını seçime alır. Önce
  /// açık kalan bir düzenlemeyi kaydeder (aksi hâlde o bloğun son hâli
  /// seçime yansımaz).
  void _selectAllBlocks(model.InknoteModel activeNote) {
    if (_isReadOnly) return;
    _commitAnyActiveEdit(activeNote);
    if (activeNote.texts.isEmpty && activeNote.checklists.isEmpty) return;
    setState(() {
      // Blok-düzeyinde toplu seçimle tek-nesne seçimi (move mode) aynı anda
      // gösterilmemeli.
      _selectedTextObjectId = null;
      _selectedTextIds
        ..clear()
        ..addAll(activeNote.texts.map((t) => t.id));
      _selectedChecklistIds
        ..clear()
        ..addAll(activeNote.checklists.map((c) => c.id));
    });
  }

  /// Araç çubuğundaki "Tümünü Seç". Bir metin/checklist kutusu düzenleniyorsa
  /// o kutunun tüm metnini seçer (Flutter'ın native seçimi; kopyalanabilir);
  /// düzenleme yoksa sayfadaki tüm blokları seçer.
  void _selectAllFromToolbar(model.InknoteModel activeNote) {
    if (_activeEditingTextId != null && _textFocusNode.hasFocus) {
      _textController.selection = TextSelection(
        baseOffset: 0,
        extentOffset: _textController.text.length,
      );
      return;
    }
    if (_activeEditingChecklistId != null && _checklistRowFocusNode.hasFocus) {
      _checklistRowController.selection = TextSelection(
        baseOffset: 0,
        extentOffset: _checklistRowController.text.length,
      );
      return;
    }
    _selectAllBlocks(activeNote);
  }

  /// Seçili blokları panoya kopyalar (düz metin + HTML). Tüm sayfa seçiliyse
  /// başlık da kopyaya dahil edilir.
  Future<void> _copySelectedBlocks(model.InknoteModel activeNote) async {
    _commitAnyActiveEdit(activeNote);
    final texts = activeNote.texts
        .where((t) => _selectedTextIds.contains(t.id))
        .toList();
    final checklists = activeNote.checklists
        .where((c) => _selectedChecklistIds.contains(c.id))
        .toList();
    if (texts.isEmpty && checklists.isEmpty) return;

    final selectsWholePage =
        texts.length == activeNote.texts.length &&
        checklists.length == activeNote.checklists.length;
    final payload = CanvasClipboard.buildPayload(
      title: selectsWholePage ? activeNote.title : '',
      texts: texts,
      checklists: checklists,
    );
    if (payload.plainText.isEmpty) return;
    await CanvasClipboard.copyPayload(payload);
    // Sistem panosu düz metin/HTML'e indirgenir; blokları olduğu gibi
    // Ctrl+V ile geri yapıştırabilmek için ayrı bir bellek-içi kopya tutulur
    // (bkz. _blockClipboardTexts dokümanı).
    _blockClipboardTexts = texts
        .map((t) => model.TextData.fromJson(t.toJson()))
        .toList();
    _blockClipboardChecklists = checklists
        .map((c) => model.ChecklistData.fromJson(c.toJson()))
        .toList();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Panoya kopyalandı'),
        duration: Duration(seconds: 1),
      ),
    );
  }

  /// Seçili blokları kopyalar (bkz. _copySelectedBlocks) ve ardından siler —
  /// Ctrl+X'in blok-düzeyindeki karşılığı.
  Future<void> _cutSelectedBlocks(model.InknoteModel activeNote) async {
    if (!_isBulkSelecting) return;
    await _copySelectedBlocks(activeNote);
    _deleteSelectedBlocks(activeNote);
  }

  /// Ctrl+C/Ctrl+X ile doldurulan blok arabelleğini yeni id'lerle sayfaya
  /// yapıştırır; yapıştırılanlar mevcut en alttaki bloğun altına eklenir
  /// (orijinal konumları artık sayfada boş/dolu olabileceğinden [kPasteGap]
  /// kadar boşluk bırakılarak, _duplicateSelectedBlocks'taki konum-kaydırma
  /// deseniyle aynı mantık).
  void _pasteBlockClipboard(model.InknoteModel activeNote) {
    if (_isReadOnly) return;
    if (_blockClipboardTexts.isEmpty && _blockClipboardChecklists.isEmpty) {
      return;
    }
    _commitAnyActiveEdit(activeNote);
    const double kPasteGap = 24.0;
    final baseId = DateTime.now().millisecondsSinceEpoch;
    int idCounter = 0;
    String nextId() => '${baseId}_${idCounter++}';

    double bottomY = 0;
    for (final t in activeNote.texts) {
      final bottom = t.y + _effectiveTextHeight(t);
      if (bottom > bottomY) bottomY = bottom;
    }
    for (final c in activeNote.checklists) {
      final bottom = _measureChecklistBounds(c).bottom;
      if (bottom > bottomY) bottomY = bottom;
    }
    final pasteTop = bottomY > 0 ? bottomY + kPasteGap : 0.0;
    final sourceTop = [
      ..._blockClipboardTexts.map((t) => t.y),
      ..._blockClipboardChecklists.map((c) => c.y),
    ].fold<double>(double.infinity, (a, b) => a < b ? a : b);
    final dy = pasteTop - (sourceTop.isFinite ? sourceTop : 0.0);

    final newTexts = _blockClipboardTexts
        .map(
          (t) => model.TextData(
            id: nextId(),
            text: t.text,
            x: _kPageContentLeft,
            y: t.y + dy,
            width: _kTextBoxWidth,
            height: t.height,
            colorValue: t.colorValue,
            fontSize: t.fontSize,
            isBold: t.isBold,
            isItalic: t.isItalic,
            isQuote: t.isQuote,
            calloutEmoji: t.calloutEmoji,
            colorRanges: t.colorRanges
                .map(
                  (r) => model.TextColorRange(
                    start: r.start,
                    end: r.end,
                    colorValue: r.colorValue,
                  ),
                )
                .toList(),
          ),
        )
        .toList();
    final newChecklists = _blockClipboardChecklists
        .map(
          (c) => model.ChecklistData(
            id: nextId(),
            x: c.x,
            y: c.y + dy,
            width: c.width,
            colorValue: c.colorValue,
            rows: c.rows
                .map(
                  (r) => model.ChecklistRow(
                    id: nextId(),
                    text: r.text,
                    checked: r.checked,
                  ),
                )
                .toList(),
            isBulletList: c.isBulletList,
            isNumberedList: c.isNumberedList,
          ),
        )
        .toList();

    final newTextIds = newTexts.map((t) => t.id).toSet();
    final newChecklistIds = newChecklists.map((c) => c.id).toSet();

    setState(() {
      activeNote.texts.addAll(newTexts);
      activeNote.checklists.addAll(newChecklists);
      _selectedTextObjectId = null;
      _selectedTextIds
        ..clear()
        ..addAll(newTextIds);
      _selectedChecklistIds
        ..clear()
        ..addAll(newChecklistIds);
      activeNote.updatedAt = DateTime.now();
    });
    ref.read(notesProvider.notifier).updateNote(activeNote);

    ref
        .read(canvasHistoryProvider.notifier)
        .push(
          UndoableAction(
            undo: () {
              if (!mounted) return;
              setState(() {
                activeNote.texts.removeWhere((t) => newTextIds.contains(t.id));
                activeNote.checklists.removeWhere(
                  (c) => newChecklistIds.contains(c.id),
                );
                _selectedTextIds.removeAll(newTextIds);
                _selectedChecklistIds.removeAll(newChecklistIds);
                activeNote.updatedAt = DateTime.now();
              });
              ref.read(notesProvider.notifier).updateNote(activeNote);
            },
            redo: () {
              if (!mounted) return;
              setState(() {
                activeNote.texts.addAll(newTexts);
                activeNote.checklists.addAll(newChecklists);
                activeNote.updatedAt = DateTime.now();
              });
              ref.read(notesProvider.notifier).updateNote(activeNote);
            },
          ),
        );
  }

  /// Metin kutusunda seçili kısmı panoya yazar. Renk aralıkları HTML'e taşınır;
  /// böylece renkli kelimeler yapıştırıldığında da renkli kalır.
  void _copyActiveTextSelectionRich(
    model.InknoteModel activeNote,
    TextEditingValue value,
  ) {
    final selection = value.selection;
    if (!selection.isValid || selection.isCollapsed) return;
    final id = _activeEditingTextId;
    final textData = id == null
        ? null
        : activeNote.texts.where((t) => t.id == id).firstOrNull;
    final payload = CanvasClipboard.buildSelectionPayload(
      selectedText: value.text.substring(selection.start, selection.end),
      colorValue: textData?.colorValue ?? Colors.black.toARGB32(),
      ranges: textData == null
          ? const <model.TextColorRange>[]
          : CanvasClipboard.sliceRanges(
              textData.colorRanges,
              selection.start,
              selection.end,
            ),
    );
    unawaited(CanvasClipboard.copyPayload(payload));
  }

  /// Ctrl+C/Ctrl+X ([CopySelectionTextIntent]) için `Actions` override'ı:
  /// varsayılan davranış panoya sadece düz metin yazar ([_copyActiveTextSelectionRich]
  /// sadece bağlam menüsünün "Kopyala" düğmesinden çağrılırdı). Burada aynı
  /// renk-korur kopyalama, klavye kısayolu için de çalıştırılır; kesme
  /// (Ctrl+X) için ayrıca seçili metin kaldırılır — eski davranışla aynı,
  /// sadece pano içeriği zenginleştirilir.
  void _handleRichCopyOrCutIntent(
    model.InknoteModel activeNote,
    model.TextData textData,
    CopySelectionTextIntent intent,
  ) {
    final value = _textController.value;
    _copyActiveTextSelectionRich(activeNote, value);
    if (!intent.collapseSelection) return;
    final selection = value.selection;
    if (!selection.isValid || selection.isCollapsed) return;
    final newText = value.text.replaceRange(selection.start, selection.end, '');
    _textController.value = TextEditingValue(
      text: newText,
      selection: TextSelection.collapsed(offset: selection.start),
    );
    _handleActiveTextChanged(activeNote, textData, newText);
  }

  // ------------------------------------------------------------------
  // Kelime önerileri: metin ve checklist düzenleyicilerinde imlecin altındaki
  // yarım kelimeyi tamamlar. Öneriler kullanıcının geçmişinden ve Türkçe
  // sözlükten gelir (bkz. SuggestionService). İki düzenleyici tek bir çubuğu
  // (_buildWordSuggestionBar) paylaşır, böylece davranışları aynı kalır.

  void _hideWordSuggestions() {
    if (_wordSuggestions.value == null) return;
    _wordSuggestions.value = null;
    _syncNextWordKeyHandler(null);
  }

  void _onTextSuggestionChanged() {
    _refreshWordSuggestions(
      _textController,
      isEditing: _activeEditingTextId != null && _textFocusNode.hasFocus,
    );
    _refreshDuplicateHighlighting();
    // Controller'ın HER bildirimi: metin değişikliği de, salt ok tuşu/dokunuşla
    // imleç taşıma da (bkz. _scheduleKeyboardVisibilityCheck dokümanı). Klavye
    // henüz açılmamışsa atlanır (bkz. _isKeyboardCurrentlyVisible dokümanı).
    if (_activeEditingTextId != null &&
        _textFocusNode.hasFocus &&
        _isKeyboardCurrentlyVisible) {
      _scheduleKeyboardVisibilityCheck(1);
    }
  }

  void _onChecklistSuggestionChanged() {
    // Her metin değişikliğinde satır modeli düzenleyiciyle eşlenir (bkz.
    // _syncChecklistRowsFromText); aynı dinleyici öneri çubuğunu da günceller.
    final activeNote = ref.read(activeNoteProvider);
    if (activeNote != null) _syncChecklistRowsFromText(activeNote);
    _refreshWordSuggestions(
      _checklistRowController,
      isEditing:
          _activeEditingChecklistId != null && _checklistRowFocusNode.hasFocus,
    );
    _refreshDuplicateHighlighting();
    // Bkz. _onTextSuggestionChanged'deki aynı çağrının yorumu — checklist
    // satırları eskiden bunu hiç tetiklemiyordu (madde: Enter ile yeni satır
    // açmak ya da satır sarması imleci aşağı itebilir).
    if (_activeEditingChecklistId != null &&
        _checklistRowFocusNode.hasFocus &&
        _isKeyboardCurrentlyVisible) {
      _scheduleKeyboardVisibilityCheck(1);
    }
  }

  /// Mükerrer bakım kodu kümesini (bkz. DuplicateCodeDetector) yeniden
  /// hesaplayıp HER İKİ düzenleyiciye de uygular — bir kutuda yazılan bir kod,
  /// DİĞER kutudaki bir eşini de mükerrer hâle getirebileceğinden ikisi
  /// birlikte güncellenir. Aktif düzenlenen kutunun içeriği henüz modele
  /// (`activeNote.texts`/`checklists`) yazılmamış olabileceğinden, o kutu
  /// için modelin yerine düzenleyicinin CANLI metni kullanılır.
  void _refreshDuplicateHighlighting() {
    final note = ref.read(activeNoteProvider);
    final enabled =
        note != null && ref.read(settingsProvider).isVardiyaRaporuEnabled;
    if (!enabled) {
      _textController.setDuplicateCodes(const {});
      _checklistRowController.setDuplicateCodes(const {});
      return;
    }
    final allTexts = <String>[
      for (final t in note.texts)
        t.id == _activeEditingTextId ? _textController.text : t.text,
      for (final c in note.checklists)
        for (final r in c.rows) r.text,
    ];
    final duplicates = DuplicateCodeDetector.findDuplicates(allTexts);
    _textController.setDuplicateCodes(duplicates);
    _checklistRowController.setDuplicateCodes(duplicates);
  }

  /// [typedPrefix] için vardiya raporu verisinden yarım kelime tamamlama
  /// öneri listesi (bkz. [ShiftSuccessorService.suggestPrefix]). Önce önceki
  /// tamamlanmış kelimenin ardıllarındaki eşleşmeler, ardından vardiya
  /// sözlüğündeki en sık geçen ifadeler ve mevcut metindeki "/" ifadeleri
  /// sıralanır.
  List<String> _suggestWords(WordPrefix prefix, String fullText) {
    final typedPrefix = prefix.text;
    final folded = TurkishText.foldKey(typedPrefix.trim());
    if (folded.isEmpty) return const [];

    final seenKeys = <String>{};
    final words = <String>[];
    final textBeforePrefix = fullText.substring(0, prefix.start);
    final priorTokens = _lastCompletedTokens(textBeforePrefix, 2);
    final prevToken = priorTokens.isEmpty ? null : priorTokens.last;
    final priorToken = priorTokens.length > 1
        ? priorTokens[priorTokens.length - 2]
        : null;

    final shiftWords = ref
        .read(shiftSuccessorServiceProvider)
        .suggestPrefix(
          typedPrefix,
          previousToken: prevToken,
          priorToken: priorToken,
        );
    for (final word in shiftWords) {
      if (seenKeys.add(TurkishText.foldKey(word))) {
        words.add(word);
      }
    }

    for (final word in TurkishText.words(textBeforePrefix)) {
      if (word.length < 2 || !TurkishText.hasNonLetterSymbol(word)) continue;
      final key = TurkishText.foldKey(word);
      if (key != folded && key.startsWith(folded) && seenKeys.add(key)) {
        words.add(TurkishText.toUpper(word));
      }
    }

    return words.take(ShiftSuccessorService.maxSuggestions).toList();
  }

  void _refreshWordSuggestions(
    TextEditingController controller, {
    required bool isEditing,
  }) {
    _WordSuggestions? next;
    final selection = controller.selection;
    // VARDİYA RAPORU modu açıkken uygulama içi öneri çubuğu tamamen kapatılır;
    // yerine klavyenin kendi kelime tahmin önizlemesi gösterilir (bkz. metin
    // kutusunun enableSuggestions ayarı). Mod kapalıyken çubuk çalışır.
    final enabled = !ref.read(settingsProvider).isVardiyaRaporuEnabled;
    if (enabled && isEditing && selection.isValid && selection.isCollapsed) {
      final prefix = TurkishText.currentWordPrefix(
        controller.text,
        selection.baseOffset,
      );
      if (prefix != null &&
          !ref
              .read(shiftSuccessorServiceProvider)
              .isCompletedToken(prefix.text)) {
        final words = _suggestWords(prefix, controller.text);
        if (words.isNotEmpty) {
          next = _WordSuggestions(
            controller: controller,
            prefix: prefix,
            words: words,
          );
        }
      }
    }
    // Yarım kelime tamamlaması yoksa veya yazılan kelime zaten tamamlanmış bir
    // vardiya kelimesiyse "sonraki kelime" önerisi denenir — bkz. _suggestNextWordState.
    next ??= _suggestNextWordState(controller, isEditing: isEditing);
    _wordSuggestions.value = next;
    _syncNextWordKeyHandler(next);
  }

  /// İmlecin MUTLAK sonunda olduğu ve az önce tamamlanmış bir token
  /// (ShiftSuccessorBuilder.tokenPattern) geçmiş vardiya raporlarında
  /// bilinen bir anahtarsa, ondan sonra en sık gelen kelimeleri önerir
  /// (bkz. ShiftSuccessorService). _suggestWords'ten (yarım kelime
  /// tamamlama) farklı olarak imleç bir kelimenin ortasında DEĞİL, metnin
  /// tam sonunda olmalı — "İmleç metin ortasındayken öneri gösterilmemeli"
  /// kuralı burada uygulanır. Ayarlar'da artık ayrı bir anahtarı yok — bu
  /// özellik arka planda her zaman hazır tutulur (bkz.
  /// shift_successor_provider.dart) ve yalnızca VARDİYA RAPORU aktifken
  /// gösterilir.
  _WordSuggestions? _suggestNextWordState(
    TextEditingController controller, {
    required bool isEditing,
  }) {
    if (!isEditing) return null;
    if (ref.read(settingsProvider).isVardiyaRaporuEnabled) {
      return null;
    }
    final selection = controller.selection;
    if (!selection.isValid || !selection.isCollapsed) return null;
    final text = controller.text;
    final caret = selection.baseOffset;
    if (caret != text.length) return null;
    final completedTokens = _lastCompletedTokens(text, 2);
    final token = completedTokens.isEmpty ? null : completedTokens.last;
    if (token != null) {
      final priorToken = completedTokens.length > 1
          ? completedTokens[completedTokens.length - 2]
          : null;
      final words = ref
          .read(shiftSuccessorServiceProvider)
          .successorsOf(token, priorToken: priorToken);
      if (words.isNotEmpty) {
        return _WordSuggestions(
          controller: controller,
          prefix: WordPrefix(start: text.length, end: text.length, text: ''),
          words: words,
          isNextWord: true,
        );
      }
    }
    // Tamamlanmış token eşleşmesi yoksa ama kullanıcı "/" içeren bir vardiya
    // ifadesinin ("B/C" gibi) ilk harfini yazıyorsa 2 harf sınırını yok sayıp
    // yarım kelime tamamlama olarak öner.
    final prefix = TurkishText.currentWordPrefix(text, caret);
    if (prefix != null) {
      final beforePrefixTokens = _lastCompletedTokens(
        text.substring(0, prefix.start),
        2,
      );
      final prevToken = beforePrefixTokens.isEmpty
          ? null
          : beforePrefixTokens.last;
      final priorToken = beforePrefixTokens.length > 1
          ? beforePrefixTokens[beforePrefixTokens.length - 2]
          : null;
      final symbolWords = ref
          .read(shiftSuccessorServiceProvider)
          .matchingSymbolTerms(
            prefix.text,
            previousToken: prevToken,
            priorToken: priorToken,
          );
      if (symbolWords.isNotEmpty) {
        return _WordSuggestions(
          controller: controller,
          prefix: prefix,
          words: symbolWords,
        );
      }
    }
    return null;
  }

  // Son token'ı ararken taranacak en fazla karakter sayısı — tüm metni her
  // tuş vuruşunda taramaktan kaçınmak için (bkz. teknik beklenti: öneri
  // hesaplama 20ms altında). Gerçekçi kod token'larının (ör.
  // "EO-A320-2560-088") bu pencereden kesilmesi beklenmez.
  static const int _kLastTokenScanWindow = 120;

  /// Metnin sonuna kadar olan en fazla [count] tamamlanmış token'ı (en
  /// eskiden en yeniye sırayla) döndürür. Ard arda boşluk/noktalama olsa da
  /// ("Ard arda boşluklarda son anlamlı token'ı kullan" kuralı) en son
  /// eşleşen token(lar) kullanılır; noktalama bitişik yazılsa da token'ın
  /// kendisi (regex dışında kalan kısım hariç) döner. İki kelimelik bağlam
  /// ("sonraki kelime" tahmininin yalnızca son kelimeye değil, ondan
  /// ÖNCEKİ kelimeye de bakması) için kullanılır — bkz.
  /// [ShiftSuccessorService.successorsOf]'un `priorToken` parametresi.
  static List<String> _lastCompletedTokens(String text, int count) {
    if (text.isEmpty) return const [];
    final start = text.length > _kLastTokenScanWindow
        ? text.length - _kLastTokenScanWindow
        : 0;
    final upperTail = TurkishText.toUpper(text.substring(start));
    final matches = ShiftSuccessorBuilder.tokenPattern
        .allMatches(upperTail)
        .toList();
    if (matches.isEmpty) return const [];
    final tail = matches.length > count
        ? matches.sublist(matches.length - count)
        : matches;
    return [for (final m in tail) m.group(0)!];
  }

  /// [_handleNextWordKeyEvent]'i yalnızca "sonraki kelime" önerisi
  /// gösterilirken kaydeder/kaldırır — yarım kelime tamamlamasının mevcut
  /// (yalnızca dokunma ile seçilen) davranışını etkilemez.
  void _syncNextWordKeyHandler(_WordSuggestions? state) {
    final shouldBeRegistered = state?.isNextWord == true;
    if (shouldBeRegistered && !_nextWordKeyHandlerRegistered) {
      HardwareKeyboard.instance.addHandler(_handleNextWordKeyEvent);
      _nextWordKeyHandlerRegistered = true;
    } else if (!shouldBeRegistered && _nextWordKeyHandlerRegistered) {
      HardwareKeyboard.instance.removeHandler(_handleNextWordKeyEvent);
      _nextWordKeyHandlerRegistered = false;
    }
  }

  /// "Sonraki kelime" çubuğu açıkken ok tuşları/Tab/Escape'i TextField'a
  /// ulaşmadan önce yakalar (bkz. _handleSlashMenuKeyEvent'teki aynı desen).
  /// Enter KASITLI OLARAK burada ele alınmaz: not yazarken Enter'ın en
  /// yaygın anlamı "yeni satıra geç"tir — çubuk açıkken bunu öneri kabul
  /// etmeye çevirmek, kullanıcı sadece yeni satıra geçmek isterken istenmeyen
  /// bir kelime eklenmesine yol açıyordu (bildirilen hata). Enter, hiç
  /// yakalanmadan TextField'ın kendi varsayılan davranışına (yeni satır)
  /// düşer. Kabul için yalnızca Tab veya çipe dokunma/tıklama kullanılır.
  bool _handleNextWordKeyEvent(KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) return false;
    final state = _wordSuggestions.value;
    if (state == null || !state.isNextWord) return false;
    final key = event.logicalKey;

    if (key == LogicalKeyboardKey.arrowRight ||
        key == LogicalKeyboardKey.arrowDown) {
      _wordSuggestions.value = state.copyWith(
        highlightedIndex: math.min(
          state.words.length - 1,
          state.highlightedIndex + 1,
        ),
      );
      return true;
    }
    if (key == LogicalKeyboardKey.arrowLeft ||
        key == LogicalKeyboardKey.arrowUp) {
      _wordSuggestions.value = state.copyWith(
        highlightedIndex: math.max(0, state.highlightedIndex - 1),
      );
      return true;
    }
    if (key == LogicalKeyboardKey.tab) {
      if (event is KeyDownEvent) {
        final activeNote = ref.read(activeNoteProvider);
        if (activeNote != null) {
          final index = math.min(
            state.words.length - 1,
            math.max(0, state.highlightedIndex),
          );
          _applyWordSuggestion(activeNote, state.words[index]);
        }
      }
      return true;
    }
    if (key == LogicalKeyboardKey.escape) {
      if (event is KeyDownEvent) _hideWordSuggestions();
      return true;
    }
    return false;
  }

  /// Öneri çubuğundaki bir kelimeyi uygular. Yarım kelime tamamlamasında
  /// imlecin altındaki kelimenin yerine geçer; "sonraki kelime" önerisinde
  /// ([_WordSuggestions.isNextWord]) metnin sonuna tek boşluk + kelime
  /// olarak eklenir (metin zaten boşlukla bitiyorsa boşluk tekrarlanmaz).
  /// İmleci kelimenin sonuna taşır; odak düzenleyicide kalır.
  void _applyWordSuggestion(model.InknoteModel activeNote, String word) {
    final suggestions = _wordSuggestions.value;
    if (suggestions == null) return;
    final controller = suggestions.controller;
    final String insert;
    if (suggestions.isNextWord) {
      final text = controller.text;
      final needsLeadingSpace =
          text.isNotEmpty && !text.endsWith(' ') && !text.endsWith('\n');
      insert = (needsLeadingSpace ? ' ' : '') + word;
    } else {
      // Öneri, yazım formatter'ından geçmeden eklendiği için VARDİYA RAPORU
      // açıkken burada büyük harfe çevrilir.
      insert = ref.read(settingsProvider).isVardiyaRaporuEnabled
          ? TurkishText.toUpper(word)
          : word;
    }
    final newText = controller.text.replaceRange(
      suggestions.prefix.start,
      suggestions.prefix.end,
      insert,
    );
    controller.value = TextEditingValue(
      text: newText,
      selection: TextSelection.collapsed(
        offset: suggestions.prefix.start + insert.length,
      ),
    );
    if (identical(controller, _textController)) {
      final textData = activeNote.texts
          .where((t) => t.id == _activeEditingTextId)
          .firstOrNull;
      if (textData != null) {
        _handleActiveTextChanged(activeNote, textData, newText);
      }
    }
  }

  /// Metin kutusunun canlı değişikliğini modele yazar. Klavye girdisi ve öneri
  /// seçimi aynı yolu kullanır.
  void _handleActiveTextChanged(
    model.InknoteModel activeNote,
    model.TextData textData,
    String value,
  ) {
    final oldHeight = _effectiveTextHeight(textData);
    textData.text = value;
    final newHeight = _measureTextContentHeight(
      text: value,
      textData: textData,
    );
    textData.height = newHeight;
    _shiftBlocksBelow(activeNote, textData.y, newHeight - oldHeight);
    activeNote.updatedAt = DateTime.now();
    ref.read(notesProvider.notifier).updateNote(activeNote);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _textFocusNode.hasFocus) {
        _adjustForKeyboard();
      }
    });
  }

  // ------------------------------------------------------------------
  // "/" blok ekleme menüsü (Notion tarzı slash command). Yalnızca ana metin
  // düzenleyicisinde ([_textController]) çalışır — checklist satırları için
  // kapsam dışı bırakıldı (bkz. plan dosyası, "Explicitly out of scope").

  // Harf VE rakam kabul eder (\p{N}) — "h1"/"h2"/"h3" gibi anahtar
  // kelimelerle filtrelenebilmesi için (bkz. _slashMenuOptions keywords).
  // Boşluk veya ikinci "/" yazılır yazılmaz menü kapanır.
  static final RegExp _kSlashTriggerPattern = RegExp(
    r'^/([\p{L}\p{N}]*)$',
    unicode: true,
  );

  static const double _kHeading1FontSize = 20.0;
  static const double _kHeading2FontSize = 16.0;
  static const double _kHeading3FontSize = 14.0;

  static const List<BlockMenuOption> _slashMenuOptions = [
    BlockMenuOption(
      id: BlockMenuOptionId.text,
      icon: Icons.notes,
      label: 'Metin',
      keywords: ['metin', 'paragraf', 'text'],
    ),
    BlockMenuOption(
      id: BlockMenuOptionId.heading1,
      icon: Icons.title,
      label: 'Başlık 1',
      keywords: ['baslik', 'h1', 'heading'],
    ),
    BlockMenuOption(
      id: BlockMenuOptionId.heading2,
      icon: Icons.title,
      label: 'Başlık 2',
      keywords: ['baslik', 'h2', 'heading'],
    ),
    BlockMenuOption(
      id: BlockMenuOptionId.heading3,
      icon: Icons.title,
      label: 'Başlık 3',
      keywords: ['baslik', 'h3', 'heading'],
    ),
    BlockMenuOption(
      id: BlockMenuOptionId.bulletedList,
      icon: Icons.format_list_bulleted,
      label: 'Madde işaretli liste',
      keywords: ['madde', 'liste', 'bullet'],
    ),
    BlockMenuOption(
      id: BlockMenuOptionId.numberedList,
      icon: Icons.format_list_numbered,
      label: 'Numaralı liste',
      keywords: ['numara', 'liste', 'sirali', 'numbered'],
    ),
    BlockMenuOption(
      id: BlockMenuOptionId.todoList,
      icon: Icons.checklist,
      label: 'Yapılacaklar listesi',
      keywords: ['yapilacak', 'checklist', 'todo', 'gorev'],
    ),
    BlockMenuOption(
      id: BlockMenuOptionId.quote,
      icon: Icons.format_quote,
      label: 'Alıntı',
      keywords: ['alinti', 'quote'],
    ),
    BlockMenuOption(
      id: BlockMenuOptionId.callout,
      icon: Icons.lightbulb_outline,
      label: 'Not kutusu',
      keywords: ['not', 'kutu', 'callout'],
    ),
    BlockMenuOption(
      id: BlockMenuOptionId.divider,
      icon: Icons.horizontal_rule,
      label: 'Ayırıcı',
      keywords: ['ayirici', 'divider', 'cizgi'],
    ),
    BlockMenuOption(
      id: BlockMenuOptionId.toggleList,
      icon: Icons.arrow_right,
      label: 'Katlanır liste',
      keywords: ['katlanir', 'liste', 'toggle'],
    ),
    BlockMenuOption(
      id: BlockMenuOptionId.table,
      icon: Icons.table_chart_outlined,
      label: 'Tablo',
      keywords: ['tablo', 'table', 'grid', 'izgara'],
    ),
    BlockMenuOption(
      id: BlockMenuOptionId.bookmark,
      icon: Icons.bookmark_border,
      label: 'Yer işareti',
      keywords: ['yer', 'isareti', 'bookmark', 'link', 'url'],
    ),
    BlockMenuOption(
      id: BlockMenuOptionId.embed,
      icon: Icons.integration_instructions_outlined,
      label: 'Gömülü içerik',
      keywords: ['gomulu', 'embed', 'icerik'],
    ),
    BlockMenuOption(
      id: BlockMenuOptionId.file,
      icon: Icons.attach_file,
      label: 'Dosya eki',
      keywords: ['dosya', 'ek', 'file', 'attachment'],
    ),
    BlockMenuOption(
      id: BlockMenuOptionId.codeBlock,
      icon: Icons.code,
      label: 'Kod bloğu',
      keywords: ['kod', 'code', 'blok'],
    ),
  ];

  List<BlockMenuOption> _filteredSlashMenuOptions(String filter) {
    if (filter.isEmpty) return _slashMenuOptions;
    final folded = TurkishText.foldKey(filter);
    return _slashMenuOptions
        .where(
          (o) =>
              TurkishText.foldKey(o.label).contains(folded) ||
              o.keywords.any((k) => TurkishText.foldKey(k).contains(folded)),
        )
        .toList();
  }

  /// `_textController`'daki her değişiklikte imlecin bulunduğu SATIRIN "/"
  /// ile başlayıp başlamadığını kontrol eder (bkz. _kSlashTriggerPattern).
  /// Yalnızca harften oluşan bir filtre kabul edilir — bir boşluk/ikinci "/"
  /// yazılır yazılmaz menü kapanır (Notion'ın kendi davranışıyla aynı).
  void _onSlashMenuChanged() {
    final textId = _activeEditingTextId;
    if (textId == null || !_textFocusNode.hasFocus) {
      _closeSlashMenu();
      return;
    }
    final selection = _textController.selection;
    if (!selection.isValid || !selection.isCollapsed) {
      _closeSlashMenu();
      return;
    }
    final text = _textController.text;
    final caret = selection.baseOffset;
    // caret == 0 iken `lastIndexOf('\n', -1)` RangeError fırlatır (geçerli
    // aralık dışı) — bu durumda satır zaten metnin en başından başlar.
    final lineStart = caret <= 0 ? 0 : text.lastIndexOf('\n', caret - 1) + 1;
    final line = text.substring(lineStart, caret);
    final match = _kSlashTriggerPattern.firstMatch(line);
    if (match == null) {
      _closeSlashMenu();
      return;
    }
    final filter = match.group(1) ?? '';
    final current = _slashMenuState.value;
    if (current != null &&
        current.textId == textId &&
        current.lineStart == lineStart) {
      if (current.filter != filter) {
        _slashMenuState.value = current.copyWith(
          filter: filter,
          highlightedIndex: 0,
        );
      }
    } else {
      _slashMenuState.value = _SlashMenuState(
        textId: textId,
        lineStart: lineStart,
        filter: filter,
        highlightedIndex: 0,
      );
      _registerSlashMenuKeyHandler();
    }
  }

  void _closeSlashMenu() {
    if (_slashMenuState.value == null) return;
    _slashMenuState.value = null;
    _unregisterSlashMenuKeyHandler();
  }

  void _registerSlashMenuKeyHandler() {
    if (_slashMenuKeyHandlerRegistered) return;
    HardwareKeyboard.instance.addHandler(_handleSlashMenuKeyEvent);
    _slashMenuKeyHandlerRegistered = true;
  }

  void _unregisterSlashMenuKeyHandler() {
    if (!_slashMenuKeyHandlerRegistered) return;
    HardwareKeyboard.instance.removeHandler(_handleSlashMenuKeyEvent);
    _slashMenuKeyHandlerRegistered = false;
  }

  /// Menü açıkken ok tuşları/Enter/Escape'i TextField'a ulaşmadan önce
  /// yakalar (global bir `HardwareKeyboard` dinleyicisiyle — bkz. yorum
  /// yukarıda `_slashMenuKeyHandlerRegistered` alanında). Bu, web
  /// sürümünde Enter'ın hem menüden seçim yapıp hem de TextField'ın kendi
  /// Enter davranışına (yeni satır/blok) düşmesiyle oluşan, orada
  /// `stopPropagation` eksikliğinden kaynaklanan hatayı baştan önler:
  /// burada tuş TextField'a HİÇ ULAŞMAZ.
  bool _handleSlashMenuKeyEvent(KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) return false;
    final state = _slashMenuState.value;
    if (state == null) return false;
    final key = event.logicalKey;
    final options = _filteredSlashMenuOptions(state.filter);

    if (key == LogicalKeyboardKey.arrowDown) {
      if (options.isNotEmpty) {
        _slashMenuState.value = state.copyWith(
          highlightedIndex: math.min(
            options.length - 1,
            state.highlightedIndex + 1,
          ),
        );
      }
      return true;
    }
    if (key == LogicalKeyboardKey.arrowUp) {
      if (options.isNotEmpty) {
        _slashMenuState.value = state.copyWith(
          highlightedIndex: math.max(0, state.highlightedIndex - 1),
        );
      }
      return true;
    }
    if (key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter) {
      if (event is KeyDownEvent && options.isNotEmpty) {
        final activeNote = ref.read(activeNoteProvider);
        if (activeNote != null) {
          final index = math.min(
            options.length - 1,
            math.max(0, state.highlightedIndex),
          );
          _handleSlashMenuSelect(activeNote, options[index]);
        }
      }
      return true;
    }
    if (key == LogicalKeyboardKey.escape) {
      if (event is KeyDownEvent) _closeSlashMenu();
      return true;
    }
    return false;
  }

  /// Seçilen blok türünü uygular: önce geçerli satırdaki "/filtre" metnini
  /// kaldırır (bkz. _applyWordSuggestion'daki aynı replaceRange deseni),
  /// sonra türe göre dallanır.
  void _handleSlashMenuSelect(
    model.InknoteModel activeNote,
    BlockMenuOption option,
  ) {
    final state = _slashMenuState.value;
    _closeSlashMenu();
    if (state == null) return;
    final textData = activeNote.texts
        .where((t) => t.id == state.textId)
        .firstOrNull;
    if (textData == null) return;
    final text = _textController.text;
    final caret = _textController.selection.baseOffset;
    if (caret < 0 || caret > text.length || state.lineStart > caret) return;
    final stripped = text.replaceRange(state.lineStart, caret, '');
    _textController.value = TextEditingValue(
      text: stripped,
      selection: TextSelection.collapsed(offset: state.lineStart),
    );
    _handleActiveTextChanged(activeNote, textData, stripped);

    switch (option.id) {
      case BlockMenuOptionId.text:
        break;
      case BlockMenuOptionId.heading1:
        _setActiveTextFontSize(activeNote, _kHeading1FontSize);
        break;
      case BlockMenuOptionId.heading2:
        _setActiveTextFontSize(activeNote, _kHeading2FontSize);
        break;
      case BlockMenuOptionId.heading3:
        _setActiveTextFontSize(activeNote, _kHeading3FontSize);
        break;
      case BlockMenuOptionId.bulletedList:
        _convertActiveTextToChecklist(activeNote, asBulletList: true);
        break;
      case BlockMenuOptionId.numberedList:
        _convertActiveTextToChecklist(activeNote, asNumberedList: true);
        break;
      case BlockMenuOptionId.todoList:
        _convertActiveTextToChecklist(activeNote);
        break;
      case BlockMenuOptionId.quote:
        _setActiveTextStyle(activeNote, isQuote: true, calloutEmoji: null);
        break;
      case BlockMenuOptionId.callout:
        _setActiveTextStyle(activeNote, isQuote: false, calloutEmoji: '💡');
        break;
      case BlockMenuOptionId.divider:
        _insertDivider(activeNote);
        break;
      case BlockMenuOptionId.toggleList:
        _insertToggle(activeNote);
        break;
      case BlockMenuOptionId.table:
        _insertTable(activeNote);
        break;
      case BlockMenuOptionId.bookmark:
        _insertBookmark(activeNote);
        break;
      case BlockMenuOptionId.embed:
        _insertEmbed(activeNote);
        break;
      case BlockMenuOptionId.codeBlock:
        _insertCodeBlock(activeNote);
        break;
      case BlockMenuOptionId.file:
        // Dosya seçici asenkron olduğundan burada beklenmez (bkz.
        // _insertFileAttachment yorumu) — fire-and-forget.
        unawaited(_insertFileAttachment(activeNote));
        break;
      default:
        // Sonraki fazlarda eklenecek blok türleri (ör. image: henüz "/"
        // menüsünde listelenmiyor) — menüde henüz listelenmiyor.
        break;
    }
  }

  /// Aktif düzenlenen metin kutusunun fontSize'ını geri alınabilir şekilde
  /// değiştirir — `_showHeadingMenu`'nün eskiden undo kaydı PUSH ETMEYEN
  /// canlı-mutasyon dalının yerini alır (bkz. plan: "add the UndoableAction
  /// it currently lacks"), hem toolbar'daki "Başlık" düğmesi hem de "/"
  /// menüsü bunu kullanır.
  void _setActiveTextFontSize(model.InknoteModel activeNote, double newSize) {
    final activeId = _activeEditingTextId;
    if (activeId == null) return;
    final text = activeNote.texts.where((t) => t.id == activeId).firstOrNull;
    if (text == null || text.fontSize == newSize) return;
    final oldSize = text.fontSize;
    _applyActiveTextFontSize(activeNote, activeId, newSize);
    ref
        .read(canvasHistoryProvider.notifier)
        .push(
          UndoableAction(
            undo: () => _applyActiveTextFontSize(activeNote, activeId, oldSize),
            redo: () => _applyActiveTextFontSize(activeNote, activeId, newSize),
          ),
        );
  }

  void _applyActiveTextFontSize(
    model.InknoteModel activeNote,
    String textId,
    double size,
  ) {
    if (!mounted) return;
    final text = activeNote.texts.where((t) => t.id == textId).firstOrNull;
    if (text == null) return;
    setState(() {
      final oldHeight = _effectiveTextHeight(text);
      text.fontSize = size;
      final newHeight = _requiredTextHeight(text);
      text.height = newHeight;
      _shiftBlocksBelow(activeNote, text.y, newHeight - oldHeight);
      activeNote.updatedAt = DateTime.now();
    });
    ref.read(notesProvider.notifier).updateNote(activeNote);
  }

  /// Aktif metnin Alıntı/Not kutusu varyantını geri alınabilir şekilde
  /// değiştirir (bkz. TextData.isQuote/calloutEmoji — ikisi birbirini
  /// dışlar, tek bir undo adımında birlikte değişir).
  void _setActiveTextStyle(
    model.InknoteModel activeNote, {
    required bool isQuote,
    required String? calloutEmoji,
  }) {
    final activeId = _activeEditingTextId;
    if (activeId == null) return;
    final text = activeNote.texts.where((t) => t.id == activeId).firstOrNull;
    if (text == null) return;
    if (text.isQuote == isQuote && text.calloutEmoji == calloutEmoji) return;
    final oldIsQuote = text.isQuote;
    final oldCalloutEmoji = text.calloutEmoji;
    _applyActiveTextStyle(
      activeNote,
      activeId,
      isQuote: isQuote,
      calloutEmoji: calloutEmoji,
    );
    ref
        .read(canvasHistoryProvider.notifier)
        .push(
          UndoableAction(
            undo: () => _applyActiveTextStyle(
              activeNote,
              activeId,
              isQuote: oldIsQuote,
              calloutEmoji: oldCalloutEmoji,
            ),
            redo: () => _applyActiveTextStyle(
              activeNote,
              activeId,
              isQuote: isQuote,
              calloutEmoji: calloutEmoji,
            ),
          ),
        );
  }

  void _applyActiveTextStyle(
    model.InknoteModel activeNote,
    String textId, {
    required bool isQuote,
    required String? calloutEmoji,
  }) {
    if (!mounted) return;
    final text = activeNote.texts.where((t) => t.id == textId).firstOrNull;
    if (text == null) return;
    setState(() {
      text.isQuote = isQuote;
      text.calloutEmoji = calloutEmoji;
      activeNote.updatedAt = DateTime.now();
    });
    ref.read(notesProvider.notifier).updateNote(activeNote);
  }

  // ------------------------------------------------------------------
  // Matematik bloğu — MyScript iink ile el yazısından tanınan (ve isteğe
  // bağlı olarak çözülen) matematik ifadesi (bkz. MathBlockData,
  // math_recognition_service.dart). Gerçek native backend henüz yok
  // (UnavailableMathBackend) — dialog bunu açık bir hata mesajıyla gösterir.

  /// Araç çubuğundaki "Matematik" düğmesiyle açılan, el yazısı yakalayıp
  /// MyScript'e (henüz yapılandırılmamışsa açık bir hatayla) tanıtan diyalog.
  /// Kullanıcı "Ekle"ye basarsa sonucu sayfaya bir [model.MathBlockData]
  /// olarak yerleştirir (bkz. _insertDivider ile aynı undo/redo deseni).
  Future<void> _openMathInputDialog(model.InknoteModel activeNote) async {
    _commitAnyActiveEdit(activeNote);
    final recognizer = ref.read(mathRecognitionServiceProvider);
    final result = await showDialog<_MathDialogResult>(
      context: context,
      builder: (_) => _MathInkPadDialog(recognizer: recognizer),
    );
    if (result == null || !mounted) return;

    const size = Size(260.0, 90.0);
    final placed = _findFreeSpot(
      Offset(_kPageContentLeft, 0),
      size,
      activeNote,
    );
    final block = model.MathBlockData(
      id: DateTime.now().millisecondsSinceEpoch.toString(),
      x: placed.dx,
      y: placed.dy,
      width: size.width,
      height: size.height,
      latex: result.latex,
      plainResult: result.result,
    );
    setState(() {
      activeNote.mathBlocks.add(block);
      activeNote.updatedAt = DateTime.now();
    });
    ref.read(notesProvider.notifier).updateNote(activeNote);
    ref
        .read(canvasHistoryProvider.notifier)
        .push(
          UndoableAction(
            tag: block.id,
            undo: () => _removeMathBlockById(activeNote, block.id),
            redo: () => _reinsertMathBlock(activeNote, block),
          ),
        );
  }

  void _removeMathBlockById(model.InknoteModel activeNote, String id) {
    if (!mounted) return;
    setState(() {
      activeNote.mathBlocks.removeWhere((m) => m.id == id);
      activeNote.updatedAt = DateTime.now();
    });
    ref.read(notesProvider.notifier).updateNote(activeNote);
  }

  void _reinsertMathBlock(
    model.InknoteModel activeNote,
    model.MathBlockData block,
  ) {
    if (!mounted) return;
    setState(() {
      if (!activeNote.mathBlocks.any((m) => m.id == block.id)) {
        activeNote.mathBlocks.add(block);
      }
      activeNote.updatedAt = DateTime.now();
    });
    ref.read(notesProvider.notifier).updateNote(activeNote);
  }

  Future<void> _confirmDeleteMathBlock(
    model.InknoteModel activeNote,
    String id,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Matematik Bloğunu Sil'),
        content: const Text('Bu matematik ifadesini silmek istiyor musunuz?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Vazgeç'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Sil'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final block = activeNote.mathBlocks.where((m) => m.id == id).firstOrNull;
    if (block == null) return;
    _removeMathBlockById(activeNote, id);
    ref
        .read(canvasHistoryProvider.notifier)
        .push(
          UndoableAction(
            undo: () => _reinsertMathBlock(activeNote, block),
            redo: () => _removeMathBlockById(activeNote, id),
          ),
        );
  }

  /// Sayfadaki tüm matematik bloklarını çizer (bkz. _buildDividerOverlays ile
  /// aynı "zoom'lu, salt-okunur Stack katmanı" düzeni).
  Widget _buildMathBlockOverlays(model.InknoteModel activeNote) {
    final theme = Theme.of(context);
    return Positioned.fill(
      child: Stack(
        clipBehavior: Clip.none,
        children: activeNote.mathBlocks.map((m) {
          final selected = m.id == _selectedMathBlockId;
          return Positioned(
            left: m.x,
            top: m.y,
            width: m.width,
            height: m.height,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  child: Container(
                    width: double.infinity,
                    height: double.infinity,
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: theme.colorScheme.surfaceContainerHighest,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: selected
                            ? theme.colorScheme.primary
                            : theme.colorScheme.outlineVariant,
                        width: selected ? 2 : 1,
                      ),
                    ),
                    child: FittedBox(
                      fit: BoxFit.contain,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Math.tex(
                            m.latex,
                            textStyle: TextStyle(
                              fontSize: 18,
                              color: Color(m.colorValue),
                            ),
                            onErrorFallback: (_) => Text(m.latex),
                          ),
                          if (m.plainResult != null) ...[
                            const SizedBox(width: 8),
                            Text(
                              '= ${m.plainResult}',
                              style: theme.textTheme.titleMedium,
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
                if (selected)
                  Positioned(
                    right: -14,
                    top: -14,
                    width: _mathDeleteSize,
                    height: _mathDeleteSize,
                    child: Container(
                      decoration: BoxDecoration(
                        color: theme.colorScheme.error,
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        Icons.delete_outline,
                        size: 16,
                        color: theme.colorScheme.onError,
                      ),
                    ),
                  ),
                if (selected)
                  Positioned(
                    right: -8,
                    bottom: -8,
                    child: Container(
                      width: 16,
                      height: 16,
                      decoration: BoxDecoration(
                        color: theme.colorScheme.primary,
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: theme.colorScheme.surface,
                          width: 2,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          );
        }).toList(),
      ),
    );
  }

  // ------------------------------------------------------------------
  // Ayırıcı (Divider) — "/" blok menüsünden eklenen, düzenlenemeyen yatay
  // çizgi bloğu (bkz. DividerData). Metin/checklist gibi akış bloğu: yalnızca
  // y anlamlı, _findFreeSpot ile yerleştirilir (bkz. _measureDividerBounds).

  /// Aktif metin kutusunun (artık muhtemelen boş kalan) yerine bir ayırıcı
  /// ekler, ardından Notion'daki gibi hemen altında yazılabilir yeni bir boş
  /// metin kutusu açar.
  void _insertDivider(model.InknoteModel activeNote) {
    final textId = _activeEditingTextId;
    if (textId == null) return;
    final textData = activeNote.texts.where((t) => t.id == textId).firstOrNull;
    if (textData == null) return;
    final anchorY = textData.y;

    if (textData.text.trim().isEmpty && _newlyCreatedTextId == textId) {
      // Hayalet kutu: hiç içerik girilmeden terk edildi, oluşturma kaydı da
      // undo/redo'dan silinir (bkz. _commitActiveTextEdit'teki aynı desen).
      activeNote.texts.removeWhere((t) => t.id == textId);
      ref.read(canvasHistoryProvider.notifier).cancelIfLast(textId);
      setState(() {
        _activeEditingTextId = null;
        _newlyCreatedTextId = null;
        activeNote.updatedAt = DateTime.now();
      });
      ref.read(notesProvider.notifier).updateNote(activeNote);
    } else {
      _commitActiveTextEdit(activeNote);
    }
    // NOT: burada kasıtlı olarak _textFocusNode.unfocus() ÇAĞRILMAZ — odak
    // aynı node üzerinde kalıp aşağıdaki _createNewText zaten onu yeniden
    // talep edecek (bkz. _focusTextNode). Aradaki unfocus() daha önce bir
    // yarış durumuna yol açıyordu: "/" menüsündeki fare tıklaması, aktif
    // metin kutusunun TapRegion'ının DIŞINDA sayıldığından onTapOutside'ı da
    // tetikler; o callback bir sonraki frame'e ertelenmiş hâlde
    // `_textFocusNode.hasFocus` kontrolü yapar — unfocus() çağrılmışsa bu
    // kontrol yanlışlıkla false bulunup _commitActiveTextEdit'i TEKRAR,
    // ama bu kez YENİ oluşturulan (henüz taze) metin kutusu üzerinde
    // çalıştırıp onu hemen siliyordu.
    final placed = _findFreeSpot(
      Offset(_kPageContentLeft, anchorY),
      const Size(_kTextBoxWidth, _kDividerHeight),
      activeNote,
    );
    final divider = model.DividerData(
      id: DateTime.now().millisecondsSinceEpoch.toString(),
      y: placed.dy,
    );
    setState(() {
      activeNote.dividers.add(divider);
      activeNote.updatedAt = DateTime.now();
    });
    ref.read(notesProvider.notifier).updateNote(activeNote);
    ref
        .read(canvasHistoryProvider.notifier)
        .push(
          UndoableAction(
            tag: divider.id,
            undo: () => _removeDividerById(activeNote, divider.id),
            redo: () => _reinsertDivider(activeNote, divider),
          ),
        );

    _createNewText(
      Offset(_kPageContentLeft, placed.dy + _kDividerHeight),
      activeNote,
    );
  }

  void _removeDividerById(model.InknoteModel activeNote, String id) {
    if (!mounted) return;
    setState(() {
      activeNote.dividers.removeWhere((d) => d.id == id);
      activeNote.updatedAt = DateTime.now();
    });
    ref.read(notesProvider.notifier).updateNote(activeNote);
  }

  void _reinsertDivider(
    model.InknoteModel activeNote,
    model.DividerData divider,
  ) {
    if (!mounted) return;
    setState(() {
      if (!activeNote.dividers.any((d) => d.id == divider.id)) {
        activeNote.dividers.add(divider);
      }
      activeNote.updatedAt = DateTime.now();
    });
    ref.read(notesProvider.notifier).updateNote(activeNote);
  }

  /// Sayfadaki tüm ayırıcıları çizer (bkz. _buildTextOverlays ile aynı
  /// "zoom'lu, salt-okunur Stack katmanı" düzeni). Tek etkileşimi uzun
  /// basışla silme onayıdır (bkz. checklist bloklarının aynı deseni).
  Widget _buildDividerOverlays(model.InknoteModel activeNote) {
    final theme = Theme.of(context);
    return Positioned.fill(
      child: Stack(
        clipBehavior: Clip.none,
        children: activeNote.dividers.map((d) {
          return Positioned(
            left: _kPageContentLeft,
            top: d.y,
            width: _kTextBoxWidth,
            height: _kDividerHeight,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onLongPress: () => _confirmDeleteDivider(activeNote, d.id),
              child: Center(
                child: Divider(
                  color: theme.colorScheme.outlineVariant,
                  thickness: 1,
                ),
              ),
            ),
          );
        }).toList(),
      ),
    );
  }

  Future<void> _confirmDeleteDivider(
    model.InknoteModel activeNote,
    String id,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Ayırıcıyı Sil'),
        content: const Text('Bu ayırıcıyı silmek istiyor musunuz?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Vazgeç'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Sil'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final divider = activeNote.dividers.where((d) => d.id == id).firstOrNull;
    if (divider == null) return;
    _removeDividerById(activeNote, id);
    ref
        .read(canvasHistoryProvider.notifier)
        .push(
          UndoableAction(
            undo: () => _reinsertDivider(activeNote, divider),
            redo: () => _removeDividerById(activeNote, id),
          ),
        );
  }

  // ------------------------------------------------------------------
  // Katlanır liste (Toggle) — "/" blok menüsünden eklenen, bir başlık ve
  // genişletilince görünen bir gövdeden oluşan blok (bkz. ToggleData).
  // Notion'daki gibi rastgele iç içe bloklar DEĞİL — tek başlık + tek gövde
  // ile sınırlı bilinçli bir uyarlama (bkz. plan dosyası).

  double _toggleFieldWidth(model.ToggleData t) =>
      (t.width - 2 * _kTextHorizontalPadding - 28).clamp(1.0, double.infinity);

  TextStyle get _toggleBodyStyle => TextStyle(
    fontFamily: kNoteFontFamily,
    fontSize: _getVisualFontSize(12.0),
    height: _kTextLineHeightMultiplier,
  );

  double _measureToggleFieldHeight(String text, double width) {
    final painter = TextPainter(
      text: TextSpan(text: text.isEmpty ? ' ' : text, style: _toggleBodyStyle),
      textDirection: TextDirection.ltr,
      textScaler: _kCanvasTextScaler,
      strutStyle: StrutStyle(
        fontFamily: kNoteFontFamily,
        fontSize: _getVisualFontSize(12.0),
        height: _kTextLineHeightMultiplier,
        forceStrutHeight: true,
      ),
    )..layout(maxWidth: width);
    return math.max(
      _kLineHeight - 4.0,
      painter.height + 2 * _kTextVerticalPadding,
    );
  }

  double _measureToggleHeight(model.ToggleData t) {
    final width = _toggleFieldWidth(t);
    final titleHeight = _measureToggleFieldHeight(t.title, width);
    if (!t.isExpanded) return titleHeight;
    return titleHeight + _measureToggleFieldHeight(t.body, width);
  }

  Rect _measureToggleBounds(model.ToggleData t) {
    return Rect.fromLTWH(t.x, t.y, t.width, _measureToggleHeight(t));
  }

  /// Aktif metin kutusunun (artık muhtemelen boş kalan) yerine bir katlanır
  /// liste ekler (bkz. _insertDivider ile aynı "kutuyu temizle, yeni bloğu
  /// aynı y'ye yerleştir" deseni), ardından başlık alanını düzenlemeye açar.
  void _insertToggle(model.InknoteModel activeNote) {
    final textId = _activeEditingTextId;
    if (textId == null) return;
    final textData = activeNote.texts.where((t) => t.id == textId).firstOrNull;
    if (textData == null) return;
    final anchorY = textData.y;

    if (textData.text.trim().isEmpty && _newlyCreatedTextId == textId) {
      activeNote.texts.removeWhere((t) => t.id == textId);
      ref.read(canvasHistoryProvider.notifier).cancelIfLast(textId);
      setState(() {
        _activeEditingTextId = null;
        _newlyCreatedTextId = null;
        activeNote.updatedAt = DateTime.now();
      });
      ref.read(notesProvider.notifier).updateNote(activeNote);
    } else {
      _commitActiveTextEdit(activeNote);
    }
    // Burada (Divider'ın aksine) _textFocusNode.unfocus() GÜVENLİDİR: odak
    // _toggleTitleFocusNode'a taşınıyor (AYNI node yeniden kullanılmıyor) ve
    // _activeEditingTextId zaten null'a ayarlandı — bkz. _insertDivider'daki
    // uzun yorum: yarış durumu yalnızca AYNI node'u YENİ bir id ile tekrar
    // kullanırken oluşuyordu.
    _textFocusNode.unfocus();

    final placed = _findFreeSpot(
      Offset(_kPageContentLeft, anchorY),
      const Size(_kTextBoxWidth, _kLineHeight),
      activeNote,
    );
    final toggle = model.ToggleData(
      id: DateTime.now().millisecondsSinceEpoch.toString(),
      x: placed.dx,
      y: placed.dy,
    );
    setState(() {
      activeNote.toggles.add(toggle);
      activeNote.updatedAt = DateTime.now();
    });
    ref.read(notesProvider.notifier).updateNote(activeNote);
    ref
        .read(canvasHistoryProvider.notifier)
        .push(
          UndoableAction(
            tag: toggle.id,
            undo: () => _removeToggleById(activeNote, toggle.id),
            redo: () => _reinsertToggle(activeNote, toggle),
          ),
        );
    _startEditingToggle(activeNote, toggle, isFreshlyCreated: true);
  }

  void _startEditingToggle(
    model.InknoteModel activeNote,
    model.ToggleData toggle, {
    bool isFreshlyCreated = false,
  }) {
    if (_isReadOnly) return;
    _commitAnyActiveEdit(activeNote);
    setState(() {
      _activeEditingToggleId = toggle.id;
      _newlyCreatedToggleId = isFreshlyCreated ? toggle.id : null;
      _toggleTitleController.text = toggle.title;
      _toggleBodyController.text = toggle.body;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _toggleTitleFocusNode.requestFocus();
    });
  }

  /// Aktif katlanır listeyi kaydeder — başlık VE gövde ikisi de boşsa blok
  /// tamamen kaldırılır (bkz. metin/checklist'teki aynı "hayalet blok
  /// bırakma" kuralı).
  void _commitActiveToggleEdit(model.InknoteModel activeNote) {
    if (_activeEditingToggleId == null) return;
    final id = _activeEditingToggleId!;
    final toggle = activeNote.toggles.where((t) => t.id == id).firstOrNull;
    if (toggle == null) {
      setState(() {
        _activeEditingToggleId = null;
        _newlyCreatedToggleId = null;
      });
      return;
    }
    final isFreshlyCreated = _newlyCreatedToggleId == id;
    final oldTitle = toggle.title;
    final oldBody = toggle.body;
    final newTitle = _toggleTitleController.text;
    final newBody = _toggleBodyController.text;

    if (newTitle.trim().isEmpty && newBody.trim().isEmpty) {
      activeNote.toggles.remove(toggle);
      if (isFreshlyCreated) {
        ref.read(canvasHistoryProvider.notifier).cancelIfLast(id);
      } else {
        ref
            .read(canvasHistoryProvider.notifier)
            .push(
              UndoableAction(
                undo: () {
                  toggle.title = oldTitle;
                  toggle.body = oldBody;
                  _reinsertToggle(activeNote, toggle);
                },
                redo: () => _removeToggleById(activeNote, id),
              ),
            );
      }
    } else {
      toggle.title = newTitle;
      toggle.body = newBody;
      if (!isFreshlyCreated && (oldTitle != newTitle || oldBody != newBody)) {
        ref
            .read(canvasHistoryProvider.notifier)
            .push(
              UndoableAction(
                undo: () => _setToggleContent(
                  activeNote,
                  id,
                  title: oldTitle,
                  body: oldBody,
                ),
                redo: () => _setToggleContent(
                  activeNote,
                  id,
                  title: newTitle,
                  body: newBody,
                ),
              ),
            );
      }
    }
    setState(() {
      _activeEditingToggleId = null;
      _newlyCreatedToggleId = null;
      activeNote.updatedAt = DateTime.now();
    });
    ref.read(notesProvider.notifier).updateNote(activeNote);
  }

  void _setToggleContent(
    model.InknoteModel activeNote,
    String id, {
    required String title,
    required String body,
  }) {
    if (!mounted) return;
    final toggle = activeNote.toggles.where((t) => t.id == id).firstOrNull;
    if (toggle == null) return;
    setState(() {
      toggle.title = title;
      toggle.body = body;
      activeNote.updatedAt = DateTime.now();
    });
    ref.read(notesProvider.notifier).updateNote(activeNote);
  }

  void _removeToggleById(model.InknoteModel activeNote, String id) {
    if (!mounted) return;
    setState(() {
      activeNote.toggles.removeWhere((t) => t.id == id);
      if (_activeEditingToggleId == id) {
        _activeEditingToggleId = null;
        _newlyCreatedToggleId = null;
      }
      activeNote.updatedAt = DateTime.now();
    });
    ref.read(notesProvider.notifier).updateNote(activeNote);
  }

  void _reinsertToggle(model.InknoteModel activeNote, model.ToggleData toggle) {
    if (!mounted) return;
    setState(() {
      if (!activeNote.toggles.any((t) => t.id == toggle.id)) {
        activeNote.toggles.add(toggle);
      }
      activeNote.updatedAt = DateTime.now();
    });
    ref.read(notesProvider.notifier).updateNote(activeNote);
  }

  void _toggleExpanded(model.InknoteModel activeNote, String id) {
    final toggle = activeNote.toggles.where((t) => t.id == id).firstOrNull;
    if (toggle == null) return;
    final next = !toggle.isExpanded;
    _setToggleExpanded(activeNote, id, next);
    ref
        .read(canvasHistoryProvider.notifier)
        .push(
          UndoableAction(
            undo: () => _setToggleExpanded(activeNote, id, !next),
            redo: () => _setToggleExpanded(activeNote, id, next),
          ),
        );
  }

  void _setToggleExpanded(
    model.InknoteModel activeNote,
    String id,
    bool value,
  ) {
    if (!mounted) return;
    final toggle = activeNote.toggles.where((t) => t.id == id).firstOrNull;
    if (toggle == null) return;
    setState(() {
      toggle.isExpanded = value;
      activeNote.updatedAt = DateTime.now();
    });
    ref.read(notesProvider.notifier).updateNote(activeNote);
  }

  Widget _buildToggleChevron(
    model.InknoteModel activeNote,
    model.ToggleData t,
    ThemeData theme,
  ) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => _toggleExpanded(activeNote, t.id),
      child: Padding(
        padding: const EdgeInsets.only(top: 2),
        child: Icon(
          t.isExpanded ? Icons.expand_more : Icons.chevron_right,
          size: 20,
          color: theme.colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }

  /// Sayfadaki (düzenlenmeyen) tüm katlanır listeleri çizer — bkz.
  /// _buildTextOverlays ile aynı "zoom'lu, salt-okunur Stack katmanı" düzeni.
  Widget _buildToggleOverlays(model.InknoteModel activeNote) {
    final theme = Theme.of(context);
    return Positioned.fill(
      child: Stack(
        clipBehavior: Clip.none,
        children: activeNote.toggles.map((t) {
          final isEditing = t.id == _activeEditingToggleId;
          if (isEditing) return const SizedBox.shrink();
          return Positioned(
            left: t.x,
            top: t.y,
            width: t.width,
            height: _measureToggleHeight(t),
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => _startEditingToggle(activeNote, t),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: _kTextHorizontalPadding,
                  vertical: _kTextVerticalPadding,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _buildToggleChevron(activeNote, t, theme),
                        const SizedBox(width: 4),
                        Expanded(
                          child: Text(
                            t.title.isEmpty ? 'Katlanır liste' : t.title,
                            style: _toggleBodyStyle.copyWith(
                              fontWeight: FontWeight.w600,
                              color: t.title.isEmpty
                                  ? theme.colorScheme.onSurfaceVariant
                                  : Color(t.colorValue),
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (t.isExpanded)
                      Padding(
                        padding: const EdgeInsets.only(left: 24, top: 4),
                        child: Text(
                          t.body,
                          style: _toggleBodyStyle.copyWith(
                            color: Color(t.colorValue),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          );
        }).toList(),
      ),
    );
  }

  /// Aktif düzenlenen katlanır listeyi, metin kutusuyla AYNI zoom'suz/ekran
  /// uzayı tekniğiyle çizer (bkz. _buildActiveTextEditorOverlay), ama kendi
  /// izole controller/focus çiftini kullanır.
  Widget _buildActiveToggleEditorOverlay(model.InknoteModel activeNote) {
    if (_activeEditingToggleId == null) return const SizedBox.shrink();
    final toggle = activeNote.toggles
        .where((t) => t.id == _activeEditingToggleId)
        .firstOrNull;
    if (toggle == null) return const SizedBox.shrink();
    final theme = Theme.of(context);

    return AnimatedBuilder(
      animation: _transformationController,
      builder: (context, _) {
        final Matrix4 m = _transformationController.value;
        final (scale, screenPos) = _screenPosAndScale(
          m,
          Offset(toggle.x, toggle.y),
        );
        return Positioned(
          left: screenPos.dx,
          top: screenPos.dy,
          child: Transform.scale(
            scale: scale,
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: toggle.width,
              child: TapRegion(
                onTapOutside: (_) {
                  if (!_toggleTitleFocusNode.hasFocus &&
                      !_toggleBodyFocusNode.hasFocus) {
                    return;
                  }
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    if (!mounted ||
                        _toggleTitleFocusNode.hasFocus ||
                        _toggleBodyFocusNode.hasFocus) {
                      return;
                    }
                    _commitActiveToggleEdit(activeNote);
                  });
                },
                child: Container(
                  color: Colors.transparent,
                  padding: const EdgeInsets.symmetric(
                    horizontal: _kTextHorizontalPadding,
                    vertical: _kTextVerticalPadding,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _buildToggleChevron(activeNote, toggle, theme),
                          const SizedBox(width: 4),
                          Expanded(
                            child: MediaQuery(
                              data: MediaQuery.of(
                                context,
                              ).copyWith(textScaler: _kCanvasTextScaler),
                              child: TextField(
                                controller: _toggleTitleController,
                                focusNode: _toggleTitleFocusNode,
                                autofocus: true,
                                minLines: 1,
                                maxLines: null,
                                style: _toggleBodyStyle.copyWith(
                                  fontWeight: FontWeight.w600,
                                ),
                                decoration: const InputDecoration(
                                  border: InputBorder.none,
                                  isDense: true,
                                  contentPadding: EdgeInsets.zero,
                                  hintText: 'Katlanır liste başlığı',
                                ),
                                textInputAction: TextInputAction.next,
                                selectionControls:
                                    EnlargedTextSelectionControls(),
                                contextMenuBuilder:
                                    buildEnlargedTextSelectionToolbar,
                                onSubmitted: (_) =>
                                    _toggleBodyFocusNode.requestFocus(),
                              ),
                            ),
                          ),
                        ],
                      ),
                      if (toggle.isExpanded)
                        Padding(
                          padding: const EdgeInsets.only(left: 24, top: 4),
                          child: MediaQuery(
                            data: MediaQuery.of(
                              context,
                            ).copyWith(textScaler: _kCanvasTextScaler),
                            child: TextField(
                              controller: _toggleBodyController,
                              focusNode: _toggleBodyFocusNode,
                              minLines: 1,
                              maxLines: null,
                              style: _toggleBodyStyle,
                              decoration: const InputDecoration(
                                border: InputBorder.none,
                                isDense: true,
                                contentPadding: EdgeInsets.zero,
                                hintText: 'İçerik…',
                              ),
                              selectionControls:
                                  EnlargedTextSelectionControls(),
                              contextMenuBuilder:
                                  buildEnlargedTextSelectionToolbar,
                              // Çok satırlı olsa da, metin kutusu editöründeki
                              // onSubmitted ile aynı: bazı IME'ler "Bitti"
                              // eylemini satır başı yerine burada gönderir.
                              onSubmitted: (_) =>
                                  _commitActiveToggleEdit(activeNote),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  // ------------------------------------------------------------------
  // Tablo (bkz. TableData) — "/" blok menüsünden eklenen, düz metin
  // hücrelerden oluşan basit bir ızgara. Hücre biçimlendirme/birleştirme/
  // sütun yeniden boyutlandırma kapsam dışı (bkz. TableData sınıf yorumu).
  // Her hücre, Toggle'ın başlık/gövde alanlarıyla aynı "tek seferde bir
  // hücre düzenlenir" ilkesini izler.

  double _tableColumnWidth(model.TableData t) {
    final colCount = t.rows.isEmpty ? 1 : t.rows.first.length;
    return colCount == 0 ? t.width : t.width / colCount;
  }

  double _measureTableHeight(model.TableData t) =>
      t.rows.length * _kTableRowHeight + _kTableFooterHeight;

  Rect _measureTableBounds(model.TableData t) =>
      Rect.fromLTWH(t.x, t.y, t.width, _measureTableHeight(t));

  TextStyle get _tableCellTextStyle => TextStyle(
    fontFamily: kNoteFontFamily,
    fontSize: _getVisualFontSize(12.0),
  );

  /// Aktif metin kutusunun (artık muhtemelen boş kalan) yerine bir tablo
  /// ekler (bkz. _insertToggle ile aynı "kutuyu temizle, yeni bloğu aynı
  /// y'ye yerleştir" deseni), ardından ilk hücreyi düzenlemeye açar.
  void _insertTable(model.InknoteModel activeNote) {
    final textId = _activeEditingTextId;
    if (textId == null) return;
    final textData = activeNote.texts.where((t) => t.id == textId).firstOrNull;
    if (textData == null) return;
    final anchorY = textData.y;

    if (textData.text.trim().isEmpty && _newlyCreatedTextId == textId) {
      activeNote.texts.removeWhere((t) => t.id == textId);
      ref.read(canvasHistoryProvider.notifier).cancelIfLast(textId);
      setState(() {
        _activeEditingTextId = null;
        _newlyCreatedTextId = null;
        activeNote.updatedAt = DateTime.now();
      });
      ref.read(notesProvider.notifier).updateNote(activeNote);
    } else {
      _commitActiveTextEdit(activeNote);
    }
    _textFocusNode.unfocus();

    final placed = _findFreeSpot(
      Offset(_kPageContentLeft, anchorY),
      Size(_kTextBoxWidth, _kTableRowHeight * 2 + _kTableFooterHeight),
      activeNote,
    );
    final table = model.TableData(
      id: DateTime.now().millisecondsSinceEpoch.toString(),
      x: placed.dx,
      y: placed.dy,
    );
    setState(() {
      activeNote.tables.add(table);
      activeNote.updatedAt = DateTime.now();
    });
    ref.read(notesProvider.notifier).updateNote(activeNote);
    ref
        .read(canvasHistoryProvider.notifier)
        .push(
          UndoableAction(
            tag: table.id,
            undo: () => _removeTableById(activeNote, table.id),
            redo: () => _reinsertTable(activeNote, table),
          ),
        );
    _startEditingTableCell(activeNote, table, 0, 0, isFreshlyCreated: true);
  }

  void _startEditingTableCell(
    model.InknoteModel activeNote,
    model.TableData table,
    int row,
    int col, {
    bool isFreshlyCreated = false,
  }) {
    if (_isReadOnly) return;
    _commitAnyActiveEdit(activeNote);
    setState(() {
      _activeEditingTableId = table.id;
      _activeEditingTableRow = row;
      _activeEditingTableCol = col;
      _newlyCreatedTableId = isFreshlyCreated ? table.id : null;
      _tableCellController.text = table.rows[row][col];
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _tableCellFocusNode.requestFocus();
    });
  }

  /// Aktif hücreyi kaydeder. Tablonun TÜM hücreleri boşsa (biçim kaybı
  /// yoktur, sadece metin) blok tamamen kaldırılır — Toggle'daki "hayalet
  /// blok bırakma" kuralının tabloya uyarlanmış hâli.
  void _commitActiveTableCellEdit(model.InknoteModel activeNote) {
    if (_activeEditingTableId == null) return;
    final id = _activeEditingTableId!;
    final row = _activeEditingTableRow!;
    final col = _activeEditingTableCol!;
    final table = activeNote.tables.where((t) => t.id == id).firstOrNull;
    if (table == null) {
      setState(() {
        _activeEditingTableId = null;
        _activeEditingTableRow = null;
        _activeEditingTableCol = null;
        _newlyCreatedTableId = null;
      });
      return;
    }
    final isFreshlyCreated = _newlyCreatedTableId == id;
    final oldValue = table.rows[row][col];
    final newValue = _tableCellController.text;
    table.rows[row][col] = newValue;
    final isNowEmpty = table.rows.every(
      (r) => r.every((cell) => cell.trim().isEmpty),
    );

    if (isNowEmpty) {
      activeNote.tables.remove(table);
      if (isFreshlyCreated) {
        ref.read(canvasHistoryProvider.notifier).cancelIfLast(id);
      } else {
        ref
            .read(canvasHistoryProvider.notifier)
            .push(
              UndoableAction(
                undo: () {
                  table.rows[row][col] = oldValue;
                  _reinsertTable(activeNote, table);
                },
                redo: () => _removeTableById(activeNote, id),
              ),
            );
      }
    } else if (!isFreshlyCreated && oldValue != newValue) {
      ref
          .read(canvasHistoryProvider.notifier)
          .push(
            UndoableAction(
              undo: () => _setTableCell(activeNote, id, row, col, oldValue),
              redo: () => _setTableCell(activeNote, id, row, col, newValue),
            ),
          );
    }
    setState(() {
      _activeEditingTableId = null;
      _activeEditingTableRow = null;
      _activeEditingTableCol = null;
      _newlyCreatedTableId = null;
      activeNote.updatedAt = DateTime.now();
    });
    ref.read(notesProvider.notifier).updateNote(activeNote);
  }

  void _setTableCell(
    model.InknoteModel activeNote,
    String id,
    int row,
    int col,
    String value,
  ) {
    if (!mounted) return;
    final table = activeNote.tables.where((t) => t.id == id).firstOrNull;
    if (table == null) return;
    setState(() {
      table.rows[row][col] = value;
      activeNote.updatedAt = DateTime.now();
    });
    ref.read(notesProvider.notifier).updateNote(activeNote);
  }

  void _removeTableById(model.InknoteModel activeNote, String id) {
    if (!mounted) return;
    setState(() {
      activeNote.tables.removeWhere((t) => t.id == id);
      if (_activeEditingTableId == id) {
        _activeEditingTableId = null;
        _activeEditingTableRow = null;
        _activeEditingTableCol = null;
        _newlyCreatedTableId = null;
      }
      activeNote.updatedAt = DateTime.now();
    });
    ref.read(notesProvider.notifier).updateNote(activeNote);
  }

  void _reinsertTable(model.InknoteModel activeNote, model.TableData table) {
    if (!mounted) return;
    setState(() {
      if (!activeNote.tables.any((t) => t.id == table.id)) {
        activeNote.tables.add(table);
      }
      activeNote.updatedAt = DateTime.now();
    });
    ref.read(notesProvider.notifier).updateNote(activeNote);
  }

  void _insertTableRowAt(
    model.InknoteModel activeNote,
    String id,
    int index,
    List<String> row,
  ) {
    if (!mounted) return;
    final table = activeNote.tables.where((t) => t.id == id).firstOrNull;
    if (table == null) return;
    setState(() {
      table.rows.insert(index.clamp(0, table.rows.length), row);
      activeNote.updatedAt = DateTime.now();
    });
    ref.read(notesProvider.notifier).updateNote(activeNote);
  }

  void _removeTableRowAt(model.InknoteModel activeNote, String id, int index) {
    if (!mounted) return;
    final table = activeNote.tables.where((t) => t.id == id).firstOrNull;
    if (table == null || index < 0 || index >= table.rows.length) return;
    setState(() {
      table.rows.removeAt(index);
      activeNote.updatedAt = DateTime.now();
    });
    ref.read(notesProvider.notifier).updateNote(activeNote);
  }

  void _addTableRow(model.InknoteModel activeNote, String id) {
    _commitAnyActiveEdit(activeNote);
    final table = activeNote.tables.where((t) => t.id == id).firstOrNull;
    if (table == null) return;
    final colCount = table.rows.isEmpty ? 2 : table.rows.first.length;
    final newRow = List<String>.generate(colCount, (_) => '');
    final index = table.rows.length;
    _insertTableRowAt(activeNote, id, index, newRow);
    ref
        .read(canvasHistoryProvider.notifier)
        .push(
          UndoableAction(
            undo: () => _removeTableRowAt(activeNote, id, index),
            redo: () => _insertTableRowAt(activeNote, id, index, newRow),
          ),
        );
  }

  void _insertTableColumnAt(
    model.InknoteModel activeNote,
    String id,
    int index,
  ) {
    if (!mounted) return;
    final table = activeNote.tables.where((t) => t.id == id).firstOrNull;
    if (table == null) return;
    setState(() {
      for (final row in table.rows) {
        row.insert(index.clamp(0, row.length), '');
      }
      activeNote.updatedAt = DateTime.now();
    });
    ref.read(notesProvider.notifier).updateNote(activeNote);
  }

  void _removeTableColumnAt(
    model.InknoteModel activeNote,
    String id,
    int index,
  ) {
    if (!mounted) return;
    final table = activeNote.tables.where((t) => t.id == id).firstOrNull;
    if (table == null) return;
    setState(() {
      for (final row in table.rows) {
        if (index >= 0 && index < row.length) row.removeAt(index);
      }
      activeNote.updatedAt = DateTime.now();
    });
    ref.read(notesProvider.notifier).updateNote(activeNote);
  }

  void _addTableColumn(model.InknoteModel activeNote, String id) {
    _commitAnyActiveEdit(activeNote);
    final table = activeNote.tables.where((t) => t.id == id).firstOrNull;
    if (table == null) return;
    final index = table.rows.isEmpty ? 0 : table.rows.first.length;
    _insertTableColumnAt(activeNote, id, index);
    ref
        .read(canvasHistoryProvider.notifier)
        .push(
          UndoableAction(
            undo: () => _removeTableColumnAt(activeNote, id, index),
            redo: () => _insertTableColumnAt(activeNote, id, index),
          ),
        );
  }

  Future<void> _confirmDeleteTable(
    model.InknoteModel activeNote,
    String id,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Tabloyu Sil'),
        content: const Text('Bu tabloyu silmek istiyor musunuz?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Vazgeç'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Sil'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final table = activeNote.tables.where((t) => t.id == id).firstOrNull;
    if (table == null) return;
    _removeTableById(activeNote, id);
    ref
        .read(canvasHistoryProvider.notifier)
        .push(
          UndoableAction(
            undo: () => _reinsertTable(activeNote, table),
            redo: () => _removeTableById(activeNote, id),
          ),
        );
  }

  Widget _buildTableCell(
    model.InknoteModel activeNote,
    model.TableData t,
    int row,
    int col,
    double cellWidth,
    ThemeData theme,
  ) {
    final isEditing =
        t.id == _activeEditingTableId &&
        row == _activeEditingTableRow &&
        col == _activeEditingTableCol;
    return Container(
      width: cellWidth,
      height: _kTableRowHeight,
      decoration: BoxDecoration(
        border: Border.all(
          color: theme.colorScheme.outlineVariant.withValues(alpha: 0.6),
          width: 0.5,
        ),
      ),
      child: isEditing
          ? const SizedBox.shrink()
          : InkWell(
              onTap: () => _startEditingTableCell(activeNote, t, row, col),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                child: Text(
                  t.rows[row][col],
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: _tableCellTextStyle.copyWith(
                    color: Color(t.colorValue),
                  ),
                ),
              ),
            ),
    );
  }

  /// Sayfadaki tüm tabloları çizer — bkz. _buildToggleOverlays ile aynı
  /// "zoom'lu, salt-okunur Stack katmanı" düzeni. Tüm blok için uzun basış
  /// silme onayı açar (bkz. _confirmDeleteTable); hücre içindeki dokunuşlar
  /// (iç içe InkWell) gezinme arenasında önceliklidir (bkz. Toggle şeviron
  /// yorumu, _buildToggleChevron).
  Widget _buildTableOverlays(model.InknoteModel activeNote) {
    final theme = Theme.of(context);
    return Positioned.fill(
      child: Stack(
        clipBehavior: Clip.none,
        children: activeNote.tables.map((t) {
          final cellWidth = _tableColumnWidth(t);
          return Positioned(
            left: t.x,
            top: t.y,
            width: t.width,
            height: _measureTableHeight(t),
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onLongPress: () => _confirmDeleteTable(activeNote, t.id),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (var r = 0; r < t.rows.length; r++)
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        for (var c = 0; c < t.rows[r].length; c++)
                          _buildTableCell(
                            activeNote,
                            t,
                            r,
                            c,
                            cellWidth,
                            theme,
                          ),
                      ],
                    ),
                  SizedBox(
                    height: _kTableFooterHeight,
                    child: Row(
                      children: [
                        Expanded(
                          child: TextButton.icon(
                            onPressed: () => _addTableRow(activeNote, t.id),
                            icon: const Icon(Icons.add, size: 16),
                            label: const Text('Satır'),
                          ),
                        ),
                        Expanded(
                          child: TextButton.icon(
                            onPressed: () => _addTableColumn(activeNote, t.id),
                            icon: const Icon(Icons.add, size: 16),
                            label: const Text('Sütun'),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          );
        }).toList(),
      ),
    );
  }

  /// Aktif düzenlenen tablo hücresini, metin kutusuyla AYNI zoom'suz/ekran
  /// uzayı tekniğiyle çizer (bkz. _buildActiveToggleEditorOverlay).
  Widget _buildActiveTableCellEditorOverlay(model.InknoteModel activeNote) {
    if (_activeEditingTableId == null) return const SizedBox.shrink();
    final table = activeNote.tables
        .where((t) => t.id == _activeEditingTableId)
        .firstOrNull;
    if (table == null) return const SizedBox.shrink();
    final row = _activeEditingTableRow!;
    final col = _activeEditingTableCol!;
    final cellWidth = _tableColumnWidth(table);
    final theme = Theme.of(context);

    return AnimatedBuilder(
      animation: _transformationController,
      builder: (context, _) {
        final Matrix4 m = _transformationController.value;
        final (scale, screenPos) = _screenPosAndScale(
          m,
          Offset(table.x + col * cellWidth, table.y + row * _kTableRowHeight),
        );
        return Positioned(
          left: screenPos.dx,
          top: screenPos.dy,
          child: Transform.scale(
            scale: scale,
            alignment: Alignment.topLeft,
            child: Container(
              width: cellWidth,
              height: _kTableRowHeight,
              color: theme.colorScheme.surface,
              padding: const EdgeInsets.symmetric(horizontal: 8),
              alignment: Alignment.centerLeft,
              child: TapRegion(
                onTapOutside: (_) {
                  if (!_tableCellFocusNode.hasFocus) return;
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    if (!mounted || _tableCellFocusNode.hasFocus) return;
                    _commitActiveTableCellEdit(activeNote);
                  });
                },
                child: MediaQuery(
                  data: MediaQuery.of(
                    context,
                  ).copyWith(textScaler: _kCanvasTextScaler),
                  child: TextField(
                    controller: _tableCellController,
                    focusNode: _tableCellFocusNode,
                    autofocus: true,
                    maxLines: 1,
                    style: _tableCellTextStyle,
                    decoration: const InputDecoration(
                      border: InputBorder.none,
                      isDense: true,
                      contentPadding: EdgeInsets.zero,
                    ),
                    textInputAction: TextInputAction.done,
                    selectionControls: EnlargedTextSelectionControls(),
                    contextMenuBuilder: buildEnlargedTextSelectionToolbar,
                    onSubmitted: (_) => _commitActiveTableCellEdit(activeNote),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  // ------------------------------------------------------------------
  // Kod bloğu (bkz. CodeBlockData) — "/" blok menüsünden eklenen, tek stilli
  // (vurgusuz) sabit genişlikli yazı tipiyle gösterilen düz metin. Toggle'ın
  // başlıksız/tek alanlı sürümü (bkz. plan: söz dizimi vurgulama kapsam
  // dışı, yeni bağımlılık eklenmedi).

  double _codeBlockFieldWidth(model.CodeBlockData c) =>
      (c.width - 2 * _kTextHorizontalPadding).clamp(1.0, double.infinity);

  TextStyle get _codeBlockTextStyle => TextStyle(
    fontFamily: 'monospace',
    fontSize: _getVisualFontSize(11.0),
    height: _kTextLineHeightMultiplier,
  );

  double _measureCodeBlockFieldHeight(String text, double width) {
    final painter = TextPainter(
      text: TextSpan(
        text: text.isEmpty ? ' ' : text,
        style: _codeBlockTextStyle,
      ),
      textDirection: TextDirection.ltr,
      textScaler: _kCanvasTextScaler,
      strutStyle: StrutStyle(
        fontFamily: 'monospace',
        fontSize: _getVisualFontSize(11.0),
        height: _kTextLineHeightMultiplier,
        forceStrutHeight: true,
      ),
    )..layout(maxWidth: width);
    return math.max(
      _kLineHeight - 4.0,
      painter.height + 2 * _kTextVerticalPadding,
    );
  }

  double _measureCodeBlockHeight(model.CodeBlockData c) =>
      _measureCodeBlockFieldHeight(c.code, _codeBlockFieldWidth(c));

  Rect _measureCodeBlockBounds(model.CodeBlockData c) =>
      Rect.fromLTWH(c.x, c.y, c.width, _measureCodeBlockHeight(c));

  void _insertCodeBlock(model.InknoteModel activeNote) {
    final textId = _activeEditingTextId;
    if (textId == null) return;
    final textData = activeNote.texts.where((t) => t.id == textId).firstOrNull;
    if (textData == null) return;
    final anchorY = textData.y;

    if (textData.text.trim().isEmpty && _newlyCreatedTextId == textId) {
      activeNote.texts.removeWhere((t) => t.id == textId);
      ref.read(canvasHistoryProvider.notifier).cancelIfLast(textId);
      setState(() {
        _activeEditingTextId = null;
        _newlyCreatedTextId = null;
        activeNote.updatedAt = DateTime.now();
      });
      ref.read(notesProvider.notifier).updateNote(activeNote);
    } else {
      _commitActiveTextEdit(activeNote);
    }
    _textFocusNode.unfocus();

    final placed = _findFreeSpot(
      Offset(_kPageContentLeft, anchorY),
      const Size(_kTextBoxWidth, _kLineHeight),
      activeNote,
    );
    final codeBlock = model.CodeBlockData(
      id: DateTime.now().millisecondsSinceEpoch.toString(),
      x: placed.dx,
      y: placed.dy,
    );
    setState(() {
      activeNote.codeBlocks.add(codeBlock);
      activeNote.updatedAt = DateTime.now();
    });
    ref.read(notesProvider.notifier).updateNote(activeNote);
    ref
        .read(canvasHistoryProvider.notifier)
        .push(
          UndoableAction(
            tag: codeBlock.id,
            undo: () => _removeCodeBlockById(activeNote, codeBlock.id),
            redo: () => _reinsertCodeBlock(activeNote, codeBlock),
          ),
        );
    _startEditingCodeBlock(activeNote, codeBlock, isFreshlyCreated: true);
  }

  void _startEditingCodeBlock(
    model.InknoteModel activeNote,
    model.CodeBlockData codeBlock, {
    bool isFreshlyCreated = false,
  }) {
    if (_isReadOnly) return;
    _commitAnyActiveEdit(activeNote);
    setState(() {
      _activeEditingCodeBlockId = codeBlock.id;
      _newlyCreatedCodeBlockId = isFreshlyCreated ? codeBlock.id : null;
      _codeBlockController.text = codeBlock.code;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _codeBlockFocusNode.requestFocus();
    });
  }

  /// Aktif kod bloğunu kaydeder — kod boşsa blok tamamen kaldırılır (bkz.
  /// Toggle'daki aynı "hayalet blok bırakma" kuralı).
  void _commitActiveCodeBlockEdit(model.InknoteModel activeNote) {
    if (_activeEditingCodeBlockId == null) return;
    final id = _activeEditingCodeBlockId!;
    final codeBlock = activeNote.codeBlocks
        .where((c) => c.id == id)
        .firstOrNull;
    if (codeBlock == null) {
      setState(() {
        _activeEditingCodeBlockId = null;
        _newlyCreatedCodeBlockId = null;
      });
      return;
    }
    final isFreshlyCreated = _newlyCreatedCodeBlockId == id;
    final oldCode = codeBlock.code;
    final newCode = _codeBlockController.text;

    if (newCode.trim().isEmpty) {
      activeNote.codeBlocks.remove(codeBlock);
      if (isFreshlyCreated) {
        ref.read(canvasHistoryProvider.notifier).cancelIfLast(id);
      } else {
        ref
            .read(canvasHistoryProvider.notifier)
            .push(
              UndoableAction(
                undo: () {
                  codeBlock.code = oldCode;
                  _reinsertCodeBlock(activeNote, codeBlock);
                },
                redo: () => _removeCodeBlockById(activeNote, id),
              ),
            );
      }
    } else {
      codeBlock.code = newCode;
      if (!isFreshlyCreated && oldCode != newCode) {
        ref
            .read(canvasHistoryProvider.notifier)
            .push(
              UndoableAction(
                undo: () => _setCodeBlockContent(activeNote, id, oldCode),
                redo: () => _setCodeBlockContent(activeNote, id, newCode),
              ),
            );
      }
    }
    setState(() {
      _activeEditingCodeBlockId = null;
      _newlyCreatedCodeBlockId = null;
      activeNote.updatedAt = DateTime.now();
    });
    ref.read(notesProvider.notifier).updateNote(activeNote);
  }

  void _setCodeBlockContent(
    model.InknoteModel activeNote,
    String id,
    String code,
  ) {
    if (!mounted) return;
    final codeBlock = activeNote.codeBlocks
        .where((c) => c.id == id)
        .firstOrNull;
    if (codeBlock == null) return;
    setState(() {
      codeBlock.code = code;
      activeNote.updatedAt = DateTime.now();
    });
    ref.read(notesProvider.notifier).updateNote(activeNote);
  }

  void _removeCodeBlockById(model.InknoteModel activeNote, String id) {
    if (!mounted) return;
    setState(() {
      activeNote.codeBlocks.removeWhere((c) => c.id == id);
      if (_activeEditingCodeBlockId == id) {
        _activeEditingCodeBlockId = null;
        _newlyCreatedCodeBlockId = null;
      }
      activeNote.updatedAt = DateTime.now();
    });
    ref.read(notesProvider.notifier).updateNote(activeNote);
  }

  void _reinsertCodeBlock(
    model.InknoteModel activeNote,
    model.CodeBlockData codeBlock,
  ) {
    if (!mounted) return;
    setState(() {
      if (!activeNote.codeBlocks.any((c) => c.id == codeBlock.id)) {
        activeNote.codeBlocks.add(codeBlock);
      }
      activeNote.updatedAt = DateTime.now();
    });
    ref.read(notesProvider.notifier).updateNote(activeNote);
  }

  /// Sayfadaki (düzenlenmeyen) tüm kod bloklarını çizer — bkz.
  /// _buildToggleOverlays ile aynı düzen.
  Widget _buildCodeBlockOverlays(model.InknoteModel activeNote) {
    final theme = Theme.of(context);
    return Positioned.fill(
      child: Stack(
        clipBehavior: Clip.none,
        children: activeNote.codeBlocks.map((c) {
          final isEditing = c.id == _activeEditingCodeBlockId;
          if (isEditing) return const SizedBox.shrink();
          return Positioned(
            left: c.x,
            top: c.y,
            width: c.width,
            height: _measureCodeBlockHeight(c),
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => _startEditingCodeBlock(activeNote, c),
              child: Container(
                decoration: BoxDecoration(
                  color: theme.colorScheme.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(6),
                ),
                padding: const EdgeInsets.symmetric(
                  horizontal: _kTextHorizontalPadding,
                  vertical: _kTextVerticalPadding,
                ),
                alignment: Alignment.topLeft,
                child: Text(
                  c.code.isEmpty ? 'Kod…' : c.code,
                  style: _codeBlockTextStyle.copyWith(
                    color: c.code.isEmpty
                        ? theme.colorScheme.onSurfaceVariant
                        : Color(c.colorValue),
                  ),
                ),
              ),
            ),
          );
        }).toList(),
      ),
    );
  }

  /// Aktif düzenlenen kod bloğunu, metin kutusuyla AYNI zoom'suz/ekran
  /// uzayı tekniğiyle çizer (bkz. _buildActiveToggleEditorOverlay).
  Widget _buildActiveCodeBlockEditorOverlay(model.InknoteModel activeNote) {
    if (_activeEditingCodeBlockId == null) return const SizedBox.shrink();
    final codeBlock = activeNote.codeBlocks
        .where((c) => c.id == _activeEditingCodeBlockId)
        .firstOrNull;
    if (codeBlock == null) return const SizedBox.shrink();
    final theme = Theme.of(context);

    return AnimatedBuilder(
      animation: _transformationController,
      builder: (context, _) {
        final Matrix4 m = _transformationController.value;
        final (scale, screenPos) = _screenPosAndScale(
          m,
          Offset(codeBlock.x, codeBlock.y),
        );
        return Positioned(
          left: screenPos.dx,
          top: screenPos.dy,
          child: Transform.scale(
            scale: scale,
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: codeBlock.width,
              child: TapRegion(
                onTapOutside: (_) {
                  if (!_codeBlockFocusNode.hasFocus) return;
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    if (!mounted || _codeBlockFocusNode.hasFocus) return;
                    _commitActiveCodeBlockEdit(activeNote);
                  });
                },
                child: Container(
                  decoration: BoxDecoration(
                    color: theme.colorScheme.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(6),
                  ),
                  padding: const EdgeInsets.symmetric(
                    horizontal: _kTextHorizontalPadding,
                    vertical: _kTextVerticalPadding,
                  ),
                  child: MediaQuery(
                    data: MediaQuery.of(
                      context,
                    ).copyWith(textScaler: _kCanvasTextScaler),
                    child: TextField(
                      controller: _codeBlockController,
                      focusNode: _codeBlockFocusNode,
                      autofocus: true,
                      minLines: 1,
                      maxLines: null,
                      style: _codeBlockTextStyle,
                      decoration: const InputDecoration(
                        border: InputBorder.none,
                        isDense: true,
                        contentPadding: EdgeInsets.zero,
                        hintText: 'Kod…',
                      ),
                      selectionControls: EnlargedTextSelectionControls(),
                      contextMenuBuilder: buildEnlargedTextSelectionToolbar,
                      // Çok satırlı olsa da, Toggle gövdesindeki onSubmitted
                      // ile aynı neden: bazı IME'ler "Bitti" eylemini satır
                      // başı yerine burada gönderir.
                      onSubmitted: (_) =>
                          _commitActiveCodeBlockEdit(activeNote),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  // ------------------------------------------------------------------
  // Yer işareti (bkz. BookmarkData) — "/" blok menüsünden eklenen, bir
  // URL'ye işaret eden kenarlıklı bir kart. Zengin önizleme/og-meta kapsam
  // dışı (bkz. BookmarkData sınıf yorumu) — yalnızca ham URL + "Aç" eylemi.

  Rect _measureBookmarkBounds(model.BookmarkData b) =>
      Rect.fromLTWH(b.x, b.y, b.width, _kBookmarkCardHeight);

  Future<void> _openUrl(String url) async {
    var normalized = url.trim();
    if (normalized.isEmpty) return;
    if (!normalized.contains('://')) normalized = 'https://$normalized';
    final uri = Uri.tryParse(normalized);
    if (uri == null) return;
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  void _insertBookmark(model.InknoteModel activeNote) {
    final textId = _activeEditingTextId;
    if (textId == null) return;
    final textData = activeNote.texts.where((t) => t.id == textId).firstOrNull;
    if (textData == null) return;
    final anchorY = textData.y;

    if (textData.text.trim().isEmpty && _newlyCreatedTextId == textId) {
      activeNote.texts.removeWhere((t) => t.id == textId);
      ref.read(canvasHistoryProvider.notifier).cancelIfLast(textId);
      setState(() {
        _activeEditingTextId = null;
        _newlyCreatedTextId = null;
        activeNote.updatedAt = DateTime.now();
      });
      ref.read(notesProvider.notifier).updateNote(activeNote);
    } else {
      _commitActiveTextEdit(activeNote);
    }
    _textFocusNode.unfocus();

    final placed = _findFreeSpot(
      Offset(_kPageContentLeft, anchorY),
      const Size(_kTextBoxWidth, _kBookmarkCardHeight),
      activeNote,
    );
    final bookmark = model.BookmarkData(
      id: DateTime.now().millisecondsSinceEpoch.toString(),
      x: placed.dx,
      y: placed.dy,
    );
    setState(() {
      activeNote.bookmarks.add(bookmark);
      activeNote.updatedAt = DateTime.now();
    });
    ref.read(notesProvider.notifier).updateNote(activeNote);
    ref
        .read(canvasHistoryProvider.notifier)
        .push(
          UndoableAction(
            tag: bookmark.id,
            undo: () => _removeBookmarkById(activeNote, bookmark.id),
            redo: () => _reinsertBookmark(activeNote, bookmark),
          ),
        );
    _startEditingBookmark(activeNote, bookmark, isFreshlyCreated: true);
  }

  void _startEditingBookmark(
    model.InknoteModel activeNote,
    model.BookmarkData bookmark, {
    bool isFreshlyCreated = false,
  }) {
    if (_isReadOnly) return;
    _commitAnyActiveEdit(activeNote);
    setState(() {
      _activeEditingBookmarkId = bookmark.id;
      _newlyCreatedBookmarkId = isFreshlyCreated ? bookmark.id : null;
      _bookmarkUrlController.text = bookmark.url;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _bookmarkUrlFocusNode.requestFocus();
    });
  }

  void _commitActiveBookmarkEdit(model.InknoteModel activeNote) {
    if (_activeEditingBookmarkId == null) return;
    final id = _activeEditingBookmarkId!;
    final bookmark = activeNote.bookmarks.where((b) => b.id == id).firstOrNull;
    if (bookmark == null) {
      setState(() {
        _activeEditingBookmarkId = null;
        _newlyCreatedBookmarkId = null;
      });
      return;
    }
    final isFreshlyCreated = _newlyCreatedBookmarkId == id;
    final oldUrl = bookmark.url;
    final newUrl = _bookmarkUrlController.text;

    if (newUrl.trim().isEmpty) {
      activeNote.bookmarks.remove(bookmark);
      if (isFreshlyCreated) {
        ref.read(canvasHistoryProvider.notifier).cancelIfLast(id);
      } else {
        ref
            .read(canvasHistoryProvider.notifier)
            .push(
              UndoableAction(
                undo: () {
                  bookmark.url = oldUrl;
                  _reinsertBookmark(activeNote, bookmark);
                },
                redo: () => _removeBookmarkById(activeNote, id),
              ),
            );
      }
    } else {
      final urlChanged = oldUrl != newUrl;
      bookmark.url = newUrl;
      if (urlChanged) _resetBookmarkMetadata(bookmark);
      if (!isFreshlyCreated && urlChanged) {
        ref
            .read(canvasHistoryProvider.notifier)
            .push(
              UndoableAction(
                undo: () => _setBookmarkUrl(activeNote, id, oldUrl),
                redo: () => _setBookmarkUrl(activeNote, id, newUrl),
              ),
            );
      }
    }
    setState(() {
      _activeEditingBookmarkId = null;
      _newlyCreatedBookmarkId = null;
      activeNote.updatedAt = DateTime.now();
    });
    ref.read(notesProvider.notifier).updateNote(activeNote);
    if (newUrl.trim().isNotEmpty && !bookmark.metadataFetched) {
      _fetchBookmarkMetadata(activeNote, id, newUrl);
    }
  }

  void _setBookmarkUrl(model.InknoteModel activeNote, String id, String url) {
    if (!mounted) return;
    final bookmark = activeNote.bookmarks.where((b) => b.id == id).firstOrNull;
    if (bookmark == null) return;
    final urlChanged = bookmark.url != url;
    setState(() {
      bookmark.url = url;
      if (urlChanged) _resetBookmarkMetadata(bookmark);
      activeNote.updatedAt = DateTime.now();
    });
    ref.read(notesProvider.notifier).updateNote(activeNote);
    if (!bookmark.metadataFetched && bookmark.url.trim().isNotEmpty) {
      _fetchBookmarkMetadata(activeNote, id, bookmark.url);
    }
  }

  /// Önceki önizlemeyi temizler (URL değiştiğinde eski kapak/başlık bir an
  /// bile yanlışlıkla görünmesin diye) ve yeniden çekilmesi için işaretler.
  void _resetBookmarkMetadata(model.BookmarkData bookmark) {
    bookmark.title = '';
    bookmark.description = '';
    bookmark.imageUrl = '';
    bookmark.faviconUrl = '';
    bookmark.metadataFetched = false;
  }

  /// [url] için Open Graph önizlemesini arka planda çeker ve sonucu
  /// [bookmarkId]'ye yazar. Çekim tamamlandığında bookmark hâlâ aynı URL'yi
  /// taşıyorsa (kullanıcı arada tekrar düzenlemediyse) sonucu uygular;
  /// aksi hâlde yarışı kaybeden eski sonucu sessizce yok sayar.
  Future<void> _fetchBookmarkMetadata(
    model.InknoteModel activeNote,
    String bookmarkId,
    String url,
  ) async {
    if (!mounted) return;
    setState(() => _bookmarkMetadataLoading.add(bookmarkId));
    final data = await LinkPreviewService.fetch(url);
    if (!mounted) return;
    final bookmark = activeNote.bookmarks
        .where((b) => b.id == bookmarkId)
        .firstOrNull;
    final stillRelevant = bookmark != null && bookmark.url == url;
    setState(() {
      _bookmarkMetadataLoading.remove(bookmarkId);
      if (stillRelevant) {
        bookmark.metadataFetched = true;
        if (data != null) {
          bookmark.title = data.title;
          bookmark.description = data.description;
          bookmark.imageUrl = data.imageUrl;
          bookmark.faviconUrl = data.faviconUrl;
        }
        activeNote.updatedAt = DateTime.now();
      }
    });
    if (stillRelevant) {
      ref.read(notesProvider.notifier).updateNote(activeNote);
    }
  }

  void _removeBookmarkById(model.InknoteModel activeNote, String id) {
    if (!mounted) return;
    setState(() {
      activeNote.bookmarks.removeWhere((b) => b.id == id);
      if (_activeEditingBookmarkId == id) {
        _activeEditingBookmarkId = null;
        _newlyCreatedBookmarkId = null;
      }
      activeNote.updatedAt = DateTime.now();
    });
    ref.read(notesProvider.notifier).updateNote(activeNote);
  }

  void _reinsertBookmark(
    model.InknoteModel activeNote,
    model.BookmarkData bookmark,
  ) {
    if (!mounted) return;
    setState(() {
      if (!activeNote.bookmarks.any((b) => b.id == bookmark.id)) {
        activeNote.bookmarks.add(bookmark);
      }
      activeNote.updatedAt = DateTime.now();
    });
    ref.read(notesProvider.notifier).updateNote(activeNote);
  }

  Widget _buildBookmarkOverlays(model.InknoteModel activeNote) {
    final theme = Theme.of(context);
    return Positioned.fill(
      child: Stack(
        clipBehavior: Clip.none,
        children: activeNote.bookmarks.map((b) {
          final isEditing = b.id == _activeEditingBookmarkId;
          if (isEditing) return const SizedBox.shrink();
          return Positioned(
            left: b.x,
            top: b.y,
            width: b.width,
            height: _kBookmarkCardHeight,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => _startEditingBookmark(activeNote, b),
              child: _buildBookmarkCardContent(
                theme,
                b,
                _bookmarkMetadataLoading.contains(b.id),
              ),
            ),
          );
        }).toList(),
      ),
    );
  }

  /// Notion'daki Yer işareti (Bookmark) bloğuyla birebir aynı yerleşim:
  /// solda başlık + açıklama + favicon/alan adı satırı, sağda (varsa) kapak
  /// görseli — URL henüz girilmemişse veya önizleme hâlâ yükleniyorsa sade
  /// bir yer tutucu gösterilir (bkz. [_fetchBookmarkMetadata]).
  Widget _buildBookmarkCardContent(
    ThemeData theme,
    model.BookmarkData b,
    bool isLoading,
  ) {
    final hasUrl = b.url.trim().isNotEmpty;
    final title = b.title.trim().isNotEmpty ? b.title.trim() : b.url.trim();
    final hasDescription = b.description.trim().isNotEmpty;
    final hasImage = b.imageUrl.trim().isNotEmpty;

    return Container(
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        border: Border.all(color: theme.colorScheme.outlineVariant),
        borderRadius: BorderRadius.circular(8),
      ),
      clipBehavior: Clip.antiAlias,
      child: !hasUrl
          ? Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              child: Row(
                children: [
                  Icon(
                    Icons.bookmark_border,
                    size: 18,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                  const SizedBox(width: 8),
                  Text(
                    'Yer işareti ekle',
                    style: TextStyle(color: theme.colorScheme.onSurfaceVariant),
                  ),
                ],
              ),
            )
          : Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(14, 12, 10, 10),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            height: 1.3,
                            color: theme.colorScheme.onSurface,
                          ),
                        ),
                        if (hasDescription) ...[
                          const SizedBox(height: 4),
                          Text(
                            b.description.trim(),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12,
                              height: 1.3,
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                        Row(
                          children: [
                            if (isLoading)
                              SizedBox(
                                width: 14,
                                height: 14,
                                child: CircularProgressIndicator(
                                  strokeWidth: 1.6,
                                  color: theme.colorScheme.onSurfaceVariant,
                                ),
                              )
                            else if (b.faviconUrl.trim().isNotEmpty)
                              ClipRRect(
                                borderRadius: BorderRadius.circular(3),
                                child: Image.network(
                                  b.faviconUrl,
                                  width: 14,
                                  height: 14,
                                  errorBuilder: (_, _, _) => Icon(
                                    Icons.public,
                                    size: 14,
                                    color: theme.colorScheme.onSurfaceVariant,
                                  ),
                                ),
                              )
                            else
                              Icon(
                                Icons.public,
                                size: 14,
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                _displayDomain(b.url),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 12,
                                  color: theme.colorScheme.onSurfaceVariant,
                                ),
                              ),
                            ),
                            SizedBox(
                              width: 28,
                              height: 28,
                              child: IconButton(
                                visualDensity: VisualDensity.compact,
                                padding: EdgeInsets.zero,
                                constraints: const BoxConstraints(),
                                icon: const Icon(Icons.open_in_new, size: 15),
                                tooltip: 'Aç',
                                onPressed: () => _openUrl(b.url),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
                if (hasImage)
                  SizedBox(
                    width: 128,
                    child: Image.network(
                      b.imageUrl,
                      fit: BoxFit.cover,
                      errorBuilder: (_, _, _) => Container(
                        color: theme.colorScheme.surfaceContainerHighest,
                      ),
                    ),
                  ),
              ],
            ),
    );
  }

  /// Önizlemenin alan adı satırı için URL'den host çıkarır (ör.
  /// "www.thingiverse.com") — ayrıştırılamazsa ham URL'ye geri döner.
  String _displayDomain(String url) {
    final trimmed = url.trim();
    final uri = Uri.tryParse(
      trimmed.contains('://') ? trimmed : 'https://$trimmed',
    );
    final host = uri?.host ?? '';
    return host.isNotEmpty ? host : trimmed;
  }

  Widget _buildActiveBookmarkEditorOverlay(model.InknoteModel activeNote) {
    if (_activeEditingBookmarkId == null) return const SizedBox.shrink();
    final bookmark = activeNote.bookmarks
        .where((b) => b.id == _activeEditingBookmarkId)
        .firstOrNull;
    if (bookmark == null) return const SizedBox.shrink();
    final theme = Theme.of(context);

    return AnimatedBuilder(
      animation: _transformationController,
      builder: (context, _) {
        final Matrix4 m = _transformationController.value;
        final (scale, screenPos) = _screenPosAndScale(
          m,
          Offset(bookmark.x, bookmark.y),
        );
        return Positioned(
          left: screenPos.dx,
          top: screenPos.dy,
          child: Transform.scale(
            scale: scale,
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: bookmark.width,
              height: _kBookmarkEditorHeight,
              child: TapRegion(
                onTapOutside: (_) {
                  if (!_bookmarkUrlFocusNode.hasFocus) return;
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    if (!mounted || _bookmarkUrlFocusNode.hasFocus) return;
                    _commitActiveBookmarkEdit(activeNote);
                  });
                },
                child: Container(
                  decoration: BoxDecoration(
                    border: Border.all(color: theme.colorScheme.primary),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.bookmark_border,
                        size: 20,
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: MediaQuery(
                          data: MediaQuery.of(
                            context,
                          ).copyWith(textScaler: _kCanvasTextScaler),
                          child: TextField(
                            controller: _bookmarkUrlController,
                            focusNode: _bookmarkUrlFocusNode,
                            autofocus: true,
                            maxLines: 1,
                            style: const TextStyle(),
                            decoration: const InputDecoration(
                              border: InputBorder.none,
                              isDense: true,
                              contentPadding: EdgeInsets.zero,
                              hintText: 'https://…',
                            ),
                            keyboardType: TextInputType.url,
                            textInputAction: TextInputAction.done,
                            selectionControls: EnlargedTextSelectionControls(),
                            contextMenuBuilder:
                                buildEnlargedTextSelectionToolbar,
                            onSubmitted: (_) =>
                                _commitActiveBookmarkEdit(activeNote),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  // ------------------------------------------------------------------
  // Gömülü içerik (bkz. EmbedData) — v1'de Bookmark ile aynı şekle sahip
  // (bkz. EmbedData sınıf yorumu: gerçek canlı iframe/webview kapsam dışı),
  // bilinçli olarak AYRI liste/durum/widget olarak tutulur.

  Rect _measureEmbedBounds(model.EmbedData e) =>
      Rect.fromLTWH(e.x, e.y, e.width, _kEmbedCardHeight);

  void _insertEmbed(model.InknoteModel activeNote) {
    final textId = _activeEditingTextId;
    if (textId == null) return;
    final textData = activeNote.texts.where((t) => t.id == textId).firstOrNull;
    if (textData == null) return;
    final anchorY = textData.y;

    if (textData.text.trim().isEmpty && _newlyCreatedTextId == textId) {
      activeNote.texts.removeWhere((t) => t.id == textId);
      ref.read(canvasHistoryProvider.notifier).cancelIfLast(textId);
      setState(() {
        _activeEditingTextId = null;
        _newlyCreatedTextId = null;
        activeNote.updatedAt = DateTime.now();
      });
      ref.read(notesProvider.notifier).updateNote(activeNote);
    } else {
      _commitActiveTextEdit(activeNote);
    }
    _textFocusNode.unfocus();

    final placed = _findFreeSpot(
      Offset(_kPageContentLeft, anchorY),
      const Size(_kTextBoxWidth, _kEmbedCardHeight),
      activeNote,
    );
    final embed = model.EmbedData(
      id: DateTime.now().millisecondsSinceEpoch.toString(),
      x: placed.dx,
      y: placed.dy,
    );
    setState(() {
      activeNote.embeds.add(embed);
      activeNote.updatedAt = DateTime.now();
    });
    ref.read(notesProvider.notifier).updateNote(activeNote);
    ref
        .read(canvasHistoryProvider.notifier)
        .push(
          UndoableAction(
            tag: embed.id,
            undo: () => _removeEmbedById(activeNote, embed.id),
            redo: () => _reinsertEmbed(activeNote, embed),
          ),
        );
    _startEditingEmbed(activeNote, embed, isFreshlyCreated: true);
  }

  void _startEditingEmbed(
    model.InknoteModel activeNote,
    model.EmbedData embed, {
    bool isFreshlyCreated = false,
  }) {
    if (_isReadOnly) return;
    _commitAnyActiveEdit(activeNote);
    setState(() {
      _activeEditingEmbedId = embed.id;
      _newlyCreatedEmbedId = isFreshlyCreated ? embed.id : null;
      _embedUrlController.text = embed.url;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _embedUrlFocusNode.requestFocus();
    });
  }

  void _commitActiveEmbedEdit(model.InknoteModel activeNote) {
    if (_activeEditingEmbedId == null) return;
    final id = _activeEditingEmbedId!;
    final embed = activeNote.embeds.where((e) => e.id == id).firstOrNull;
    if (embed == null) {
      setState(() {
        _activeEditingEmbedId = null;
        _newlyCreatedEmbedId = null;
      });
      return;
    }
    final isFreshlyCreated = _newlyCreatedEmbedId == id;
    final oldUrl = embed.url;
    final newUrl = _embedUrlController.text;

    if (newUrl.trim().isEmpty) {
      activeNote.embeds.remove(embed);
      if (isFreshlyCreated) {
        ref.read(canvasHistoryProvider.notifier).cancelIfLast(id);
      } else {
        ref
            .read(canvasHistoryProvider.notifier)
            .push(
              UndoableAction(
                undo: () {
                  embed.url = oldUrl;
                  _reinsertEmbed(activeNote, embed);
                },
                redo: () => _removeEmbedById(activeNote, id),
              ),
            );
      }
    } else {
      embed.url = newUrl;
      if (!isFreshlyCreated && oldUrl != newUrl) {
        ref
            .read(canvasHistoryProvider.notifier)
            .push(
              UndoableAction(
                undo: () => _setEmbedUrl(activeNote, id, oldUrl),
                redo: () => _setEmbedUrl(activeNote, id, newUrl),
              ),
            );
      }
    }
    setState(() {
      _activeEditingEmbedId = null;
      _newlyCreatedEmbedId = null;
      activeNote.updatedAt = DateTime.now();
    });
    ref.read(notesProvider.notifier).updateNote(activeNote);
  }

  void _setEmbedUrl(model.InknoteModel activeNote, String id, String url) {
    if (!mounted) return;
    final embed = activeNote.embeds.where((e) => e.id == id).firstOrNull;
    if (embed == null) return;
    setState(() {
      embed.url = url;
      activeNote.updatedAt = DateTime.now();
    });
    ref.read(notesProvider.notifier).updateNote(activeNote);
  }

  void _removeEmbedById(model.InknoteModel activeNote, String id) {
    if (!mounted) return;
    setState(() {
      activeNote.embeds.removeWhere((e) => e.id == id);
      if (_activeEditingEmbedId == id) {
        _activeEditingEmbedId = null;
        _newlyCreatedEmbedId = null;
      }
      activeNote.updatedAt = DateTime.now();
    });
    ref.read(notesProvider.notifier).updateNote(activeNote);
  }

  void _reinsertEmbed(model.InknoteModel activeNote, model.EmbedData embed) {
    if (!mounted) return;
    setState(() {
      if (!activeNote.embeds.any((e) => e.id == embed.id)) {
        activeNote.embeds.add(embed);
      }
      activeNote.updatedAt = DateTime.now();
    });
    ref.read(notesProvider.notifier).updateNote(activeNote);
  }

  Widget _buildEmbedOverlays(model.InknoteModel activeNote) {
    final theme = Theme.of(context);
    return Positioned.fill(
      child: Stack(
        clipBehavior: Clip.none,
        children: activeNote.embeds.map((e) {
          final isEditing = e.id == _activeEditingEmbedId;
          if (isEditing) return const SizedBox.shrink();
          return Positioned(
            left: e.x,
            top: e.y,
            width: e.width,
            height: _kEmbedCardHeight,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => _startEditingEmbed(activeNote, e),
              child: Container(
                decoration: BoxDecoration(
                  border: Border.all(color: theme.colorScheme.outlineVariant),
                  borderRadius: BorderRadius.circular(8),
                ),
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.integration_instructions_outlined,
                      size: 20,
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        e.url.isEmpty ? 'Gömülü içerik ekle' : e.url,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: e.url.isEmpty
                              ? theme.colorScheme.onSurfaceVariant
                              : Color(e.colorValue),
                          decoration: e.url.isEmpty
                              ? TextDecoration.none
                              : TextDecoration.underline,
                        ),
                      ),
                    ),
                    if (e.url.isNotEmpty)
                      IconButton(
                        icon: const Icon(Icons.open_in_new, size: 18),
                        tooltip: 'Aç',
                        onPressed: () => _openUrl(e.url),
                      ),
                  ],
                ),
              ),
            ),
          );
        }).toList(),
      ),
    );
  }

  Widget _buildActiveEmbedEditorOverlay(model.InknoteModel activeNote) {
    if (_activeEditingEmbedId == null) return const SizedBox.shrink();
    final embed = activeNote.embeds
        .where((e) => e.id == _activeEditingEmbedId)
        .firstOrNull;
    if (embed == null) return const SizedBox.shrink();
    final theme = Theme.of(context);

    return AnimatedBuilder(
      animation: _transformationController,
      builder: (context, _) {
        final Matrix4 m = _transformationController.value;
        final (scale, screenPos) = _screenPosAndScale(
          m,
          Offset(embed.x, embed.y),
        );
        return Positioned(
          left: screenPos.dx,
          top: screenPos.dy,
          child: Transform.scale(
            scale: scale,
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: embed.width,
              height: _kEmbedCardHeight,
              child: TapRegion(
                onTapOutside: (_) {
                  if (!_embedUrlFocusNode.hasFocus) return;
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    if (!mounted || _embedUrlFocusNode.hasFocus) return;
                    _commitActiveEmbedEdit(activeNote);
                  });
                },
                child: Container(
                  decoration: BoxDecoration(
                    border: Border.all(color: theme.colorScheme.primary),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.integration_instructions_outlined,
                        size: 20,
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: MediaQuery(
                          data: MediaQuery.of(
                            context,
                          ).copyWith(textScaler: _kCanvasTextScaler),
                          child: TextField(
                            controller: _embedUrlController,
                            focusNode: _embedUrlFocusNode,
                            autofocus: true,
                            maxLines: 1,
                            style: const TextStyle(),
                            decoration: const InputDecoration(
                              border: InputBorder.none,
                              isDense: true,
                              contentPadding: EdgeInsets.zero,
                              hintText: 'https://…',
                            ),
                            keyboardType: TextInputType.url,
                            textInputAction: TextInputAction.done,
                            selectionControls: EnlargedTextSelectionControls(),
                            contextMenuBuilder:
                                buildEnlargedTextSelectionToolbar,
                            onSubmitted: (_) =>
                                _commitActiveEmbedEdit(activeNote),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  // ------------------------------------------------------------------
  // Dosya eki (bkz. FileAttachmentData) — "/" blok menüsünden eklenen, yerel
  // depoya kopyalanmış herhangi bir dosya. Toggle/Divider'ın aksine içeriği
  // metinle düzenlenmez: tek etkileşim dosya seçici (bkz. image/ses kaydı ile
  // aynı copyFileToAppStorage akışı) ve "Paylaş" eylemidir.

  Rect _measureFileAttachmentBounds(model.FileAttachmentData f) =>
      Rect.fromLTWH(f.x, f.y, f.width, _kFileAttachmentHeight);

  /// Aktif metin kutusunun yerine bir dosya eki ekler. Dosya seçici ASENKRON
  /// olduğundan, (Divider/Toggle'ın aksine) önce dosya seçimi TAMAMLANIR;
  /// kullanıcı seçimi iptal ederse aktif metin kutusuna hiç dokunulmaz.
  Future<void> _insertFileAttachment(model.InknoteModel activeNote) async {
    final textId = _activeEditingTextId;
    if (textId == null) return;
    final textData = activeNote.texts.where((t) => t.id == textId).firstOrNull;
    if (textData == null) return;
    final anchorY = textData.y;

    final picked = await file_picker.FilePicker.pickFile();
    if (picked == null || picked.path == null || !mounted) return;

    if (textData.text.trim().isEmpty && _newlyCreatedTextId == textId) {
      activeNote.texts.removeWhere((t) => t.id == textId);
      ref.read(canvasHistoryProvider.notifier).cancelIfLast(textId);
      setState(() {
        _activeEditingTextId = null;
        _newlyCreatedTextId = null;
        activeNote.updatedAt = DateTime.now();
      });
      ref.read(notesProvider.notifier).updateNote(activeNote);
    } else {
      _commitActiveTextEdit(activeNote);
    }
    _textFocusNode.unfocus();

    final savedPath = await copyFileToAppStorage(picked.path!, activeNote.id);
    if (!mounted) return;
    final placed = _findFreeSpot(
      Offset(_kPageContentLeft, anchorY),
      const Size(_kTextBoxWidth, _kFileAttachmentHeight),
      activeNote,
    );
    final file = model.FileAttachmentData(
      id: DateTime.now().millisecondsSinceEpoch.toString(),
      x: placed.dx,
      y: placed.dy,
      path: savedPath,
      fileName: picked.name,
    );
    setState(() {
      activeNote.fileAttachments.add(file);
      activeNote.updatedAt = DateTime.now();
    });
    ref.read(notesProvider.notifier).updateNote(activeNote);
    ref
        .read(canvasHistoryProvider.notifier)
        .push(
          UndoableAction(
            undo: () => _removeFileAttachmentById(activeNote, file.id),
            redo: () => _reinsertFileAttachment(activeNote, file),
          ),
        );
  }

  void _removeFileAttachmentById(model.InknoteModel activeNote, String id) {
    if (!mounted) return;
    setState(() {
      activeNote.fileAttachments.removeWhere((f) => f.id == id);
      activeNote.updatedAt = DateTime.now();
    });
    ref.read(notesProvider.notifier).updateNote(activeNote);
  }

  void _reinsertFileAttachment(
    model.InknoteModel activeNote,
    model.FileAttachmentData file,
  ) {
    if (!mounted) return;
    setState(() {
      if (!activeNote.fileAttachments.any((f) => f.id == file.id)) {
        activeNote.fileAttachments.add(file);
      }
      activeNote.updatedAt = DateTime.now();
    });
    ref.read(notesProvider.notifier).updateNote(activeNote);
  }

  Future<void> _shareFileAttachment(String path) async {
    await Share.shareXFiles([XFile(path)]);
  }

  Future<void> _confirmDeleteFileAttachment(
    model.InknoteModel activeNote,
    String id,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Dosyayı Sil'),
        content: const Text('Bu dosya ekini silmek istiyor musunuz?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Vazgeç'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Sil'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final file = activeNote.fileAttachments
        .where((f) => f.id == id)
        .firstOrNull;
    if (file == null) return;
    _removeFileAttachmentById(activeNote, id);
    ref
        .read(canvasHistoryProvider.notifier)
        .push(
          UndoableAction(
            undo: () => _reinsertFileAttachment(activeNote, file),
            redo: () => _removeFileAttachmentById(activeNote, id),
          ),
        );
  }

  Widget _buildFileAttachmentOverlays(model.InknoteModel activeNote) {
    final theme = Theme.of(context);
    return Positioned.fill(
      child: Stack(
        clipBehavior: Clip.none,
        children: activeNote.fileAttachments.map((f) {
          return Positioned(
            left: f.x,
            top: f.y,
            width: f.width,
            height: _kFileAttachmentHeight,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onLongPress: () => _confirmDeleteFileAttachment(activeNote, f.id),
              child: Container(
                decoration: BoxDecoration(
                  border: Border.all(color: theme.colorScheme.outlineVariant),
                  borderRadius: BorderRadius.circular(8),
                ),
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.attach_file,
                      size: 20,
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        f.fileName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: Color(f.colorValue)),
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.share_outlined, size: 18),
                      tooltip: 'Paylaş',
                      onPressed: () => _shareFileAttachment(f.path),
                    ),
                  ],
                ),
              ),
            ),
          );
        }).toList(),
      ),
    );
  }

  /// "/" menüsünü, imlecin bulunduğu satırın hemen altında (sığmazsa üstünde)
  /// ekran uzayında çizer — teknik, mevcut `_buildActiveTextEditorOverlay` ile
  /// birebir aynıdır (bkz. plan: "Zoom-independent floating overlay
  /// technique"): kanvas-yerel bir nokta `_transformationController`'ın
  /// matrisinden geçirilip dış (zoom'suz) Stack'e `Positioned` olarak
  /// yerleştirilir — `Transform.scale` burada TEKRAR UYGULANMAZ, böylece menü
  /// yakınlaştırma seviyesinden bağımsız sabit boyutta kalır.
  Widget _buildSlashMenuOverlay(model.InknoteModel activeNote) {
    return ValueListenableBuilder<_SlashMenuState?>(
      valueListenable: _slashMenuState,
      builder: (context, state, _) {
        if (state == null) return const SizedBox.shrink();
        final textData = activeNote.texts
            .where((t) => t.id == state.textId)
            .firstOrNull;
        if (textData == null) return const SizedBox.shrink();
        final options = _filteredSlashMenuOptions(state.filter);
        final highlighted = options.isEmpty
            ? 0
            : math.min(state.highlightedIndex, options.length - 1);

        return AnimatedBuilder(
          animation: _transformationController,
          builder: (context, _) {
            final Matrix4 m = _transformationController.value;
            final caretLocal = _textCaretLocalOffset(
              textData,
              _textController.text,
              _textController.selection.baseOffset,
            );
            final lineTopLocal = Offset(
              textData.x + _kTextHorizontalPadding + caretLocal.dx,
              textData.y + _kTextVerticalPadding + caretLocal.dy,
            );
            final lineHeight =
                _getVisualFontSize(textData.fontSize) *
                _kTextLineHeightMultiplier;
            final screenLineTop = MatrixUtils.transformPoint(m, lineTopLocal);
            final screenBelow = MatrixUtils.transformPoint(
              m,
              lineTopLocal + Offset(0, lineHeight),
            );

            final renderBox =
                _slashMenuKey.currentContext?.findRenderObject() as RenderBox?;
            final measuredHeight =
                renderBox?.size.height ?? BlockInsertMenu.maxHeight;
            final measuredWidth =
                renderBox?.size.width ?? BlockInsertMenu.width;

            final spaceBelow = _viewportHeight - screenBelow.dy;
            final spaceAbove = screenLineTop.dy;
            final openAbove =
                spaceBelow < measuredHeight + 8 && spaceAbove > spaceBelow;
            var top = openAbove
                ? (screenLineTop.dy - 4 - measuredHeight)
                : (screenBelow.dy + 4);
            var left = screenLineTop.dx;
            if (left + measuredWidth > _viewportWidth) {
              left = _viewportWidth - measuredWidth - 8;
            }
            if (left < 0) left = 8;
            if (top < 0) top = 8;

            return Positioned(
              left: left,
              top: top,
              child: KeyedSubtree(
                key: _slashMenuKey,
                child: BlockInsertMenu(
                  options: options,
                  highlightedIndex: highlighted,
                  onHover: (index) {
                    final current = _slashMenuState.value;
                    if (current != null) {
                      _slashMenuState.value = current.copyWith(
                        highlightedIndex: index,
                      );
                    }
                  },
                  onSelect: (option) =>
                      _handleSlashMenuSelect(activeNote, option),
                ),
              ),
            );
          },
        );
      },
    );
  }

  /// Mobilde notun köşesindeki VARDİYA RAPORU modu düğmesi. Mod açıkken
  /// düğme dolu ikon ve vurgulu renkle gösterilir.
  Widget _buildVardiyaRaporuModeButton() {
    final enabled = ref.watch(settingsProvider).isVardiyaRaporuEnabled;
    final theme = Theme.of(context);
    return FloatingActionButton.small(
      heroTag: 'vardiya_raporu_mode',
      tooltip: enabled ? 'VARDİYA RAPORU modu açık' : 'VARDİYA RAPORU modu',
      backgroundColor: enabled
          ? theme.colorScheme.primary
          : theme.colorScheme.surfaceContainerHighest,
      foregroundColor: enabled
          ? theme.colorScheme.onPrimary
          : theme.colorScheme.onSurfaceVariant,
      onPressed: () {
        ref
            .read(settingsProvider.notifier)
            .updateVardiyaRaporuEnabled(!enabled);
        // Mod değişince çubuk yeniden hesaplanır: açıkken gizlenir, kapanınca
        // geri gelir (bkz. _refreshWordSuggestions).
        _refreshWordSuggestions(
          _textController,
          isEditing: _activeEditingTextId != null && _textFocusNode.hasFocus,
        );
        _refreshWordSuggestions(
          _checklistRowController,
          isEditing:
              _activeEditingChecklistId != null &&
              _checklistRowFocusNode.hasFocus,
        );
      },
      child: Icon(enabled ? Icons.assignment : Icons.assignment_outlined),
    );
  }

  /// Klavyenin hemen üstünde, yatay kaydırılabilir öneri düğmeleri. Dokunuşlar
  /// GestureDetector ile yakalanır; böylece düzenleyicinin odağı ve klavyesi
  /// kapanmaz.
  Widget _buildWordSuggestionBar(model.InknoteModel activeNote) {
    return Positioned(
      left: 0,
      right: 0,
      bottom: 0,
      child: ValueListenableBuilder<_WordSuggestions?>(
        valueListenable: _wordSuggestions,
        builder: (context, suggestions, _) {
          if (suggestions == null) return const SizedBox.shrink();
          final theme = Theme.of(context);
          return Material(
            elevation: 4,
            color: theme.colorScheme.surfaceContainerHigh,
            child: SizedBox(
              height: _kWordSuggestionBarHeight,
              // role="listbox"/"option" karşılığı: Flutter'da ARIA değil,
              // kendi semantics ağacı üzerinden erişilebilirlik sağlanır —
              // çubuk bir liste, her çip seçilebilir bir seçenek olarak
              // işaretlenir; klavyeyle vurgulanan çip "seçili" sayılır
              // (aria-activedescendant karşılığı).
              child: Semantics(
                container: true,
                label: 'Kelime önerileri',
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  itemCount: suggestions.words.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 8),
                  itemBuilder: (context, index) {
                    final word = suggestions.words[index];
                    final isHighlighted =
                        suggestions.isNextWord &&
                        suggestions.highlightedIndex == index;
                    return Semantics(
                      button: true,
                      selected: isHighlighted,
                      label: TurkishText.toUpper(word),
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () => _applyWordSuggestion(activeNote, word),
                        child: Container(
                          alignment: Alignment.center,
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          decoration: BoxDecoration(
                            color: isHighlighted
                                ? theme.colorScheme.primary
                                : theme.colorScheme.secondaryContainer,
                            borderRadius: BorderRadius.circular(18),
                            border: isHighlighted
                                ? Border.all(
                                    color: theme.colorScheme.onPrimary,
                                    width: 1.5,
                                  )
                                : null,
                          ),
                          child: Text(
                            TurkishText.toUpper(word),
                            style: TextStyle(
                              fontSize: 15,
                              color: isHighlighted
                                  ? theme.colorScheme.onPrimary
                                  : theme.colorScheme.onSecondaryContainer,
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  void _clearBulkSelection() {
    if (!_isBulkSelecting) return;
    setState(() {
      _selectedTextIds.clear();
      _selectedChecklistIds.clear();
    });
  }

  void _toggleTextSelection(String id) {
    setState(() {
      if (!_selectedTextIds.remove(id)) _selectedTextIds.add(id);
    });
  }

  void _toggleChecklistSelection(String id) {
    setState(() {
      if (!_selectedChecklistIds.remove(id)) _selectedChecklistIds.add(id);
    });
  }

  /// Seçili tüm blokları tek bir undo/redo action'ı olarak siler.
  void _deleteSelectedBlocks(model.InknoteModel activeNote) {
    final removedTexts = activeNote.texts
        .where((t) => _selectedTextIds.contains(t.id))
        .toList();
    final removedChecklists = activeNote.checklists
        .where((c) => _selectedChecklistIds.contains(c.id))
        .toList();
    if (removedTexts.isEmpty && removedChecklists.isEmpty) return;
    final removedTextIds = removedTexts.map((t) => t.id).toSet();
    final removedChecklistIds = removedChecklists.map((c) => c.id).toSet();

    setState(() {
      activeNote.texts.removeWhere((t) => removedTextIds.contains(t.id));
      activeNote.checklists.removeWhere(
        (c) => removedChecklistIds.contains(c.id),
      );
      _selectedTextIds.clear();
      _selectedChecklistIds.clear();
      activeNote.updatedAt = DateTime.now();
    });
    ref.read(notesProvider.notifier).updateNote(activeNote);

    ref
        .read(canvasHistoryProvider.notifier)
        .push(
          UndoableAction(
            undo: () {
              if (!mounted) return;
              setState(() {
                activeNote.texts.addAll(removedTexts);
                activeNote.checklists.addAll(removedChecklists);
                activeNote.updatedAt = DateTime.now();
              });
              ref.read(notesProvider.notifier).updateNote(activeNote);
            },
            redo: () {
              if (!mounted) return;
              setState(() {
                activeNote.texts.removeWhere(
                  (t) => removedTextIds.contains(t.id),
                );
                activeNote.checklists.removeWhere(
                  (c) => removedChecklistIds.contains(c.id),
                );
                activeNote.updatedAt = DateTime.now();
              });
              ref.read(notesProvider.notifier).updateNote(activeNote);
            },
          ),
        );
  }

  /// Seçili tüm blokları (konumu hafifçe kaydırılmış halde) çoğaltır ve yeni
  /// kopyaları seçili bırakır; böylece kullanıcı onları hemen sürükleyip
  /// orijinallerinden ayırabilir. Tek bir undo/redo action'ı olarak kaydedilir.
  void _duplicateSelectedBlocks(model.InknoteModel activeNote) {
    _commitAnyActiveEdit(activeNote);
    final selectedTexts = activeNote.texts
        .where((t) => _selectedTextIds.contains(t.id))
        .toList();
    final selectedChecklists = activeNote.checklists
        .where((c) => _selectedChecklistIds.contains(c.id))
        .toList();
    if (selectedTexts.isEmpty && selectedChecklists.isEmpty) return;

    const double kDuplicateOffset = 24.0;
    // Tek bir zaman damgasına sayaç ekleyerek aynı milisaniyede üretilen
    // birden fazla kopyanın id çakışmasını önlüyoruz (bkz. diğer
    // _create*/_add* metodlarındaki millisecondsSinceEpoch deseni).
    final baseId = DateTime.now().millisecondsSinceEpoch;
    int idCounter = 0;
    String nextId() => '${baseId}_${idCounter++}';

    final newTexts = selectedTexts
        .map(
          (t) => model.TextData(
            id: nextId(),
            text: t.text,
            // x/width sabit — metin kutuları artık taşınamaz/boyutlandırılamaz
            // (bkz. _kTextBoxWidth); sadece y kaydırılır.
            x: _kPageContentLeft,
            y: t.y + kDuplicateOffset,
            width: _kTextBoxWidth,
            height: t.height,
            colorValue: t.colorValue,
            fontSize: t.fontSize,
            isBold: t.isBold,
            isItalic: t.isItalic,
          ),
        )
        .toList();
    final newChecklists = selectedChecklists
        .map(
          (c) => model.ChecklistData(
            id: nextId(),
            x: c.x + kDuplicateOffset,
            y: c.y + kDuplicateOffset,
            width: c.width,
            colorValue: c.colorValue,
            rows: c.rows
                .map(
                  (r) => model.ChecklistRow(
                    id: nextId(),
                    text: r.text,
                    checked: r.checked,
                  ),
                )
                .toList(),
            isBulletList: c.isBulletList,
          ),
        )
        .toList();

    final newTextIds = newTexts.map((t) => t.id).toSet();
    final newChecklistIds = newChecklists.map((c) => c.id).toSet();

    setState(() {
      activeNote.texts.addAll(newTexts);
      activeNote.checklists.addAll(newChecklists);
      // Yeni kopyalar seçili bırakılır ki kullanıcı onları hemen taşıyabilsin.
      _selectedTextObjectId = null;
      _selectedTextIds
        ..clear()
        ..addAll(newTextIds);
      _selectedChecklistIds
        ..clear()
        ..addAll(newChecklistIds);
      activeNote.updatedAt = DateTime.now();
    });
    ref.read(notesProvider.notifier).updateNote(activeNote);

    ref
        .read(canvasHistoryProvider.notifier)
        .push(
          UndoableAction(
            undo: () {
              if (!mounted) return;
              setState(() {
                activeNote.texts.removeWhere((t) => newTextIds.contains(t.id));
                activeNote.checklists.removeWhere(
                  (c) => newChecklistIds.contains(c.id),
                );
                _selectedTextIds.removeAll(newTextIds);
                _selectedChecklistIds.removeAll(newChecklistIds);
                activeNote.updatedAt = DateTime.now();
              });
              ref.read(notesProvider.notifier).updateNote(activeNote);
            },
            redo: () {
              if (!mounted) return;
              setState(() {
                activeNote.texts.addAll(newTexts);
                activeNote.checklists.addAll(newChecklists);
                activeNote.updatedAt = DateTime.now();
              });
              ref.read(notesProvider.notifier).updateNote(activeNote);
            },
          ),
        );
  }

  /// Her metin kutusu ve checklist bloğunun GERÇEK sınırları üzerine,
  /// dokunulunca seçimi aç/kapa yapan şeffaf bir vurgu katmanı çizer. Metin/
  /// checklist katmanlarının ÜSTÜNDE olduğu için dokunuşu önce bu alır —
  /// altındaki normal düzenleme başlatma mantığına hiç ulaşmaz (bkz. Stack
  /// hit-test sırası: üstteki kardeş widget önce test edilir).
  Widget _buildBulkSelectionOverlay(model.InknoteModel activeNote) {
    if (!_isBulkSelecting) return const SizedBox.shrink();
    final theme = Theme.of(context);
    Widget highlight(Rect rect, bool isSelected, VoidCallback onTap) {
      return Positioned(
        left: rect.left,
        top: rect.top,
        width: rect.width,
        height: rect.height,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: Container(
            decoration: BoxDecoration(
              color: isSelected
                  ? theme.colorScheme.primary.withValues(alpha: 0.18)
                  : theme.colorScheme.surface.withValues(alpha: 0.35),
              border: Border.all(
                color: isSelected
                    ? theme.colorScheme.primary
                    : theme.colorScheme.outline.withValues(alpha: 0.4),
                width: isSelected ? 2 : 1,
              ),
              borderRadius: BorderRadius.circular(4),
            ),
          ),
        ),
      );
    }

    return Positioned.fill(
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          for (final t in activeNote.texts)
            highlight(
              _measureTextBounds(t),
              _selectedTextIds.contains(t.id),
              () => _toggleTextSelection(t.id),
            ),
          for (final c in activeNote.checklists)
            highlight(
              _measureChecklistBounds(c),
              _selectedChecklistIds.contains(c.id),
              () => _toggleChecklistSelection(c.id),
            ),
        ],
      ),
    );
  }

  /// [_pdfSelectBlocks] üzerinde verilen canvas-uzayı konumuna (sayfa ofseti
  /// dahil) en yakın satırın index'ini döndürür. Tam isabet olmayınca küçük
  /// bir tolerans (inflate) ile yakın satırları da kabul eder — ince satır
  /// aralarına denk gelen dokunuşlar boşa gitmesin.
  int? _pdfSelectLineIndexAt(Offset canvasPosition) {
    for (int i = 0; i < _pdfSelectBlocks.length; i++) {
      final block = _pdfSelectBlocks[i];
      final rect = block
          .toCanvasRect(_kPdfCanvasPageWidth, _kPdfCanvasPageHeight)
          .shift(Offset(0, block.pageIndex * _kPdfCanvasPageHeight));
      if (rect.inflate(4).contains(canvasPosition)) return i;
    }
    return null;
  }

  /// PDF metin seçim modu: sayfa görüntüsünün üstüne, arama index'indeki her
  /// satır için dokunma/sürükleme ile seçilebilen şeffaf bir katman çizer.
  /// Satırlar JPEG görüntüye aittir — gerçek bir metin render'ı yoktur, bu
  /// yalnızca önceden çıkarılmış satır dikdörtgenleri üzerinde çalışan bir
  /// seçim arayüzüdür (bkz. [PdfTextIndexService]).
  Widget _buildPdfTextSelectionOverlay(model.InknoteModel activeNote) {
    if (!_isPdfTextSelectMode || !_hasPdf) return const SizedBox.shrink();
    final theme = Theme.of(context);

    void selectRange(int a, int b) {
      final int lo = math.min(a, b);
      final int hi = math.max(a, b);
      setState(() {
        _selectedPdfLineIndices = {for (int i = lo; i <= hi; i++) i};
      });
    }

    return Positioned.fill(
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onTapUp: (details) {
          final idx = _pdfSelectLineIndexAt(details.localPosition);
          setState(() {
            _pdfSelectAnchorIndex = idx;
            _selectedPdfLineIndices = idx == null ? {} : {idx};
          });
        },
        onPanStart: (details) {
          final idx = _pdfSelectLineIndexAt(details.localPosition);
          if (idx == null) return;
          _pdfSelectAnchorIndex = idx;
          setState(() => _selectedPdfLineIndices = {idx});
        },
        onPanUpdate: (details) {
          final anchor = _pdfSelectAnchorIndex;
          if (anchor == null) return;
          final idx = _pdfSelectLineIndexAt(details.localPosition);
          if (idx == null) return;
          selectRange(anchor, idx);
        },
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            for (int i = 0; i < _pdfSelectBlocks.length; i++)
              if (_selectedPdfLineIndices.contains(i))
                Builder(
                  builder: (context) {
                    final block = _pdfSelectBlocks[i];
                    final rect = block
                        .toCanvasRect(
                          _kPdfCanvasPageWidth,
                          _kPdfCanvasPageHeight,
                        )
                        .shift(
                          Offset(0, block.pageIndex * _kPdfCanvasPageHeight),
                        );
                    return Positioned(
                      left: rect.left,
                      top: rect.top,
                      width: rect.width,
                      height: rect.height,
                      child: IgnorePointer(
                        child: Container(
                          color: theme.colorScheme.primary.withValues(
                            alpha: 0.28,
                          ),
                        ),
                      ),
                    );
                  },
                ),
          ],
        ),
      ),
    );
  }

  /// PDF metin seçim modundayken ekranın üstünde duran durum/aksiyon şeridi:
  /// index hâlâ kuruluyorsa ilerleme, seçim varsa "Kopyala", her zaman
  /// "Kapat". Ekran uzayında çizilir (bkz. [_buildBulkSelectionActionBar]).
  Widget _buildPdfTextSelectionActionBar(model.InknoteModel activeNote) {
    if (!_isPdfTextSelectMode) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final int count = _selectedPdfLineIndices.length;
    return Positioned(
      top: 12,
      left: 0,
      right: 0,
      child: Center(
        child: Material(
          elevation: 4,
          borderRadius: BorderRadius.circular(24),
          color: theme.colorScheme.surface,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (_pdfSelectIndexLoading)
                  const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 8),
                    child: SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  ),
                Text(
                  _pdfSelectIndexLoading
                      ? 'Metin taranıyor...'
                      : count == 0
                      ? 'Kopyalamak için satır seçin'
                      : '$count satır seçildi',
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    color: theme.colorScheme.onSurface,
                  ),
                ),
                if (count > 0) ...[
                  const SizedBox(width: 8),
                  IconButton(
                    icon: const Icon(Icons.copy),
                    tooltip: 'Kopyala',
                    onPressed: _copySelectedPdfText,
                  ),
                ],
                const SizedBox(width: 4),
                IconButton(
                  icon: const Icon(Icons.close),
                  tooltip: 'Kapat',
                  onPressed: () => _togglePdfTextSelectMode(activeNote),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Seçim modundayken ekranın üstünde sabit duran, sayım ve toplu
  /// aksiyonları (Sil/Kapat) gösteren şerit. Ekran uzayında çizilir — metin
  /// düzenleyici overlay'lerle aynı sebep (bkz. _buildActiveTextEditorOverlay).
  Widget _buildBulkSelectionActionBar(model.InknoteModel activeNote) {
    if (!_isBulkSelecting) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final count = _selectedTextIds.length + _selectedChecklistIds.length;
    return Positioned(
      top: 12,
      left: 0,
      right: 0,
      child: Center(
        child: Material(
          elevation: 4,
          borderRadius: BorderRadius.circular(24),
          color: theme.colorScheme.surface,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '$count seçildi',
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    color: theme.colorScheme.onSurface,
                  ),
                ),
                const SizedBox(width: 8),
                IconButton(
                  icon: const Icon(Icons.control_point_duplicate),
                  tooltip: 'Seçilenleri Çoğalt',
                  onPressed: () => _duplicateSelectedBlocks(activeNote),
                ),
                IconButton(
                  icon: const Icon(Icons.copy_outlined),
                  tooltip: 'Kopyala',
                  onPressed: () => _copySelectedBlocks(activeNote),
                ),
                IconButton(
                  icon: const Icon(Icons.delete_outline),
                  tooltip: 'Seçilenleri Sil',
                  onPressed: () => _deleteSelectedBlocks(activeNote),
                ),
                IconButton(
                  icon: const Icon(Icons.close),
                  tooltip: 'Seçimi Kapat',
                  onPressed: _clearBulkSelection,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // ------------------------------------------------------------------
  // Ses kaydı paneli — madde 4

  /// Panelde tamamlanan bir kaydı nota ekler, paneli kapatır ve undo/redo'ya
  /// kaydeder (bkz. plan: audio add/delete aynı `canvasHistoryProvider`'ı
  /// `VoiceNotePlayerWidget` ile paylaşır).
  Future<void> _saveRecordedAudio(
    RecordedAudio result,
    model.InknoteModel activeNote,
  ) async {
    final savedPath = await copyFileToAppStorage(result.path, activeNote.id);
    final audio = model.AudioNoteData(
      id: DateTime.now().millisecondsSinceEpoch.toString(),
      path: savedPath,
      durationMs: result.durationMs,
      createdAt: DateTime.now(),
    );
    if (!mounted) return;
    setState(() {
      activeNote.audioNotes.add(audio);
      activeNote.updatedAt = DateTime.now();
      _showRecorderPanel = false;
    });
    ref.read(notesProvider.notifier).updateNote(activeNote);

    ref
        .read(canvasHistoryProvider.notifier)
        .push(
          UndoableAction(
            undo: () => _removeAudioNoteById(activeNote, audio.id),
            redo: () => _reinsertAudioNote(activeNote, audio),
          ),
        );
  }

  void _removeAudioNoteById(model.InknoteModel activeNote, String id) {
    if (!mounted) return;
    setState(() {
      activeNote.audioNotes.removeWhere((a) => a.id == id);
      activeNote.updatedAt = DateTime.now();
    });
    ref.read(notesProvider.notifier).updateNote(activeNote);
  }

  void _reinsertAudioNote(
    model.InknoteModel activeNote,
    model.AudioNoteData audio,
  ) {
    if (!mounted) return;
    setState(() {
      if (!activeNote.audioNotes.any((a) => a.id == audio.id)) {
        activeNote.audioNotes.add(audio);
      }
      activeNote.updatedAt = DateTime.now();
    });
    ref.read(notesProvider.notifier).updateNote(activeNote);
  }

  /// Bir toolbar butonunun hemen altında açılacak popup menü için, o
  /// butonun ekran konumunu `RelativeRect` olarak hesaplar. Silgi ve El
  /// Yazısı kalınlık menüleri aynı "butonun altında aç" düzenini paylaşır.
  RelativeRect? _menuPositionBelow(BuildContext anchorContext) {
    final renderBox = anchorContext.findRenderObject() as RenderBox?;
    final overlay =
        Overlay.of(anchorContext).context.findRenderObject() as RenderBox?;
    if (renderBox == null || overlay == null) return null;

    final topLeft = renderBox.localToGlobal(Offset.zero, ancestor: overlay);
    final bottomRight = renderBox.localToGlobal(
      renderBox.size.bottomRight(Offset.zero),
      ancestor: overlay,
    );
    return RelativeRect.fromRect(
      Rect.fromPoints(topLeft, bottomRight),
      Offset.zero & overlay.size,
    );
  }

  /// Silgi butonuna, silgi zaten aktifken tekrar basıldığında kalınlık
  /// menüsünü butonun hemen altında açar (madde 6). Silgi modu menü açıkken
  /// de aktif kalmaya devam eder.
  Future<void> _showEraserThicknessMenu(BuildContext anchorContext) {
    return _showThicknessSliderMenu(
      anchorContext: anchorContext,
      initial: _eraserSize,
      min: 5.0,
      max: 80.0,
      previewBuilder: (size) => Icon(
        Icons.crop_square,
        size: size.clamp(6.0, 56.0),
        color: Colors.grey,
      ),
      onChanged: (v) => setState(() => _eraserSize = v),
    );
  }

  /// El Yazısı butonuna, kalem modu zaten aktifken tekrar basıldığında
  /// çizgi kalınlığı menüsünü butonun hemen altında açar (madde 6) — daha
  /// önce toolbar'da ayrı duran çizgi kalınlığı seçicisinin yerini alır.
  Future<void> _showPenThicknessMenu(BuildContext anchorContext) {
    return _showThicknessSliderMenu(
      anchorContext: anchorContext,
      initial: _strokeSize,
      min: 0.5,
      max: 20.0,
      previewBuilder: (size) => Container(
        width: 56,
        height: size.clamp(0.5, 20.0),
        color: Colors.grey,
      ),
      onChanged: (v) => setState(() => _strokeSize = v),
    );
  }

  /// Kalem/silgi kalınlığı için ondalıklı (0.5 adımlı), hassas bir Slider
  /// içeren popup menü — eskiden her biri yalnızca 3 sabit kademeden (ör.
  /// 2/5/10) seçim yaptıran `showMenu<double>` çağrılarının yerini alır.
  /// [PopupMenuItem.enabled]`false` olduğundan item'ın kendi InkWell'i
  /// Slider'ın sürükleme jestiyle çakışmaz (Slider kendi GestureDetector'ını
  /// normal şekilde kazanır); menü yalnızca dışarı dokunulunca kapanır, bu
  /// sırada her sürükleme adımı [onChanged] ile canlı uygulanır.
  Future<void> _showThicknessSliderMenu({
    required BuildContext anchorContext,
    required double initial,
    required double min,
    required double max,
    required Widget Function(double size) previewBuilder,
    required ValueChanged<double> onChanged,
  }) async {
    final position = _menuPositionBelow(anchorContext);
    if (position == null) return;

    // `current`, StatefulBuilder'ın DIŞINDA tutulur: builder her
    // setMenuState'te yeniden çağrılsa da bu değişken showMenu çağrısı
    // boyunca TEK seferlik oluşturulur — builder içinde olsaydı her
    // yeniden çizimde `initial`e sıfırlanır, Slider hiç hareket edemezdi.
    var current = initial;
    await showMenu<void>(
      context: anchorContext,
      position: position,
      items: [
        PopupMenuItem<void>(
          enabled: false,
          child: StatefulBuilder(
            builder: (context, setMenuState) {
              return SizedBox(
                width: 260,
                child: Row(
                  children: [
                    SizedBox(
                      width: 56,
                      height: 44,
                      child: Center(child: previewBuilder(current)),
                    ),
                    Expanded(
                      child: Slider(
                        value: current,
                        min: min,
                        max: max,
                        divisions: ((max - min) / 0.5).round(),
                        label: current.toStringAsFixed(1),
                        onChanged: (v) {
                          setMenuState(() => current = v);
                          onChanged(v);
                        },
                      ),
                    ),
                    SizedBox(
                      width: 36,
                      child: Text(
                        current.toStringAsFixed(1),
                        textAlign: TextAlign.center,
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  /// Başlık ön ayarları: model birimi fontSize (bkz. _getVisualFontSize).
  /// İlk değer ("Normal") notların her zaman sahip olduğu eski sabit 12.0.
  /// Üç başlık seviyesi (bkz. _kHeading1/2/3FontSize), "/" blok menüsündeki
  /// Başlık 1/2/3 seçenekleriyle aynı değerleri kullanır.
  static const List<(String, double)> _kHeadingFontSizePresets = [
    ('Normal', 12.0),
    ('Başlık 3', _kHeading3FontSize),
    ('Başlık 2', _kHeading2FontSize),
    ('Başlık 1', _kHeading1FontSize),
  ];

  /// "Başlık" butonuna basınca açılan ön ayar menüsü (madde: Markdown tarzı
  /// başlık biçimlendirmesi, ham sözdizimi olmadan tek tıkla). Aktif
  /// düzenlenen bir metin kutusu varsa doğrudan onun fontSize'ını değiştirir;
  /// yoksa bir sonraki YENİ metin kutusu için ön seçim olarak saklanır.
  Future<void> _showHeadingMenu(
    BuildContext anchorContext,
    model.InknoteModel activeNote,
  ) async {
    final position = _menuPositionBelow(anchorContext);
    if (position == null) return;

    final selected = await showMenu<double>(
      context: anchorContext,
      position: position,
      items: [
        for (final (label, size) in _kHeadingFontSizePresets)
          PopupMenuItem(
            value: size,
            child: Text(
              label,
              style: TextStyle(
                fontSize: 14 + (size - 12.0),
                fontWeight: size > 12.0 ? FontWeight.bold : FontWeight.normal,
              ),
            ),
          ),
      ],
    );
    if (selected == null || !mounted) return;
    if (_activeEditingTextId != null) {
      // Geri alınabilir: bkz. _setActiveTextFontSize (eskiden burada undo
      // kaydı push edilmiyordu — "/" menüsüyle paylaşılan ortak yol).
      _setActiveTextFontSize(activeNote, selected);
    } else {
      setState(() => _textFontSize = selected);
    }
  }

  Widget _buildToolbar(
    model.InknoteModel activeNote,
    Color canvasBackgroundColor,
  ) {
    final theme = Theme.of(context);
    final canvasHistory = ref.watch(canvasHistoryProvider);

    return Container(
      color: theme.colorScheme.surface,
      height: 56.0,
      child: Scrollbar(
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 16.0),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              // Text Toggle
              IconButton(
                icon: const Icon(Icons.text_fields),
                color: _isTextMode
                    ? theme.colorScheme.primary
                    : theme.colorScheme.onSurfaceVariant,
                tooltip: 'Metin Aracı (Text)',
                onPressed: () {
                  _commitAnyActiveEdit(activeNote);
                  setState(() {
                    _isTextMode = !_isTextMode;
                    _isChecklistMode = false;
                    _isEraserMode = false;
                    _isHighlighterMode = false;
                    _isPdfTextSelectMode = false;
                  });
                },
              ),

              // Metin -> Checklist dönüştürme: sadece bir metin kutusu
              // düzenlenirken görünür (madde: düz metin/checklist tek
              // tıkla dönüştürülebilmeli).
              if (_activeEditingTextId != null)
                IconButton(
                  icon: const Icon(Icons.playlist_add_check),
                  color: theme.colorScheme.onSurfaceVariant,
                  tooltip: "Checklist'e Dönüştür",
                  onPressed: () => _convertActiveTextToChecklist(activeNote),
                ),

              // Checklist -> Metin dönüştürme: sadece bir checklist satırı
              // düzenlenirken görünür (ters yön).
              if (_activeEditingChecklistId != null)
                IconButton(
                  icon: const Icon(Icons.notes),
                  color: theme.colorScheme.onSurfaceVariant,
                  tooltip: 'Metne Dönüştür',
                  onPressed: () => _convertActiveChecklistToText(activeNote),
                ),

              const SizedBox(width: 8),

              // Checklist Toggle (madde 1: "Yapılacaklar") — metin aracıyla
              // aynı desen: aktifken sayfanın herhangi bir satırına
              // dokunarak yeni blok açar (eskiden yalnızca sabit bir
              // konuma tek seferlik ekliyordu).
              IconButton(
                icon: const Icon(Icons.checklist_rounded),
                color: _isChecklistMode
                    ? theme.colorScheme.primary
                    : theme.colorScheme.onSurfaceVariant,
                tooltip: 'Yapılacaklar',
                onPressed: () {
                  _commitAnyActiveEdit(activeNote);
                  setState(() {
                    _isChecklistMode = !_isChecklistMode;
                    _isTextMode = false;
                    _isEraserMode = false;
                    _isHighlighterMode = false;
                    _isPdfTextSelectMode = false;
                  });
                },
              ),

              const SizedBox(width: 24),

              if (_hasPdf) const SizedBox(width: 8),

              // PDF Metin Seçimi: sayfa bir JPEG görüntü olduğu için,
              // arama index'indeki satır kutularını seçip kopyalamayı sağlar.
              if (_hasPdf)
                IconButton(
                  icon: const Icon(Icons.highlight_alt),
                  color: _ocrIndexing
                      ? theme.colorScheme.onSurfaceVariant.withValues(
                          alpha: 0.4,
                        )
                      : _isPdfTextSelectMode
                      ? theme.colorScheme.primary
                      : theme.colorScheme.onSurfaceVariant,
                  tooltip: _ocrIndexing
                      ? 'OCR işlemi devam ediyor...'
                      : 'PDF Metnini Seç',
                  onPressed: _ocrIndexing
                      ? null
                      : () => _togglePdfTextSelectMode(activeNote),
                ),

              const SizedBox(width: 8),

              // Matematik: el yazısıyla çizilen ifadeyi MyScript iink ile
              // tanıyıp (ve isteğe bağlı olarak çözüp) sayfaya bir blok
              // olarak ekler. Diğer mod düğmelerinin aksine kalıcı bir mod
              // açmaz — "/" menüsündeki diğer blok eklemeleri gibi tek
              // seferlik bir aksiyondur (bkz. _insertDivider).
              IconButton(
                icon: const Icon(Icons.functions),
                color: theme.colorScheme.onSurfaceVariant,
                tooltip: 'Matematik',
                onPressed: () => _openMathInputDialog(activeNote),
              ),

              const SizedBox(width: 8),

              // Tümünü Seç: dokunmatik cihazlarda Ctrl+A'ya erişimi olmayan
              // kullanıcılar için de blok-düzeyinde çoklu seçime giriş.
              IconButton(
                icon: const Icon(Icons.select_all),
                color: _isBulkSelecting
                    ? theme.colorScheme.primary
                    : theme.colorScheme.onSurfaceVariant,
                tooltip: 'Tümünü Seç',
                onPressed: () => _selectAllFromToolbar(activeNote),
              ),

              const SizedBox(width: 8),

              // Eraser Toggle (madde 6): ilk basış modu açar; silgi zaten
              // aktifken tekrar basmak kalınlık menüsünü açar (modu kapatmaz).
              Builder(
                builder: (btnContext) => IconButton(
                  icon: EraserIconWidget(
                    color: (_isEraserMode || _isBarrelEraserActive)
                        ? theme.colorScheme.primary
                        : theme.colorScheme.onSurfaceVariant,
                  ),
                  tooltip: _isEraserMode
                      ? 'Silgi Kalınlığı (tekrar dokunun)'
                      : 'Eraser',
                  onPressed: () {
                    if (_isEraserMode) {
                      _showEraserThicknessMenu(btnContext);
                    } else {
                      _commitAnyActiveEdit(activeNote);
                      setState(() {
                        _isEraserMode = true;
                        _isHighlighterMode = false;
                        _isTextMode = false;
                        _isChecklistMode = false;
                        _isPdfTextSelectMode = false;
                      });
                    }
                  },
                ),
              ),

              const SizedBox(width: 8),

              // Ses Kaydı Paneli Aç/Kapa (madde 4)
              IconButton(
                icon: Icon(_showRecorderPanel ? Icons.mic : Icons.mic_none),
                color: _showRecorderPanel
                    ? theme.colorScheme.primary
                    : theme.colorScheme.onSurfaceVariant,
                tooltip: 'Ses Kaydı',
                onPressed: () =>
                    setState(() => _showRecorderPanel = !_showRecorderPanel),
              ),

              const SizedBox(width: 16),

              // Pano'dan Yapıştır (pano doluyken görünür)
              if (ImageManipulationHelper.hasClipboardImage) ...[
                const SizedBox(width: 8),
                IconButton(
                  icon: const Icon(Icons.content_paste_rounded),
                  color: Theme.of(context).colorScheme.primary,
                  tooltip: 'Görseli Yapıştır',
                  onPressed: () {
                    // Ekranın üst-ortasına (canvas koordinatları) yapıştır
                    final m = _transformationController.value;
                    final scale = m.entry(0, 0);
                    final tx = m.entry(0, 3);
                    final ty = m.entry(1, 3);
                    final cx =
                        (-tx + MediaQuery.sizeOf(context).width / 2) / scale;
                    final cy = (-ty + _viewportHeight / 2) / scale;
                    _pasteAtCanvasPos(Offset(cx, cy), activeNote);
                  },
                ),
              ],

              // Undo / Redo (Moved to end)
              IconButton(
                icon: const Icon(Icons.undo),
                color: theme.colorScheme.onSurfaceVariant,
                onPressed: canvasHistory.canUndo
                    ? () => _undo(activeNote)
                    : null,
                tooltip: 'Undo',
              ),
              IconButton(
                icon: const Icon(Icons.redo),
                color: theme.colorScheme.onSurfaceVariant,
                onPressed: canvasHistory.canRedo
                    ? () => _redo(activeNote)
                    : null,
                tooltip: 'Redo',
              ),

              // Delete last page (only show if more than 1 page)
              if (activeNote.pageCount > 1) ...[
                const SizedBox(width: 4),
                IconButton(
                  icon: const Icon(Icons.delete_sweep_outlined),
                  color: theme.colorScheme.error,
                  tooltip: 'Son sayfayı sil',
                  onPressed: () async {
                    final confirmed = await showDialog<bool>(
                      context: context,
                      builder: (ctx) => AlertDialog(
                        title: const Text('Son sayfayı sil'),
                        content: const Text(
                          'Son sayfa silinecek. Bu işlem geri alınamaz.',
                        ),
                        actions: [
                          TextButton(
                            onPressed: () => Navigator.pop(ctx, false),
                            child: const Text('Vazgeç'),
                          ),
                          TextButton(
                            onPressed: () => Navigator.pop(ctx, true),
                            style: TextButton.styleFrom(
                              foregroundColor: theme.colorScheme.error,
                            ),
                            child: const Text('Sil'),
                          ),
                        ],
                      ),
                    );
                    if (confirmed == true) {
                      final lastPageTop = 1131.0 * (activeNote.pageCount - 1);
                      final removedStrokes = activeNote.strokes.where((s) {
                        if (s.points.isEmpty) return false;
                        return s.points.any((p) => p.y >= lastPageTop);
                      }).toList();

                      setState(() {
                        activeNote.strokes.removeWhere(removedStrokes.contains);
                        // Remove texts on the last page
                        activeNote.texts.removeWhere((t) => t.y >= lastPageTop);
                        activeNote.pageCount -= 1;
                        activeNote.updatedAt = DateTime.now();
                      });

                      _removeStrokesFromDrawingCache(removedStrokes);
                      _strokeRepaintTick.value++;
                      ref.read(notesProvider.notifier).updateNote(activeNote);
                    }
                  },
                ),
              ],

              const SizedBox(width: 24),
            ],
          ),
        ),
      ),
    );
  }

  /// Samsung Notes tarzı alt araç çubuğu: sayfanın en altında (klavye
  /// açıldığında onun hemen üstünde) sadece en sık kullanılan biçimlendirme
  /// araçlarını barındırır — el yazısı, renkler/palet, kalın/italik/başlık
  /// ve fosforlu kalem. Diğer tüm araçlar (metin/checklist modları, arama,
  /// matematik, silgi vb.) üstteki [_buildToolbar]'da kalır.
  Widget _buildBottomToolbar(
    model.InknoteModel activeNote,
    Color canvasBackgroundColor,
  ) {
    final theme = Theme.of(context);

    return Container(
      color: theme.colorScheme.surface,
      height: 56.0,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16.0),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            // El Yazısı Toggle — ilk basış modu açar; mod zaten aktifken
            // tekrar basmak çizgi kalınlığı menüsünü açar (bkz. üstteki
            // eski konumuyla birebir aynı davranış).
            Builder(
              builder: (btnContext) => IconButton(
                icon: const Icon(Icons.draw),
                color: _isPenMode
                    ? theme.colorScheme.primary
                    : theme.colorScheme.onSurfaceVariant,
                tooltip: _isPenMode
                    ? 'Çizgi Kalınlığı (tekrar dokunun)'
                    : 'El Yazısı',
                onPressed: () {
                  if (_isPenMode) {
                    _showPenThicknessMenu(btnContext);
                  } else {
                    _commitAnyActiveEdit(activeNote);
                    setState(() {
                      _isTextMode = false;
                      _isChecklistMode = false;
                      _isEraserMode = false;
                      _isHighlighterMode = false;
                      _isPdfTextSelectMode = false;
                    });
                  }
                },
              ),
            ),

            const SizedBox(width: 16),

            // Color Picker
            ..._colors.map(
              (color) => GestureDetector(
                onTap: () {
                  setState(() {
                    _selectedColor = color;
                    _isEraserMode = false;
                    _isHighlighterMode = false;
                  });
                },
                child: Container(
                  margin: const EdgeInsets.symmetric(horizontal: 6),
                  width: 28,
                  height: 28,
                  decoration: BoxDecoration(
                    color: color,
                    shape: BoxShape.circle,
                    border:
                        _selectedColor == color &&
                            !_isEraserMode &&
                            !_isHighlighterMode
                        ? Border.all(color: theme.colorScheme.primary, width: 3)
                        : Border.all(
                            color: theme.colorScheme.outlineVariant,
                            width: 1,
                          ),
                  ),
                ),
              ),
            ),

            // Palette Icon for custom color
            GestureDetector(
              onTap: () {
                showDialog(
                  context: context,
                  builder: (context) {
                    return AlertDialog(
                      title: const Text('Renk Seç'),
                      content: Wrap(
                        spacing: 12,
                        runSpacing: 12,
                        children: Colors.primaries.map((color) {
                          return GestureDetector(
                            onTap: () {
                              setState(() {
                                _selectedColor = color;
                                _isEraserMode = false;
                                _isHighlighterMode = false;
                              });
                              Navigator.pop(context);
                            },
                            child: Container(
                              width: 32,
                              height: 32,
                              decoration: BoxDecoration(
                                color: color,
                                shape: BoxShape.circle,
                              ),
                            ),
                          );
                        }).toList(),
                      ),
                    );
                  },
                );
              },
              child: Container(
                margin: const EdgeInsets.symmetric(horizontal: 6),
                width: 28,
                height: 28,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border:
                      !_colors.contains(_selectedColor) &&
                          !_isEraserMode &&
                          !_isHighlighterMode
                      ? Border.all(color: theme.colorScheme.primary, width: 3)
                      : Border.all(
                          color: theme.colorScheme.outlineVariant,
                          width: 1,
                        ),
                ),
                child: const Icon(Icons.palette, size: 16),
              ),
            ),

            const SizedBox(width: 16),

            // Bold Toggle
            if (_isTextMode || _activeEditingTextId != null)
              IconButton(
                icon: const Icon(Icons.format_bold),
                color:
                    _isTextBold ||
                        (activeNote.texts
                                .where((t) => t.id == _activeEditingTextId)
                                .firstOrNull
                                ?.isBold ??
                            false)
                    ? theme.colorScheme.primary
                    : theme.colorScheme.onSurfaceVariant,
                tooltip: 'Kalın Yazı',
                onPressed: () {
                  setState(() {
                    if (_activeEditingTextId != null) {
                      final text = activeNote.texts.firstWhere(
                        (t) => t.id == _activeEditingTextId,
                      );
                      text.isBold = !text.isBold;
                      activeNote.updatedAt = DateTime.now();
                      ref.read(notesProvider.notifier).updateNote(activeNote);
                    } else {
                      _isTextBold = !_isTextBold;
                    }
                  });
                },
              ),

            // Italic Toggle — Bold ile birebir aynı desen.
            if (_isTextMode || _activeEditingTextId != null)
              IconButton(
                icon: const Icon(Icons.format_italic),
                color:
                    _isTextItalic ||
                        (activeNote.texts
                                .where((t) => t.id == _activeEditingTextId)
                                .firstOrNull
                                ?.isItalic ??
                            false)
                    ? theme.colorScheme.primary
                    : theme.colorScheme.onSurfaceVariant,
                tooltip: 'İtalik Yazı',
                onPressed: () {
                  setState(() {
                    if (_activeEditingTextId != null) {
                      final text = activeNote.texts.firstWhere(
                        (t) => t.id == _activeEditingTextId,
                      );
                      text.isItalic = !text.isItalic;
                      activeNote.updatedAt = DateTime.now();
                      ref.read(notesProvider.notifier).updateNote(activeNote);
                    } else {
                      _isTextItalic = !_isTextItalic;
                    }
                  });
                },
              ),

            // Başlık ön ayarları (madde: Markdown tarzı başlık, tek tıkla).
            if (_isTextMode || _activeEditingTextId != null)
              Builder(
                builder: (btnContext) => IconButton(
                  icon: const Icon(Icons.title),
                  color: theme.colorScheme.onSurfaceVariant,
                  tooltip: 'Başlık',
                  onPressed: () => _showHeadingMenu(btnContext, activeNote),
                ),
              ),

            const SizedBox(width: 16),

            // Highlighter Toggle
            IconButton(
              icon: const Icon(Icons.border_color_rounded),
              color: (_isHighlighterMode || _isSecondBtnHighlighter)
                  ? Colors.yellowAccent
                  : Colors.yellow.withValues(alpha: 0.5),
              tooltip: 'Highlighter',
              onPressed: () {
                _commitAnyActiveEdit(activeNote);
                setState(() {
                  _isHighlighterMode = !_isHighlighterMode;
                  _isEraserMode = false;
                  _isTextMode = false;
                  _isChecklistMode = false;
                  _isPdfTextSelectMode = false;
                });
              },
            ),
          ],
        ),
      ),
    );
  }

  void _undo(model.InknoteModel activeNote) {
    ref.read(canvasHistoryProvider.notifier).undo();
  }

  void _redo(model.InknoteModel activeNote) {
    ref.read(canvasHistoryProvider.notifier).redo();
  }

  double _normalizePressure(PointerEvent event) {
    if (event.kind != PointerDeviceKind.stylus) return 1.0;

    double p = event.pressure;
    double pMax = event.pressureMax;

    // Windows donanımlarında bazen pressure 1024, 2048 gibi normalize edilmemiş gelebiliyor.
    if (pMax > 1.0) {
      p = p / pMax;
    } else if (p > 100) {
      // pMax hatalıysa ve p çok büyükse manuel normalize et
      p = p / 1024;
    }

    // Devasa daireleri önlemek için güvenli bir aralığa kelepçele (0.0 - 2.0)
    return p.clamp(0.0, 2.0);
  }

  bool _isBarrelEraserPressed(PointerEvent event) {
    // 1. Inverted Stylus (Kalemin arka fiziksel silgisi)
    if (event.kind == PointerDeviceKind.invertedStylus) return true;

    // 2. Buton Bitmask Kontrolleri (MPP, Wacom, S-Pen vb.)
    // kSecondaryButton: Genelde sağ tık / 1. yan tuş
    // kTertiaryButton: Orta tık / 2. yan tuş
    final bool isSecondary = (event.buttons & kSecondaryButton) != 0;
    final bool isTertiary = (event.buttons & kTertiaryButton) != 0;

    // 3. Güvenlik Ağı: Primary (1) haricindeki herhangi bir tuşa basılmışsa
    final bool hasOtherButtons = event.buttons > kPrimaryButton;

    return isSecondary || isTertiary || hasOtherButtons;
  }

  bool _isFingerLikePointer(PointerDeviceKind kind) {
    return kind == PointerDeviceKind.touch || kind == PointerDeviceKind.mouse;
  }

  bool _handleImagePointerDown(
    PointerEvent event,
    model.InknoteModel activeNote,
  ) {
    // Kırpma modu aktifken görsel sürükleme/seçimi engelle;
    // Dokunma olayları crop handle GestureDetector'larına geçsin.
    if (_cropImageId != null) return false;
    if (!_isFingerLikePointer(event.kind)) return false;
    if (activeNote.images.isEmpty) return false;

    final showPaste = ImageManipulationHelper.hasClipboardImage;
    final pos = event.localPosition;

    model.ImageData? hitImg;
    var hitTarget = ImageHitTarget.none;

    if (_selectedImageId != null) {
      final selected = activeNote.images
          .where((i) => i.id == _selectedImageId)
          .firstOrNull;
      if (selected != null) {
        hitTarget = ImageTransformHit.hitTest(
          selected,
          pos,
          selected: true,
          showPaste: showPaste,
        );
        if (hitTarget != ImageHitTarget.none) {
          hitImg = selected;
        }
      }
    }

    if (hitImg == null) {
      for (final img in activeNote.images.reversed) {
        final t = ImageTransformHit.hitTest(
          img,
          pos,
          selected: img.id == _selectedImageId,
          showPaste: showPaste,
        );
        if (t != ImageHitTarget.none) {
          hitImg = img;
          hitTarget = t;
          break;
        }
      }
    }

    if (hitImg == null) {
      if (_selectedImageId != null) {
        setState(() {
          _selectedImageId = null;
          _isManipulatingImage = false;
          _imageDragTarget = null;
          _imageDragId = null;
        });
        widget.onImageSelected?.call(null);
      }
      return false;
    }

    _isManipulatingImage = true;
    _selectedImageId = hitImg.id;
    setState(() {});
    widget.onImageSelected?.call(hitImg);

    if (ImageTransformHit.isMenu(hitTarget)) {
      _runImageMenuAction(
        ImageTransformHit.menuAction(hitTarget)!,
        hitImg,
        activeNote,
      );
      return true;
    }

    _imageDragTarget = hitTarget == ImageHitTarget.none
        ? ImageHitTarget.body
        : hitTarget;
    _imageDragId = hitImg.id;
    _imageDragLast = pos;
    _imageDragStartSnapshot = _snapshotImage(hitImg);
    return true;
  }

  ({double x, double y, double width, double height, double rotation})
  _snapshotImage(model.ImageData img) => (
    x: img.x,
    y: img.y,
    width: img.width,
    height: img.height,
    rotation: img.rotation,
  );

  void _applyImageSnapshot(
    model.InknoteModel activeNote,
    String id,
    ({double x, double y, double width, double height, double rotation}) snap,
  ) {
    if (!mounted) return;
    final img = activeNote.images.where((i) => i.id == id).firstOrNull;
    if (img == null) return;
    setState(() {
      img.x = snap.x;
      img.y = snap.y;
      img.width = snap.width;
      img.height = snap.height;
      img.rotation = snap.rotation;
      activeNote.updatedAt = DateTime.now();
    });
    ref.read(notesProvider.notifier).updateNote(activeNote);
  }

  bool _handleImagePointerMove(
    PointerEvent event,
    model.InknoteModel activeNote,
  ) {
    if (_imageDragTarget == null ||
        _imageDragId == null ||
        _imageDragLast == null) {
      return false;
    }
    if (!_isFingerLikePointer(event.kind)) return false;

    final img = activeNote.images
        .where((i) => i.id == _imageDragId)
        .firstOrNull;
    if (img == null) return true;

    ImageTransformHit.applyDrag(
      img,
      _imageDragTarget!,
      _imageDragLast!,
      event.localPosition,
    );
    _imageDragLast = event.localPosition;
    setState(() {});
    return true;
  }

  static const double _mathResizeHitSize = 32.0;
  static const double _mathDeleteSize = 28.0;
  static const double _mathMinWidth = 120.0;
  static const double _mathMinHeight = 60.0;

  ({double x, double y, double width, double height}) _snapshotMath(
    model.MathBlockData m,
  ) => (x: m.x, y: m.y, width: m.width, height: m.height);

  void _applyMathSnapshot(
    model.InknoteModel activeNote,
    String id,
    ({double x, double y, double width, double height}) snap,
  ) {
    if (!mounted) return;
    final m = activeNote.mathBlocks.where((b) => b.id == id).firstOrNull;
    if (m == null) return;
    setState(() {
      m.x = snap.x;
      m.y = snap.y;
      m.width = snap.width;
      m.height = snap.height;
      activeNote.updatedAt = DateTime.now();
    });
    ref.read(notesProvider.notifier).updateNote(activeNote);
  }

  bool _handleMathBlockPointerDown(
    PointerEvent event,
    model.InknoteModel activeNote,
  ) {
    if (_cropImageId != null) return false;
    if (!_isFingerLikePointer(event.kind)) return false;
    if (activeNote.mathBlocks.isEmpty) return false;

    final pos = event.localPosition;
    model.MathBlockData? hit;
    var resize = false;
    for (final m in activeNote.mathBlocks.reversed) {
      final rect = _measureMathBlockBounds(m);
      if (m.id == _selectedMathBlockId) {
        final deleteRect = Rect.fromCenter(
          center: rect.topRight,
          width: _mathDeleteSize,
          height: _mathDeleteSize,
        );
        if (deleteRect.contains(pos)) {
          _cancelMathLongPress();
          _confirmDeleteMathBlock(activeNote, m.id);
          return true;
        }
      }
      final handleRect = Rect.fromCenter(
        center: rect.bottomRight,
        width: _mathResizeHitSize,
        height: _mathResizeHitSize,
      );
      if (m.id == _selectedMathBlockId && handleRect.contains(pos)) {
        hit = m;
        resize = true;
        break;
      }
      if (rect.contains(pos)) {
        hit = m;
        break;
      }
    }

    if (hit == null) {
      if (_selectedMathBlockId != null) {
        setState(() => _selectedMathBlockId = null);
      }
      return false;
    }

    _isManipulatingMathBlock = true;
    setState(() {
      _selectedMathBlockId = hit!.id;
      _mathDragId = hit.id;
      _mathDragResize = resize;
      _mathDragLast = pos;
      _mathDragStartSnapshot = _snapshotMath(hit);
    });
    _mathDownPos = pos;
    _mathLongPressTimer?.cancel();
    if (!resize) {
      final targetId = hit.id;
      _mathLongPressTimer = Timer(const Duration(milliseconds: 600), () {
        _mathLongPressTimer = null;
        if (!mounted || _mathDragId != targetId) return;
        setState(() {
          _mathDragId = null;
          _mathDragLast = null;
          _mathDragStartSnapshot = null;
          _isManipulatingMathBlock = false;
        });
        _confirmDeleteMathBlock(activeNote, targetId);
      });
    }
    return true;
  }

  void _cancelMathLongPress() {
    _mathLongPressTimer?.cancel();
    _mathLongPressTimer = null;
    _mathDownPos = null;
  }

  bool _handleMathBlockPointerMove(
    PointerEvent event,
    model.InknoteModel activeNote,
  ) {
    final id = _mathDragId;
    final last = _mathDragLast;
    if (id == null || last == null) return false;
    if (!_isFingerLikePointer(event.kind)) return false;

    final m = activeNote.mathBlocks.where((b) => b.id == id).firstOrNull;
    if (m == null) return true;

    final delta = event.localPosition - last;
    final downPos = _mathDownPos;
    if (downPos != null && (event.localPosition - downPos).distance > 8) {
      _cancelMathLongPress();
    }
    setState(() {
      if (_mathDragResize) {
        m.width = math.max(_mathMinWidth, m.width + delta.dx);
        m.height = math.max(_mathMinHeight, m.height + delta.dy);
      } else {
        m.x = math.max(0.0, m.x + delta.dx);
        m.y = math.max(0.0, m.y + delta.dy);
      }
    });
    _mathDragLast = event.localPosition;
    return true;
  }

  bool _handleMathBlockPointerUp(
    PointerEvent event,
    model.InknoteModel activeNote,
  ) {
    _cancelMathLongPress();
    final id = _mathDragId;
    if (id == null) return false;
    final startSnap = _mathDragStartSnapshot;
    setState(() {
      _mathDragId = null;
      _mathDragLast = null;
      _mathDragStartSnapshot = null;
      _mathDragResize = false;
      _isManipulatingMathBlock = false;
    });
    ref.read(notesProvider.notifier).updateNote(activeNote);

    final m = activeNote.mathBlocks.where((b) => b.id == id).firstOrNull;
    if (m != null && startSnap != null) {
      final endSnap = _snapshotMath(m);
      if (endSnap != startSnap) {
        ref
            .read(canvasHistoryProvider.notifier)
            .push(
              UndoableAction(
                undo: () => _applyMathSnapshot(activeNote, id, startSnap),
                redo: () => _applyMathSnapshot(activeNote, id, endSnap),
              ),
            );
      }
    }
    return true;
  }

  bool _handleImagePointerUp(
    PointerEvent event,
    model.InknoteModel activeNote,
  ) {
    if (_imageDragTarget == null) return false;
    final id = _imageDragId;
    final startSnap = _imageDragStartSnapshot;
    _imageDragTarget = null;
    _imageDragId = null;
    _imageDragLast = null;
    _imageDragStartSnapshot = null;
    ref.read(notesProvider.notifier).updateNote(activeNote);

    if (id != null && startSnap != null) {
      final img = activeNote.images.where((i) => i.id == id).firstOrNull;
      if (img != null) {
        final endSnap = _snapshotImage(img);
        if (endSnap != startSnap) {
          ref
              .read(canvasHistoryProvider.notifier)
              .push(
                UndoableAction(
                  undo: () => _applyImageSnapshot(activeNote, id, startSnap),
                  redo: () => _applyImageSnapshot(activeNote, id, endSnap),
                ),
              );
        }
      }
    }
    return true;
  }

  // ------------------------------------------------------------------
  // Metin kutusu seçimi — kutular artık sabit konumlu/tam genişlikli (bkz.
  // _kTextBoxWidth), sürükleme veya yeniden boyutlandırma YOK. Tek etkileşim
  // bir dokunuştur: paylaşılan ham Listener'dan yönetilir, hit-testing
  // TextObjectHit'te.

  bool _handleTextObjectPointerDown(
    PointerEvent event,
    model.InknoteModel activeNote,
  ) {
    if (_cropImageId != null || _isManipulatingImage) return false;
    final kind = event.kind;
    final isStylus =
        kind == PointerDeviceKind.stylus ||
        kind == PointerDeviceKind.invertedStylus;
    // Images sadece touch/mouse'a izin verir (_isFingerLikePointer); metin
    // kutuları için S-Pen de kasıtlı olarak eklendi (madde 4/16) — bu, kalem
    // çizimiyle çakışmaz çünkü buradan `true` dönmesi zaten stroke fallback'e
    // (_onPointerDown) hiç ulaşılmasını engeller.
    if (!_isFingerLikePointer(kind) && !isStylus) return false;
    if (activeNote.texts.isEmpty) return false;

    final pos = event.localPosition;
    model.TextData? hitText;
    for (final t in activeNote.texts.reversed) {
      // Düzenlenmekte olan kutu ekran-uzayındaki gerçek TextField
      // tarafından zaten üstte render edilir ve dokunuşu ondan önce alır;
      // buraya hiç ulaşmaz. Yine de aynı frame'de tutarlılık için atla.
      if (t.id == _activeEditingTextId) continue;
      if (TextObjectHit.hitTest(_measureTextBounds(t), pos)) {
        hitText = t;
        break;
      }
    }

    if (hitText == null) {
      if (_selectedTextObjectId != null) {
        setState(() => _selectedTextObjectId = null);
      }
      return false;
    }
    final model.TextData resolvedText = hitText;

    if (_activeEditingTextId != null &&
        _activeEditingTextId != resolvedText.id) {
      _commitAnyActiveEdit(activeNote);
    }

    final wasPreSelected = resolvedText.id == _selectedTextObjectId;

    // İlk dokunuş sadece seçer (madde 5); nesne zaten seçiliyse bu bir
    // "tekrar dokunuş -> düzenle" olabilir — ayrım pointerUp'ta hareket
    // miktarına bakılarak yapılır (kutu kendisi hiçbir zaman taşınmaz).
    if (!wasPreSelected) {
      setState(() => _selectedTextObjectId = resolvedText.id);
    }
    _isManipulatingTextObject = true;
    _textPressActive = true;
    _textDragId = resolvedText.id;
    _textDragLast = pos;
    _textDragDownPos = pos;
    _textDragWasPreSelected = wasPreSelected;
    _textDragKind = kind;
    return true;
  }

  bool _handleTextObjectPointerMove(
    PointerEvent event,
    model.InknoteModel activeNote,
  ) {
    if (!_textPressActive || _textDragId == null || _textDragLast == null) {
      return false;
    }
    final kind = event.kind;
    final isStylus =
        kind == PointerDeviceKind.stylus ||
        kind == PointerDeviceKind.invertedStylus;
    if (!_isFingerLikePointer(kind) && !isStylus) return false;

    // Kutu sabit: hiçbir sürükleme uygulanmaz, sadece pointerUp'ta dokunuşu
    // bir kaydırmadan ayırt edebilmek için son konum takip edilir.
    _textDragLast = event.localPosition;
    return true;
  }

  bool _handleTextObjectPointerUp(
    PointerEvent event,
    model.InknoteModel activeNote,
  ) {
    if (!_textPressActive) return false;
    final id = _textDragId;
    final downPos = _textDragDownPos;
    final lastPos = _textDragLast;
    final wasPreSelected = _textDragWasPreSelected ?? false;
    final kind = _textDragKind;

    _isManipulatingTextObject = false;
    _textPressActive = false;
    _textDragId = null;
    _textDragLast = null;
    _textDragDownPos = null;
    _textDragWasPreSelected = null;
    _textDragKind = null;

    if (id == null) return true;
    final t = activeNote.texts.where((x) => x.id == id).firstOrNull;
    if (t == null) return true;

    const tapSlop = 6.0;
    final wasTap =
        downPos != null &&
        lastPos != null &&
        (lastPos - downPos).distance < tapSlop;

    // Parmak/kalem dokunuşu her zaman doğrudan düzenlemeye geçer (tek
    // dokunuş yeterli); mouse ise masaüstünde tek tıkla seçip Delete tuşuyla
    // silebilme akışını korumak için eski "önce seç, tekrar tıkla" desenini
    // sürdürür.
    final isTouchOrStylus =
        kind == PointerDeviceKind.touch ||
        kind == PointerDeviceKind.stylus ||
        kind == PointerDeviceKind.invertedStylus;

    if (wasTap && (isTouchOrStylus || wasPreSelected)) {
      // Dokunuşa/tıklamaya geç: imleç, parmağın/işaretçinin bırakıldığı
      // karaktere gider — artık her zaman metnin sonuna sabitlenmez.
      _commitAnyActiveEdit(activeNote);
      final caretOffset = _caretOffsetForTapOnText(t, downPos);
      setState(() {
        _selectedTextObjectId = null;
        _activeEditingTextId = t.id;
        _setTextEditorValue(t.text, caretOffset: caretOffset);
      });
      _focusTextNode();
    } else {
      setState(() {});
    }
    return true;
  }

  void _runImageMenuAction(
    String action,
    model.ImageData image,
    model.InknoteModel activeNote,
  ) {
    switch (action) {
      case 'copy':
        ImageManipulationHelper.copyImage(image);
        if (mounted) {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(const SnackBar(content: Text('Görsel kopyalandı')));
        }
        widget.onImageAction?.call(action, image);
        setState(() {});
        break;
      case 'cut':
        ImageManipulationHelper.copyImage(image);
        _removeImage(image, activeNote);
        widget.onImageAction?.call(action, image);
        break;
      case 'paste':
        final pasted = ImageManipulationHelper.pasteImage(
          Offset(image.x + 24, image.y + 24),
        );
        if (pasted != null) {
          _insertPastedImage(activeNote, pasted);
        }
        widget.onImageAction?.call(action, image);
        break;
      case 'delete':
        _removeImage(image, activeNote);
        widget.onImageAction?.call(action, image);
        break;
      case 'crop':
        // Dialog açmak yerine doğrudan tuval üzerinde kırpma moduna geç
        setState(() {
          _cropImageId = image.id;
          _inPlaceCropRect = Rect.fromLTWH(0, 0, image.width, image.height);
          _selectedImageId =
              null; // Seçim halkalarını gizle, crop overlay göster
          _isManipulatingImage = false;
        });
        // onImageAction ÇAĞRILMAZ; canvas_screen'de crop handler yok artık
        break;
    }
  }

  // ------------------------------------------------------------------
  // In-place kırpma
  // ── Listener tabanlı kırpma köşesi etkileşimi ─────────────────────────────
  //
  // Bu metodlar GestureDetector yerine raw Listener olaylarını kullanır.
  // Böylece üst katmandaki Drawing Layer veya InteractiveViewer ile
  // hiçbir gesture çakışması yaşanmaz.
  //
  // Koordinat sistemi: event.localPosition = canvas koordinatı (0-800 arası)
  // Resim-yerel koordinat: img.x/y ve rotasyon dönüşümüyle hesaplanır.

  static const List<Alignment> _kCropHandles = [
    Alignment.topLeft,
    Alignment.topCenter,
    Alignment.topRight,
    Alignment.centerLeft,
    Alignment.centerRight,
    Alignment.bottomLeft,
    Alignment.bottomCenter,
    Alignment.bottomRight,
  ];

  /// Kırpma köşesi isabet testi. Canvas koordinatı → resim-yerel koordinat.
  /// Döndürülen Alignment: hangi köşeye dokunuldu (null = hiçbiri).
  ///
  /// ÖNEMLİ: Eskiden "8 tutamacın en yakını, 50px yarıçap içinde" bir
  /// heuristik kullanılıyordu. Bu, paylaşılan geniş bir yarıçap içinde birden
  /// fazla tutamacın yarışması anlamına geliyordu — özellikle dar/kısa kırpma
  /// dikdörtgenlerinde (örn. minCrop=40'a yakın) komşu tutamaçların menzilleri
  /// çakışıyor ve dokunulan tutamaç yerine YAKINDAKİ başka bir tutamaç
  /// seçilebiliyordu (sağ kenar tutamacının güvenilmez çalışmasının kök
  /// nedeni buydu). Bunun yerine, `ImageTransformHit.hitTest` (resim seçili
  /// moddaki resize tutamaçları) ile AYNI desen kullanılır: her tutamaç
  /// KENDİ sabit pozisyonunda, küçük ve çakışmayan bir kare hedefte, sırayla
  /// test edilir — ilk eşleşen kazanır, komşu tutamaçlarla yarış yok.
  Alignment? _cropHitTest(model.ImageData img, Offset canvasPos) {
    if (_inPlaceCropRect == null) return null;
    final local = ImageTransformHit.toLocal(img, canvasPos);
    final rect = _inPlaceCropRect!;
    const halfHit =
        18.0; // minCrop=40 sınırında bile komşu tutamaçlarla çakışmaz.

    for (final align in _kCropHandles) {
      final hx = rect.left + (align.x + 1) / 2 * rect.width;
      final hy = rect.top + (align.y + 1) / 2 * rect.height;
      if ((local.dx - hx).abs() <= halfHit &&
          (local.dy - hy).abs() <= halfHit) {
        return align;
      }
    }
    return null;
  }

  /// Pointer aşağı: hangi köşeye basıldığını belirle, sürüklemeye hazırla.
  void _handleCropPointerDown(
    PointerEvent event,
    model.InknoteModel activeNote,
  ) {
    if (_cropImageId == null || _inPlaceCropRect == null) return;
    final img = activeNote.images
        .where((i) => i.id == _cropImageId)
        .firstOrNull;
    if (img == null) return;

    final hit = _cropHitTest(img, event.localPosition);
    if (hit != null) {
      // setState gerekmez; onPointerMove'da gerçek güncelleme olacak
      _activeCropHandle = hit;
      _cropDragLastCanvas = event.localPosition;
    }
    // Handle bulunamasada return void: çizimi zaten engelliyoruz (caller'da return)
  }

  /// Pointer hareketi: aktif köşeyi sürükle, crop rect'i güncelle.
  void _handleCropPointerMove(
    PointerEvent event,
    model.InknoteModel activeNote,
  ) {
    if (_activeCropHandle == null || _cropDragLastCanvas == null) return;
    if (_cropImageId == null || _inPlaceCropRect == null) return;

    final img = activeNote.images
        .where((i) => i.id == _cropImageId)
        .firstOrNull;
    if (img == null) return;

    final prev = _cropDragLastCanvas!;
    final curr = event.localPosition;
    final dx = curr.dx - prev.dx;
    final dy = curr.dy - prev.dy;

    // Canvas delta'yı resim-yerel delta'ya çevir (ters rotasyon uygula)
    final c = math.cos(-img.rotation);
    final sn = math.sin(-img.rotation);
    final localDx = dx * c - dy * sn;
    final localDy = dx * sn + dy * c;

    _cropDragLastCanvas = curr;

    final align = _activeCropHandle!;
    var l = _inPlaceCropRect!.left;
    var t = _inPlaceCropRect!.top;
    var r = _inPlaceCropRect!.right;
    var b = _inPlaceCropRect!.bottom;

    // Sadece ilgili kenarı taşı
    if (align.x < 0) l += localDx;
    if (align.x > 0) r += localDx;
    if (align.y < 0) t += localDy;
    if (align.y > 0) b += localDy;

    // Sınır koruması
    const minCrop = 40.0;
    l = l.clamp(0.0, img.width - minCrop);
    t = t.clamp(0.0, img.height - minCrop);
    r = r.clamp(l + minCrop, img.width.toDouble());
    b = b.clamp(t + minCrop, img.height.toDouble());

    // Anlık güncelleme → setState ile gerçek zamanlı render
    setState(() {
      _inPlaceCropRect = Rect.fromLTRB(l, t, r, b);
    });
  }

  /// Pointer yukarı: sürüklemeyi bitir.
  void _handleCropPointerUp(PointerEvent event) {
    if (_activeCropHandle != null || _cropDragLastCanvas != null) {
      _activeCropHandle = null;
      _cropDragLastCanvas = null;
      // setState gerekmez; görsel zaten doğru durumda
    }
  }

  // ------------------------------------------------------------------

  Widget _buildInPlaceCropOverlay(model.InknoteModel activeNote) {
    final img = activeNote.images
        .where((i) => i.id == _cropImageId)
        .firstOrNull;
    if (img == null || _inPlaceCropRect == null) return const SizedBox.shrink();

    return Positioned(
      left: img.x,
      top: img.y,
      // IgnorePointer: overlay sadece görsel. Tüm etkileşim Listener üzerinden.
      // GestureDetector çakışmasını tamamen önler.
      child: IgnorePointer(
        child: Transform.rotate(
          angle: img.rotation,
          alignment: Alignment.center,
          child: InPlaceCropOverlay(
            imageSize: Size(img.width, img.height),
            cropRect: _inPlaceCropRect!,
            onCropChanged: (_) {}, // no-op: parent Listener üzerinden günceller
          ),
        ),
      ),
    );
  }

  Future<void> _confirmInPlaceCrop(model.InknoteModel activeNote) async {
    final img = activeNote.images
        .where((i) => i.id == _cropImageId)
        .firstOrNull;
    if (img == null || _inPlaceCropRect == null) {
      _cancelInPlaceCrop();
      return;
    }

    final cropRect = _inPlaceCropRect!;
    final imageId = img.id;
    final beforePath = img.path;
    final beforeX = img.x;
    final beforeY = img.y;
    final beforeWidth = img.width;
    final beforeHeight = img.height;
    setState(() {
      _cropImageId = null;
      _inPlaceCropRect = null;
      _activeCropHandle = null;
      _cropDragLastCanvas = null;
    });

    try {
      final newPath = await ImageManipulationHelper.cropImageFile(
        img.path,
        cropRect,
        Size(img.width, img.height),
      );
      // Kırpma sonrası resmin tuval konumunu güncelle (sol/üst kenardan kırpıldıysa kayma)
      img.x +=
          cropRect.left * math.cos(img.rotation) -
          cropRect.top * math.sin(img.rotation);
      img.y +=
          cropRect.left * math.sin(img.rotation) +
          cropRect.top * math.cos(img.rotation);
      img.path = newPath;
      img.width = cropRect.width;
      img.height = cropRect.height;
      setState(() {});
      ref.read(notesProvider.notifier).updateNote(activeNote);

      // Eski dosya kırpma sonrası da diskte kalır (cropImageFile her zaman
      // yeni bir dosya yazar), bu yüzden undo sadece path/konum/boyutu geri
      // almak yeterli — kayıp veri riski yok.
      final afterPath = img.path;
      final afterX = img.x;
      final afterY = img.y;
      final afterWidth = img.width;
      final afterHeight = img.height;
      ref
          .read(canvasHistoryProvider.notifier)
          .push(
            UndoableAction(
              undo: () => _applyImageCrop(
                activeNote,
                imageId,
                beforePath,
                beforeX,
                beforeY,
                beforeWidth,
                beforeHeight,
              ),
              redo: () => _applyImageCrop(
                activeNote,
                imageId,
                afterPath,
                afterX,
                afterY,
                afterWidth,
                afterHeight,
              ),
            ),
          );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Kırpma hatası: $e')));
      }
    }
  }

  void _cancelInPlaceCrop() {
    setState(() {
      _cropImageId = null;
      _inPlaceCropRect = null;
      _activeCropHandle = null;
      _cropDragLastCanvas = null;
    });
  }

  /// Verilen canvas koordinatına clipboard'daki görseli yapıştırır.
  void _pasteAtCanvasPos(Offset canvasPos, model.InknoteModel activeNote) {
    final pasted = ImageManipulationHelper.pasteImage(canvasPos);
    if (pasted == null) return;
    _insertPastedImage(activeNote, pasted);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Görsel yapıştırıldı'),
          duration: Duration(seconds: 1),
        ),
      );
    }
  }

  /// Toolbar paste butonu için: clipboard'dan yapıştır (yukarı sağ bölgeye)
  void _pasteFromClipboard(model.InknoteModel activeNote) {
    final m = _transformationController.value;
    final scale = m.entry(0, 0).clamp(0.1, 20.0);
    final tx = m.entry(0, 3);
    final ty = m.entry(1, 3);
    final cx = (-tx + 200) / scale; // Soldan biraz içeride
    final cy = (-ty + 200) / scale; // Üstten biraz içeride
    _pasteAtCanvasPos(Offset(cx, cy), activeNote);
  }

  void _removeImage(model.ImageData image, model.InknoteModel activeNote) {
    _deleteImageById(activeNote, image);
    ref
        .read(canvasHistoryProvider.notifier)
        .push(
          UndoableAction(
            undo: () => _addImage(activeNote, image),
            redo: () => _deleteImageById(activeNote, image),
          ),
        );
  }

  /// Yapıştırılan yeni bir görseli nota ekler, seçili hâle getirir ve
  /// undo/redo'ya kaydeder. `_pasteAtCanvasPos` ve menüdeki "Yapıştır"
  /// aksiyonu aynı yolu paylaşır.
  void _insertPastedImage(
    model.InknoteModel activeNote,
    model.ImageData pasted,
  ) {
    setState(() {
      activeNote.images.add(pasted);
      _selectedImageId = pasted.id;
      _isManipulatingImage = true;
      activeNote.updatedAt = DateTime.now();
    });
    ref.read(notesProvider.notifier).updateNote(activeNote);
    widget.onImageSelected?.call(pasted);
    ref
        .read(canvasHistoryProvider.notifier)
        .push(
          UndoableAction(
            undo: () => _deleteImageById(activeNote, pasted),
            redo: () => _addImage(activeNote, pasted),
          ),
        );
  }

  void _addImage(model.InknoteModel activeNote, model.ImageData image) {
    if (!mounted) return;
    setState(() {
      if (!activeNote.images.any((i) => i.id == image.id)) {
        activeNote.images.add(image);
      }
      activeNote.updatedAt = DateTime.now();
    });
    ref.read(notesProvider.notifier).updateNote(activeNote);
  }

  void _applyImageCrop(
    model.InknoteModel activeNote,
    String imageId,
    String path,
    double x,
    double y,
    double width,
    double height,
  ) {
    if (!mounted) return;
    final img = activeNote.images.where((i) => i.id == imageId).firstOrNull;
    if (img == null) return;
    setState(() {
      img.path = path;
      img.x = x;
      img.y = y;
      img.width = width;
      img.height = height;
      activeNote.updatedAt = DateTime.now();
    });
    ref.read(notesProvider.notifier).updateNote(activeNote);
  }

  void _deleteImageById(model.InknoteModel activeNote, model.ImageData image) {
    if (!mounted) return;
    setState(() {
      activeNote.images.removeWhere((i) => i.id == image.id);
      if (_selectedImageId == image.id) {
        _selectedImageId = null;
        _isManipulatingImage = false;
      }
      activeNote.updatedAt = DateTime.now();
    });
    ref.read(notesProvider.notifier).updateNote(activeNote);
    widget.onImageSelected?.call(null);
  }

  void _onPointerDown(PointerEvent event, model.InknoteModel activeNote) {
    if (_multiTouchGesture) return;
    if (!_shouldDraw(event)) return;

    // Barrel button detection: combine native Windows channel + Dart-side fallback
    final bool dartBarrel = _isBarrelEraserPressed(event);
    final bool effectiveEraser =
        _isEraserMode || _isBarrelEraserActive || dartBarrel;
    final bool effectiveHighlighter =
        _isHighlighterMode || _isSecondBtnHighlighter;

    final RenderBox? renderBox =
        _canvasKey.currentContext?.findRenderObject() as RenderBox?;
    if (renderBox == null) return;
    final offset = renderBox.globalToLocal(event.position);
    final pressure = _normalizePressure(event);
    final clampedX = offset.dx;
    final clampedY = offset.dy;

    // Determine color and size based on active mode
    final int strokeColor;
    final double strokeSize;
    if (effectiveEraser) {
      strokeColor = _selectedColor.toARGB32();
      strokeSize = _eraserSize;
    } else if (effectiveHighlighter) {
      strokeColor = _highlighterColor.toARGB32();
      strokeSize = _highlighterSize;
    } else {
      strokeColor = _selectedColor.toARGB32();
      strokeSize = _strokeSize;
    }

    setState(() {
      _isDrawing = true;
      _debugPenState =
          "Down: eraser=$effectiveEraser, hl=$effectiveHighlighter";

      String finalStrokeColor = '#000000';
      if (effectiveEraser) {
        finalStrokeColor = '#00000000';
      } else if (effectiveHighlighter) {
        finalStrokeColor = '#66FFF200';
      } else {
        finalStrokeColor = '#${strokeColor.toRadixString(16).padLeft(8, '0')}';
      }

      _currentStroke = model.Stroke(
        points: [model.Point(clampedX, clampedY)],
        pressure: [pressure],
        color: finalStrokeColor,
        strokeWidth: strokeSize,
      );
    });
  }

  void _onPointerMove(PointerEvent event, model.InknoteModel activeNote) {
    if (_multiTouchGesture || _currentStroke == null) return;

    final RenderBox? renderBox =
        _canvasKey.currentContext?.findRenderObject() as RenderBox?;
    if (renderBox == null) return;
    final offset = renderBox.globalToLocal(event.position);
    final pressure = _normalizePressure(event);
    final clampedX = offset.dx;
    final clampedY = offset.dy;

    // S Pen/mouse donanımları aynı fiziksel hareket için çok fazla pointer event
    // üretebilir. Piksel altı tekrarları stroke'a eklemeyerek point sayısını düşür.
    final last = _currentStroke!.points.last;
    final dx = clampedX - last.x;
    final dy = clampedY - last.y;
    if ((dx * dx + dy * dy) < 0.75) return;

    _currentStroke!.points.add(model.Point(clampedX, clampedY));
    _currentStroke!.pressure.add(pressure);
    _strokeRepaintTick.value++;
  }

  void _onPointerUp(PointerEvent event, model.InknoteModel activeNote) {
    if (_currentStroke == null) {
      if (_isBarrelEraserActive) {
        setState(() {
          _isBarrelEraserActive = false;
          _isDrawing = false;
        });
      } else {
        setState(() => _isDrawing = false);
      }
      return;
    }

    final completedStroke = _currentStroke!;
    _tryAutoRecognizeShape(completedStroke);
    setState(() {
      activeNote.strokes.add(completedStroke);
      activeNote.updatedAt = DateTime.now();
      _currentStroke = null;
      _isBarrelEraserActive = false; // Reset barrel flag
      _isDrawing = false;
    });

    _addStrokeToDrawingCache(completedStroke);
    _strokeRepaintTick.value++;
    ref.read(notesProvider.notifier).updateNote(activeNote);

    // Silgi de (transparan renkli) normal bir Stroke olarak eklendiğinden
    // bu tek action, çizim VE silme için ortak undo/redo yolu sağlar.
    ref
        .read(canvasHistoryProvider.notifier)
        .push(
          UndoableAction(
            undo: () => _removeLastStroke(activeNote, completedStroke),
            redo: () => _restoreStroke(activeNote, completedStroke),
          ),
        );
  }

  /// Otomatik şekil algılama (madde 3): kalemle her çizimde, strok daha
  /// `activeNote.strokes`'a eklenmeden/çizim önbelleğine/undo yığınına
  /// girmeden HEMEN ÖNCE [stroke]'u yerinde (in place) kontrol eder — bir
  /// daire/kare/üçgen/yıldıza yeterince benziyorsa noktalarını o şeklin temiz
  /// vektör karşılığıyla DEĞİŞTİRİR; benzemiyorsa stroke dokunulmadan kalır.
  /// Bu sayede geri kalan tüm boru hattı (undo/redo, çizim önbelleği,
  /// serileştirme) hiç değişmeden tek bir Stroke'u işlemeye devam eder — ve
  /// istenmeyen bir düzeltme, her zamanki gibi tek bir Geri Al ile iptal
  /// edilebilir. Silgi ve fosforlu kalem strokları (bkz. sabit renk kodları,
  /// _onPointerDown) hariç tutulur — yalnızca gerçek kalem/el yazısı
  /// çizimleri denenir.
  void _tryAutoRecognizeShape(model.Stroke stroke) {
    if (stroke.color == '#00000000' || stroke.color == '#66FFF200') return;
    final recognized = shape_recognition.recognizeShape([
      for (final p in stroke.points) ui.Offset(p.x, p.y),
    ]);
    if (recognized == null) return;

    final avgPressure = stroke.pressure.isEmpty
        ? 0.5
        : stroke.pressure.reduce((a, b) => a + b) / stroke.pressure.length;
    stroke.points
      ..clear()
      ..addAll(recognized.points.map((o) => model.Point(o.dx, o.dy)));
    stroke.pressure
      ..clear()
      ..addAll(List.filled(stroke.points.length, avgPressure));
  }

  void _removeLastStroke(model.InknoteModel activeNote, model.Stroke stroke) {
    if (!mounted) return;
    setState(() {
      activeNote.strokes.remove(stroke);
      activeNote.updatedAt = DateTime.now();
    });
    _removeStrokeFromDrawingCache(stroke);
    _strokeRepaintTick.value++;
    ref.read(notesProvider.notifier).updateNote(activeNote);
  }

  void _restoreStroke(model.InknoteModel activeNote, model.Stroke stroke) {
    if (!mounted) return;
    setState(() {
      activeNote.strokes.add(stroke);
      activeNote.updatedAt = DateTime.now();
    });
    _addStrokeToDrawingCache(stroke);
    _strokeRepaintTick.value++;
    ref.read(notesProvider.notifier).updateNote(activeNote);
  }

  // Flick hızı arttıkça sürtünme katsayısını (ve dolayısıyla InteractiveViewer'ın
  // atalet simülasyonundaki kayma mesafesini) üstel bir eğriyle artırır: yavaş
  // parmak hareketlerinde hassas/kısa bir kayma, hızlı flick'lerde ise orantısız
  // şekilde uzun ve akıcı bir kayma elde edilir.
  double _computeWindowsTouchFriction(double speedPxPerSecond) {
    final double t = (speedPxPerSecond / _kWindowsTouchRefVelocity).clamp(
      0.0,
      1.0,
    );
    final double eased = math.pow(t, 1.6).toDouble();
    return _kWindowsTouchMinFriction +
        (_kWindowsTouchMaxFriction - _kWindowsTouchMinFriction) * eased;
  }

  // Windows'ta tek parmak dokunmatik kaydırma sırasında parmağın anlık hızını
  // izler; InteractiveViewer'a geçirilecek sürtünme katsayısını buna göre
  // günceller. Sadece _isWindowsTouchPan true olduğunda (bkz. onPointerDown/
  // onPointerUp) çağrılır, bu nedenle fare tekerleği ve kalem çizimi hiç
  // etkilenmez.
  void _trackWindowsTouchVelocity(PointerEvent event) {
    final tracker = _winTouchVelocityTracker;
    if (tracker == null) return;
    tracker.addPosition(event.timeStamp, event.position);
    final estimate = tracker.getVelocityEstimate();
    if (estimate == null) return;
    final double newFriction = _computeWindowsTouchFriction(
      estimate.pixelsPerSecond.distance,
    );
    if ((newFriction - _winTouchFriction).abs() > 0.0005) {
      setState(() {
        _winTouchFriction = newFriction;
      });
    }
  }

  bool _shouldDraw(PointerEvent event) {
    // Stylus kalemler her zaman çizebilir
    if (event.kind == PointerDeviceKind.stylus) return true;
    if (event.kind == PointerDeviceKind.invertedStylus) return true;

    final isTouchEnabled = ref.read(settingsProvider).isTouchDrawingEnabled;
    // Parmak dokunuşu - sadece toggle açıksa
    if (event.kind == PointerDeviceKind.touch && isTouchEnabled) return true;

    // Mouse eventleri - iki durum var:
    if (event.kind == PointerDeviceKind.mouse) {
      // a) Normal sol tık (Primary button = 1): sadece toggle açıksa izin ver
      if (isTouchEnabled) return true;

      // b) MPP kalem yan tuşu: Windows, Lenovo/Asus kalem tuşlarını
      //    mouse sağ tık (buttons=2) veya orta tık (buttons=4) olarak çevirir.
      //    Bu durumda toggle kapalı olsa bile çizime (silgi olarak) izin ver.
      if (event.buttons > kPrimaryButton) return true;
    }

    return false;
  }
}

class CachedDrawingPainter extends CustomPainter {
  final Map<int, ui.Picture> pagePictures;
  final int pageCount;
  final List<model.Stroke> strokes;
  final model.Stroke? currentStroke;
  final Color backgroundColor;
  final bool hasPdf;
  final TransformationController transformationController;
  final Size viewportSize;

  CachedDrawingPainter({
    required this.pagePictures,
    required this.pageCount,
    required this.strokes,
    required this.currentStroke,
    required this.backgroundColor,
    required this.hasPdf,
    required this.transformationController,
    required this.viewportSize,
    super.repaint,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final visible = _calculateVisiblePages(size);
    final bool currentIsEraser = currentStroke?.color == '#00000000';

    if (!currentIsEraser) {
      for (int page = visible.$1; page <= visible.$2; page++) {
        _drawPagePicture(canvas, pagePictures[page], page);
      }

      if (currentStroke != null) {
        _drawStrokeOnCanvas(canvas, currentStroke!, backgroundColor, hasPdf);
      }
      return;
    }

    // Silgi yalnızca dokunulan sayfa(lar) için offscreen layer açar. Önceki
    // sürümde bütün çok-sayfalı canvas için saveLayer açıldığı için büyük
    // PDF'lerde GPU/RAM maliyeti çok yükseliyordu. saveLayer'a verilen bounds
    // sadece bir performans ipucu değildir: Impeller'da offscreen buffer'ı o
    // boyutta ayırır, dolayısıyla bounds'u imleç etrafında küçük tutmak
    // sayfanın geri kalanının o karede hiç çizilmemesine (anlık kaybolmasına)
    // yol açıyordu. Bounds'u dokunulan sayfanın TAMAMI olacak şekilde
    // kullanmak bu kaybı engeller; performans kazancı yine de korunur çünkü
    // sadece silginin dokunduğu sayfa(lar) layer kullanır, diğerleri direkt
    // çizilir.
    final eraserBounds = _strokeBounds(currentStroke!, size);
    final int eraserFirstPage = math.max(
      0,
      (eraserBounds.top / 1131.0).floor(),
    );
    final int eraserLastPage = math.min(
      pageCount - 1,
      (eraserBounds.bottom / 1131.0).floor(),
    );

    for (int page = visible.$1; page <= visible.$2; page++) {
      final picture = pagePictures[page];
      if (picture == null) continue;

      if (page < eraserFirstPage || page > eraserLastPage) {
        _drawPagePicture(canvas, picture, page);
        continue;
      }

      final pageRect = Rect.fromLTWH(0, page * 1131.0, size.width, 1131.0);

      canvas.saveLayer(pageRect, Paint());
      _drawPagePicture(canvas, picture, page);
      _drawStrokeOnCanvas(canvas, currentStroke!, backgroundColor, hasPdf);
      canvas.restore();
    }
  }

  void _drawPagePicture(Canvas canvas, ui.Picture? picture, int page) {
    if (picture == null) return;
    canvas.save();
    canvas.translate(0, page * 1131.0);
    canvas.drawPicture(picture);
    canvas.restore();
  }

  Rect _strokeBounds(model.Stroke stroke, Size size) {
    if (stroke.points.isEmpty) return Rect.zero;
    double minX = stroke.points.first.x;
    double maxX = stroke.points.first.x;
    double minY = stroke.points.first.y;
    double maxY = stroke.points.first.y;
    for (final point in stroke.points.skip(1)) {
      minX = math.min(minX, point.x);
      maxX = math.max(maxX, point.x);
      minY = math.min(minY, point.y);
      maxY = math.max(maxY, point.y);
    }
    final double pad = math.max(4.0, stroke.strokeWidth * 2.0);
    return Rect.fromLTRB(
      math.max(0.0, minX - pad),
      math.max(0.0, minY - pad),
      math.min(size.width, maxX + pad),
      math.min(size.height, maxY + pad),
    );
  }

  (int, int) _calculateVisiblePages(Size size) {
    if (pageCount <= 0) return (0, -1);

    final matrix = transformationController.value;
    final double scale = matrix.entry(0, 0).abs() > 0
        ? matrix.entry(0, 0).abs()
        : 1.0;
    final double tx = matrix.entry(0, 3);
    final double ty = matrix.entry(1, 3);
    final double viewportTop = (-ty / scale).clamp(0.0, double.infinity);
    final double viewportBottom = ((-ty + viewportSize.height) / scale).clamp(
      viewportTop,
      double.infinity,
    );

    int first = (viewportTop / 1131.0).floor();
    int last = ((viewportBottom - 0.001) / 1131.0).floor();
    first = math.max(0, math.min(pageCount - 1, first));
    last = math.max(first, math.min(pageCount - 1, last));

    // Bir sayfalık prefetch: scrolling sırasında bir sonraki sayfa zaten
    // picture cache'te hazır olabilir.
    first = math.max(0, first - 1);
    last = math.min(pageCount - 1, last + 1);
    return (first, last);
  }

  @override
  bool shouldRepaint(covariant CachedDrawingPainter oldDelegate) {
    return !identical(oldDelegate.pagePictures, pagePictures) ||
        !identical(oldDelegate.strokes, strokes) ||
        !identical(oldDelegate.currentStroke, currentStroke) ||
        oldDelegate.pageCount != pageCount ||
        oldDelegate.backgroundColor != backgroundColor ||
        oldDelegate.hasPdf != hasPdf ||
        oldDelegate.viewportSize != viewportSize;
  }
}

void _drawStrokeOnCanvas(
  Canvas canvas,
  model.Stroke strokeData,
  Color backgroundColor,
  bool hasPdf,
) {
  if (strokeData.points.isEmpty) return;

  final points = <PointVector>[
    for (int i = 0; i < strokeData.points.length; i++)
      PointVector(
        strokeData.points[i].x,
        strokeData.points[i].y,
        i < strokeData.pressure.length ? strokeData.pressure[i] : 1.0,
      ),
  ];

  final stroke = getStroke(
    points,
    options: StrokeOptions(
      size: strokeData.strokeWidth,
      thinning: 0.7,
      smoothing: 0.5,
      streamline: 0.5,
      simulatePressure: false,
    ),
  );
  if (stroke.isEmpty) return;

  final path = Path()..moveTo(stroke.first.dx, stroke.first.dy);
  for (int i = 1; i < stroke.length - 1; ++i) {
    final p0 = stroke[i];
    final p1 = stroke[i + 1];
    path.quadraticBezierTo(
      p0.dx,
      p0.dy,
      (p0.dx + p1.dx) / 2,
      (p0.dy + p1.dy) / 2,
    );
  }

  Color finalColor = Colors.black;
  if (strokeData.color.startsWith('#')) {
    finalColor = Color(int.parse(strokeData.color.substring(1), radix: 16));
  }

  if (!hasPdf &&
      backgroundColor == Colors.black &&
      finalColor == Colors.black) {
    finalColor = Colors.white;
  }

  final paint = Paint()
    ..color = finalColor
    ..style = PaintingStyle.fill;
  if (strokeData.color == '#00000000') {
    paint.blendMode = BlendMode.clear;
  }

  canvas.drawPath(path, paint);
}

class StrokePainter extends CustomPainter {
  final List<model.Stroke> strokes;
  final List<model.TextData>? texts;
  final model.Stroke? currentStroke;
  final Color backgroundColor;
  final bool hasPdf;

  /// Küçük resim (thumbnail) modunda metnin görünür boyutu için çarpan.
  /// Canvas: 1.0 (model değeri kullanılır). Thumbnail: 3.0 (canvas ile eşleşir).
  final double textScale;

  StrokePainter({
    required this.strokes,
    this.texts,
    this.currentStroke,
    this.backgroundColor = Colors.white,
    this.hasPdf = false,
    this.textScale = 1.0,
  });

  @override
  void paint(Canvas canvas, Size size) {
    // We must use a saveLayer if we have erasers, so they erase only drawings and not the background grid.
    canvas.saveLayer(Rect.fromLTWH(0, 0, size.width, size.height), Paint());

    for (final stroke in strokes) {
      _paintStroke(canvas, stroke);
    }

    if (currentStroke != null) {
      _paintStroke(canvas, currentStroke!);
    }

    if (texts != null) {
      for (final textData in texts!) {
        _paintText(canvas, textData);
      }
    }

    canvas.restore();
  }

  void _paintText(Canvas canvas, model.TextData textData) {
    if (textData.text.trim().isEmpty) return;

    Color finalColor = Color(textData.colorValue);
    if (!hasPdf &&
        backgroundColor == Colors.black &&
        finalColor == Colors.black) {
      finalColor = Colors.white;
    }

    final textSpan = TextSpan(
      text: textData.text,
      style: TextStyle(
        fontFamily: kNoteFontFamily,
        fontWeight: textData.isBold ? FontWeight.bold : FontWeight.normal,
        fontStyle: textData.isItalic ? FontStyle.italic : FontStyle.normal,
        // textScale=1.0 → canvas render (model boyutu).
        // textScale=3.0 → thumbnail render (canvas ile eşdeğer görsel boyut).
        fontSize: textData.fontSize * textScale,
        color: finalColor,
      ),
    );

    final textPainter = TextPainter(
      text: textSpan,
      textDirection: TextDirection.ltr,
    );

    // maxWidth: metin kutuları artık sabit [_kTextBoxWidth] genişliğinde —
    // kullanıcı tarafından yeniden boyutlandırılamaz. (textScale sadece
    // fontSize'a uygulanır, konum/genişlik model uzayında kalır — bkz. yukarı.)
    textPainter.layout(maxWidth: _kTextBoxWidth);
    textPainter.paint(canvas, Offset(_kPageContentLeft, textData.y));
  }

  void _paintStroke(Canvas canvas, model.Stroke strokeData) {
    if (strokeData.points.isEmpty) return;

    // Use actual pressure data stored per point
    final points = <PointVector>[];
    for (int i = 0; i < strokeData.points.length; i++) {
      points.add(
        PointVector(
          strokeData.points[i].x,
          strokeData.points[i].y,
          i < strokeData.pressure.length ? strokeData.pressure[i] : 1.0,
        ),
      );
    }

    final stroke = getStroke(
      points,
      options: StrokeOptions(
        size: strokeData.strokeWidth,
        thinning: 0.7,
        smoothing: 0.5,
        streamline: 0.5,
        simulatePressure:
            false, // Turn off simulation, rely on actual pressure from stylus
      ),
    );

    final path = Path();
    if (stroke.isEmpty) return;

    path.moveTo(stroke.first.dx, stroke.first.dy);
    for (int i = 1; i < stroke.length - 1; ++i) {
      final p0 = stroke[i];
      final p1 = stroke[i + 1];
      path.quadraticBezierTo(
        p0.dx,
        p0.dy,
        (p0.dx + p1.dx) / 2,
        (p0.dy + p1.dy) / 2,
      );
    }

    Color finalColor = Colors.black;
    if (strokeData.color.startsWith('#')) {
      final hex = strokeData.color.substring(1);
      finalColor = Color(int.parse(hex, radix: 16));
    }

    // Smart Color: if background is AMOLED Black and stroke is Black, render as white
    if (!hasPdf &&
        backgroundColor == Colors.black &&
        finalColor == Colors.black) {
      finalColor = Colors.white;
    }

    final paint = Paint()
      ..color = finalColor
      ..style = PaintingStyle.fill;

    if (strokeData.color == '#00000000') {
      paint.blendMode = BlendMode.clear;
    }

    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => true;
}

// Background Grid Painter
class GridPainter extends CustomPainter {
  final Color gridColor;

  GridPainter({
    this.gridColor = const Color(0x262196F3),
  }); // Default Colors.blue.withOpacity(0.15)

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = gridColor
      ..strokeWidth = 1.0;

    const double gridSize = 30.0;

    // Draw horizontal lines
    for (double i = 0; i < size.height; i += gridSize) {
      canvas.drawLine(Offset(0, i), Offset(size.width, i), paint);
    }

    // Draw vertical lines
    for (double i = 0; i < size.width; i += gridSize) {
      canvas.drawLine(Offset(i, 0), Offset(i, size.height), paint);
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// "Matematik" araç çubuğu düğmesinin döndürdüğü sonuç: kullanıcının
/// diyalogda "Ekle"ye bastığı anda tanınan LaTeX ve (varsa) hesaplanan
/// sonuç metni.
class _MathDialogResult {
  final String latex;
  final String? result;
  const _MathDialogResult({required this.latex, this.result});
}

/// El yazısıyla matematik ifadesi girilen, MyScript iink'e (henüz
/// yapılandırılmamışsa açık bir hatayla) tanıtan ve sonucu canlı önizleyen
/// diyalog. Kanvasın zoom/pan durumundan bağımsız, sabit boyutlu bir pencere
/// olarak gösterilir — ana kanvasın karmaşık dönüşüm matematiğine
/// bağlanmadan basit ve güvenilir bir giriş yüzeyi sağlar.
class _MathInkPadDialog extends StatefulWidget {
  final MathRecognitionService recognizer;
  const _MathInkPadDialog({required this.recognizer});

  @override
  State<_MathInkPadDialog> createState() => _MathInkPadDialogState();
}

class _MathInkPadDialogState extends State<_MathInkPadDialog> {
  final List<List<MathInkPoint>> _strokes = [];
  List<MathInkPoint>? _current;
  Timer? _debounce;
  String? _latex;
  String? _resultText;
  String? _error;
  bool _recognizing = false;

  // MyScript iink motoru stroke içi zamanlamayı (hız/basınç tabanlı gestür
  // ayrıştırması için) KÜÇÜK, GÖRELİ bir süre olarak bekliyor -- mutlak
  // epoch milisaniyesi (ör. 1762091234567) göndermek tanımayı sessizce
  // başarısız kılıyordu (boş LaTeX dönüyordu, hata değil). Bu yüzden tüm
  // noktalar, diyalog açıldığı andan itibaren geçen süreye göre damgalanır.
  final int _sessionStartMs = DateTime.now().millisecondsSinceEpoch;

  MathInkPoint _point(Offset o) => MathInkPoint(
    x: o.dx,
    y: o.dy,
    tMs: DateTime.now().millisecondsSinceEpoch - _sessionStartMs,
  );

  void _onPanStart(DragStartDetails d) {
    setState(() {
      _current = [_point(d.localPosition)];
      _error = null;
    });
  }

  void _onPanUpdate(DragUpdateDetails d) {
    setState(() {
      _current?.add(_point(d.localPosition));
    });
  }

  void _onPanEnd(DragEndDetails d) {
    final finished = _current;
    setState(() {
      if (finished != null && finished.length > 1) {
        _strokes.add(finished);
      }
      _current = null;
    });
    _scheduleRecognition();
  }

  void _scheduleRecognition() {
    _debounce?.cancel();
    if (_strokes.isEmpty) return;
    _debounce = Timer(const Duration(milliseconds: 400), _recognize);
  }

  Future<void> _recognize() async {
    if (!mounted) return;
    setState(() {
      _recognizing = true;
      _error = null;
    });
    try {
      final result = await widget.recognizer.recognize(List.of(_strokes));
      if (!mounted) return;
      setState(() {
        if (result.latex.isEmpty) {
          _latex = null;
          _error = 'İfade tanınamadı, tekrar deneyin.';
        } else {
          _latex = result.latex;
        }
        _resultText = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _latex = null;
        _resultText = null;
        _error = e is MathRecognitionUnavailableException
            ? e.message
            : 'Tanıma başarısız oldu.';
      });
    } finally {
      if (mounted) setState(() => _recognizing = false);
    }
  }

  void _clear() {
    _debounce?.cancel();
    setState(() {
      _strokes.clear();
      _current = null;
      _latex = null;
      _resultText = null;
      _error = null;
    });
  }

  void _showResult() {
    if (_latex == null) return;
    final normalized = normalizeLatexForEval(_latex!);
    final value = solve(normalized);
    setState(() {
      _resultText = value == null
          ? null
          : (value == value.roundToDouble()
                ? value.toInt().toString()
                : value.toStringAsFixed(4));
      if (value == null) {
        _error = 'Sonuç hesaplanamadı (ifade sembolik olabilir).';
      }
    });
  }

  @override
  void dispose() {
    _debounce?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Dialog(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const Expanded(
                    child: Text(
                      'Matematik İfadesi',
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 16,
                      ),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
              Text(
                'Aşağıdaki kutuya elle matematik ifadesini yazın.',
                style: theme.textTheme.bodySmall,
              ),
              const SizedBox(height: 8),
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: Container(
                  height: 220,
                  color: theme.colorScheme.surfaceContainerHighest,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onPanStart: _onPanStart,
                    onPanUpdate: _onPanUpdate,
                    onPanEnd: _onPanEnd,
                    child: CustomPaint(
                      painter: _MathInkPainter(
                        strokes: _strokes,
                        current: _current,
                        color: theme.colorScheme.onSurface,
                      ),
                      size: Size.infinite,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              if (_recognizing)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 4),
                  child: Center(
                    child: SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  ),
                ),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Text(
                    _error!,
                    style: TextStyle(color: theme.colorScheme.error),
                  ),
                ),
              if (_latex != null)
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    border: Border.all(color: theme.colorScheme.outlineVariant),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Column(
                    children: [
                      Math.tex(
                        _latex!,
                        textStyle: const TextStyle(fontSize: 20),
                        onErrorFallback: (_) => Text(_latex!),
                      ),
                      if (_resultText != null) ...[
                        const SizedBox(height: 6),
                        Text(
                          '= $_resultText',
                          style: theme.textTheme.titleMedium,
                        ),
                      ],
                    ],
                  ),
                ),
              const SizedBox(height: 12),
              Row(
                children: [
                  TextButton(
                    onPressed: _strokes.isEmpty ? null : _clear,
                    child: const Text('Temizle'),
                  ),
                  const Spacer(),
                  TextButton(
                    onPressed: _latex == null ? null : _showResult,
                    child: const Text('= Sonucu Göster'),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    onPressed: _latex == null
                        ? null
                        : () => Navigator.pop(
                            context,
                            _MathDialogResult(
                              latex: _latex!,
                              result: _resultText,
                            ),
                          ),
                    child: const Text('Ekle'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MathInkPainter extends CustomPainter {
  final List<List<MathInkPoint>> strokes;
  final List<MathInkPoint>? current;
  final Color color;

  _MathInkPainter({
    required this.strokes,
    required this.current,
    required this.color,
  });

  void _drawStroke(Canvas canvas, Paint paint, List<MathInkPoint> pts) {
    if (pts.length < 2) return;
    final path = Path()..moveTo(pts.first.x, pts.first.y);
    for (final p in pts.skip(1)) {
      path.lineTo(p.x, p.y);
    }
    canvas.drawPath(path, paint);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 2.5
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke;
    for (final s in strokes) {
      _drawStroke(canvas, paint, s);
    }
    if (current != null) _drawStroke(canvas, paint, current!);
  }

  @override
  bool shouldRepaint(covariant _MathInkPainter oldDelegate) => true;
}

class EraserIconWidget extends StatelessWidget {
  final Color color;
  const EraserIconWidget({super.key, required this.color});

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      size: const Size(24, 24),
      painter: _EraserIconPainter(color),
    );
  }
}

class _EraserIconPainter extends CustomPainter {
  final Color color;
  _EraserIconPainter(this.color);

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.0
      ..strokeJoin = StrokeJoin.round;

    canvas.translate(size.width / 2, size.height / 2);
    canvas.rotate(-0.5);
    canvas.drawRect(
      Rect.fromCenter(
        center: Offset.zero,
        width: size.width * 0.7,
        height: size.height * 0.4,
      ),
      paint,
    );
    canvas.drawLine(
      Offset(0, -size.height * 0.2),
      Offset(0, size.height * 0.2),
      paint,
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
