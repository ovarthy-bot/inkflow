import 'package:flutter/material.dart';

/// Metin seçim araç çubuğunu (Kes/Kopyala/Yapıştır/Paylaş/Tümünü Seç),
/// Flutter'ın yoğunluktan bağımsız sabit küçük varsayılan boyutundan daha
/// büyük ve dokunması kolay şekilde çizer.
///
/// Neden: Flutter SDK'daki `TextSelectionToolbarTextButton`, düğme yazı
/// tipini ve boşluğunu her zaman "Pixel 2'de eyeballed" sabit dp
/// değerleriyle çizer; bu değerler ThemeData üzerinden büyütülemez (widget
/// kendi `TextButton.styleFrom` değerlerini theme'den önceliklendirir) ve
/// cihaz çözünürlüğünden bağımsız olarak her zaman küçük görünür. Tek etkili
/// büyütme yolu, araç çubuğunu daha büyük bir `textScaler` ile sarmalamaktır
/// — `Text` içerikleri ambient `MediaQuery.textScaler`'a göre ölçeklenir ve
/// düğmeler bu daha büyük metne göre kendiliğinden büyür.
///
/// Orta boy: önceki 1.8x sabit tüm alanlarda (başlık dahil) "çok büyük"
/// olarak bildirildi — bkz. [kToolbarMagnification].
const double kToolbarMagnification = 1.4;

/// `TextField.contextMenuBuilder`'a doğrudan geçilebilir.
///
/// [extraScale]: tuval üzerindeki metin kutuları, geçerli yakınlaştırma
/// seviyesiyle eşleşmesi için ekstra bir `Transform.scale` içinde çizilir
/// (bkz. CanvasWidget._buildActiveTextEditorOverlay). O sarmalayıcı,
/// araç çubuğunun ekranda nihai olarak ne kadar büyük/küçük görüneceğini de
/// etkiler — sayfa uzaklaştırılmışken (scale<1) araç çubuğu da küçülür,
/// yakınlaştırılmışken büyür. Çağıran taraf buraya `1/scale` geçerek bunu
/// telafi eder, böylece araç çubuğu yakınlaştırma seviyesinden bağımsız
/// olarak her zaman aynı (orta) mutlak boyutta görünür.
Widget buildEnlargedTextSelectionToolbar(
  BuildContext context,
  EditableTextState editableTextState, {
  double extraScale = 1.0,
}) {
  return MediaQuery(
    data: MediaQuery.of(
      context,
    ).copyWith(textScaler: TextScaler.linear(kToolbarMagnification * extraScale)),
    child: AdaptiveTextSelectionToolbar.editableText(
      editableTextState: editableTextState,
    ),
  );
}
