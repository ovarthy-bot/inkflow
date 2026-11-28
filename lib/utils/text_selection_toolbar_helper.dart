import 'package:material_ui/material_ui.dart';

/// Araç çubuğu düğmelerinin SABİT (mantıksal piksel/dp) yazı boyutu ve iç
/// boşluğu.
///
/// Bu değerler tuval yakınlaştırma seviyesinden (zoom) ETKİLENMEZ ve
/// etkilenmemelidir — bkz. [buildFixedSizeSelectionToolbar] dokümanı: hem
/// araç çubuğu hem de seçim tutamaçları Flutter'ın KÖK `Overlay`'ine
/// (`Overlay.of(context, rootOverlay: true)`) eklenir ve `CompositedTransformFollower`
/// üzerinden SADECE konumlandırılır; tuvalin `Transform.scale`'i onların
/// RENDER BOYUTUNU hiç etkilemez (widget_test ile ölçülerek doğrulandı:
/// aynı metin, tuval 0.4x/1.0x/2.0x ölçeklerinde HER ZAMAN aynı piksel
/// boyutunda render edildi). Bu yüzden boyut sabit tutulur; `44.0`, Flutter
/// SDK'nın kendi `TextSelectionToolbar`'ının (bkz. `_kToolbarHeight`)
/// düğme başına tek satırlı (taşma menüsü kapalıyken) uyguladığı SABİT
/// yükseklik tavanıyla eşleşir — daha büyük bir `minimumSize.height` vermek
/// bu tavan tarafından yoksayılır (düğme her zaman tam 44'e kelepçelenir).
///
/// Bu yüzden düğmeyi büyütmenin TEK yolu, o sabit 44'lük alanı dikey
/// dolgudan (`_kToolbarPaddingV`) yazı tipine (`_kToolbarFontSize`) doğru
/// yeniden dağıtmaktır. widget_test ile ölçülerek kademeli olarak
/// doğrulandı: 44'lük tavana gerçekten taşma/kırpılma (RenderFlex overflow)
/// yazı boyutu ~28'e, dolgu 0'a inince bile GÖZLENMEDİ — burada seçilen
/// 20/5 çifti, görünür şekilde daha büyük bir yazıyla (önceki 17'ye göre
/// ~%21 daha uzun glif) birlikte dolgudan rahat bir pay (44'e karşı ~39
/// gereken yükseklik) bırakıyor; tavana yapışıp "sıkışık" görünmemesi için
/// kasıtlı olarak mutlak sınıra (~28/0) kadar ZORLANMADI.
const double _kToolbarFontSize = 20.0;
const double _kToolbarPaddingH = 20.0;
const double _kToolbarPaddingV = 5.0;
const double _kToolbarMinTapHeight = 44.0;

/// Metin seçim araç çubuğunu (Kes/Kopyala/Yapıştır/Paylaş/Tümünü Seç/Renk),
/// Flutter'ın `AdaptiveTextSelectionToolbar`'ından TAMAMEN bağımsız, kendi
/// `TextButton`'larıyla çizer.
///
/// Neden özel çizim: Flutter SDK'daki `TextSelectionToolbarTextButton`,
/// düğme yazı tipini ve düğmeler arası boşluğu her zaman "Pixel 2'de
/// eyeballed" sabit ~14sp/dp değerleriyle çizer; bu değerler Android'de
/// küçük görünür ve `ThemeData` üzerinden büyütülemez (widget kendi
/// `TextButton.styleFrom` değerlerini theme'den önceliklendirir). Burada
/// yazı boyutu ve boşluk EXPLICIT, daha büyük sabit değerlerle veriliyor.
///
/// [anchors]: `editableTextState.contextMenuAnchors`.
/// [items]: gösterilecek düğmeler (Kes/Kopyala/... + varsa "Renk" gibi özel
/// eklemeler — bkz. CanvasWidget._buildTextEditorContextMenu).
Widget buildFixedSizeSelectionToolbar(
  BuildContext context,
  TextSelectionToolbarAnchors anchors,
  List<ContextMenuButtonItem> items,
) {
  final theme = Theme.of(context);
  final isDark = theme.brightness == Brightness.dark;
  final background = isDark ? const Color(0xFF424242) : Colors.white;
  final foreground = isDark ? Colors.white : Colors.black87;

  return TextSelectionToolbar(
    anchorAbove: anchors.primaryAnchor,
    anchorBelow: anchors.secondaryAnchor ?? anchors.primaryAnchor,
    toolbarBuilder: (context, child) => Material(
      elevation: 4,
      color: background,
      borderRadius: BorderRadius.circular(8),
      clipBehavior: Clip.antiAlias,
      child: child,
    ),
    children: [
      for (final item in items)
        TextButton(
          onPressed: item.onPressed,
          style: TextButton.styleFrom(
            foregroundColor: foreground,
            minimumSize: const Size(0, _kToolbarMinTapHeight),
            padding: const EdgeInsets.symmetric(
              horizontal: _kToolbarPaddingH,
              vertical: _kToolbarPaddingV,
            ),
            shape: const RoundedRectangleBorder(),
          ),
          child: Text(
            AdaptiveTextSelectionToolbar.getButtonLabel(context, item),
            style: const TextStyle(
              fontSize: _kToolbarFontSize,
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
    ],
  );
}

/// `TextField.contextMenuBuilder`'a doğrudan geçilebilir — bkz.
/// [buildFixedSizeSelectionToolbar] (asıl çizim mantığı orada).
Widget buildEnlargedTextSelectionToolbar(
  BuildContext context,
  EditableTextState editableTextState,
) {
  return buildFixedSizeSelectionToolbar(
    context,
    editableTextState.contextMenuAnchors,
    editableTextState.contextMenuButtonItems,
  );
}

/// Seçim tutamaçlarını (metni parmakla seçerken sürüklenen küçük damla
/// şekilli ikonlar) Flutter'ın sabit 22 mantıksal piksellik varsayılanından
/// biraz büyüterek dokunması daha kolay hale getirir.
///
/// [buildFixedSizeSelectionToolbar] dokümanında açıklanan aynı sebeple: bu
/// büyütme tuval yakınlaştırmasından (zoom) TAMAMEN bağımsızdır — tutamaçlar
/// da kök `Overlay`'e eklenir ve tuvalin `Transform.scale`'inden etkilenmez
/// (widget_test ile doğrulandı). [factor] sabit bir büyütme oranıdır (zoom
/// seviyesine göre DEĞİŞMEMELİDİR — önceki bir sürüm bunu `1/zoomScale` ile
/// telafi etmeye çalışmıştı, ama telafi edilecek bir ambient ölçek hiç
/// olmadığından bu, tuval yakınlaştırılmışken tutamaçları gereksiz yere
/// küçültüyordu).
///
/// `MaterialTextSelectionControls`'u `TextSelectionHandleControls` mixin'i
/// ile genişletir — Flutter'ın kendi `materialTextSelectionHandleControls`
/// (TextField'ın Android'deki VARSAYILANI) için kullandığı BİREBİR aynı
/// kalıp. ÖNEMLİ: bu mixin'siz, salt `TextSelectionControls`'u extend edip
/// metodları `materialTextSelectionControls`'a yönlendiren bir versiyon
/// widget_test'te `contextMenuBuilder` ile BİRLİKTE kullanıldığında araç
/// çubuğunun (ve tutamaçların) HİÇ görünmediği (sessizce, hatasız)
/// doğrulandı — Flutter SDK muhtemelen `contextMenuBuilder` + "toolbar
/// yönetmeyen" (`TextSelectionHandleControls`) kombinasyonunu bekliyor.
class EnlargedTextSelectionControls extends MaterialTextSelectionControls
    with TextSelectionHandleControls {
  EnlargedTextSelectionControls({this.factor = 1.6});

  final double factor;

  @override
  Size getHandleSize(double textLineHeight) =>
      super.getHandleSize(textLineHeight) * factor;

  @override
  Offset getHandleAnchor(TextSelectionHandleType type, double textLineHeight) =>
      super.getHandleAnchor(type, textLineHeight) * factor;

  @override
  Widget buildHandle(
    BuildContext context,
    TextSelectionHandleType type,
    double textHeight, [
    VoidCallback? onTap,
  ]) {
    // ÖNEMLİ: Transform.scale burada YANLIŞ — görsel olarak büyütür ama
    // RenderTransform kendi boyutunu ÇOCUĞUNUNkiyle (orijinal 22x22) aynı
    // bildirmeye devam eder, bu yüzden gerçek dokunma alanı sessizce 22x22'ye
    // geri düşer (sadece dairenin tam merkezine denk gelen dokunuşlar isabet
    // eder). FittedBox + dıştaki SizedBox, bildirilen layout boyutunu da
    // gerçekten büyütülmüş boyuta getirir.
    final baseSize = super.getHandleSize(textHeight);
    return SizedBox(
      width: baseSize.width * factor,
      height: baseSize.height * factor,
      child: FittedBox(
        fit: BoxFit.fill,
        alignment: Alignment.topLeft,
        child: SizedBox(
          width: baseSize.width,
          height: baseSize.height,
          child: super.buildHandle(context, type, textHeight, onTap),
        ),
      ),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is EnlargedTextSelectionControls && other.factor == factor;

  @override
  int get hashCode => factor.hashCode;
}
