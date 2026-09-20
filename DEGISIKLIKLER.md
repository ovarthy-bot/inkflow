# inkflow — Kırpma Köşesi Gesture Düzeltmesi (20.09.2026)

ZIP içindeki dosyaları proje köküne çıkarıp üzerine yazın:
    flutter pub get && flutter run

Değiştirilen tek dosya: lib/ui/widgets/canvas_widget.dart

## Sorun ve Çözüm

SORUN: InPlaceCropOverlay içindeki GestureDetector'lar, Stack Z-sıralamasında
üstte bulunan Drawing Layer (GestureDetector + Listener) tarafından bloklanıyordu.
HitTestBehavior.translucent ayarına rağmen, Listener'ın onPointerDown/Move
callback'leri olayları tüketiyordu.

ÇÖZÜM (3 adım):

1. InPlaceCropOverlay → IgnorePointer ile sadece görsel
   Tüm GestureDetector'lar devre dışı. Overlay artık sadece dim mask + handles çizer.

2. Yeni Listener tabanlı crop handler'lar (canvas_widget.dart):
   - _handleCropPointerDown: Hangi köşeye basıldığını tespit eder (50px hit radius)
   - _handleCropPointerMove: Canvas delta → resim-yerel delta dönüşümü yaparak
     crop rect'i günceller, setState ile anlık render sağlar
   - _handleCropPointerUp: Sürüklemeyi temizler

3. Listener callback'leri güncellendi:
   - onPointerDown: _cropImageId != null → _handleCropPointerDown çağır, return
   - onPointerMove: _cropImageId != null → _handleCropPointerMove çağır, return
   - onPointerUp:   _cropImageId != null → _handleCropPointerUp çağır, return

Bu yaklaşım gesture arena yarışmasını tamamen ortadan kaldırır; kırpma olayları
InteractiveViewer veya herhangi bir üst katman widget'ın dışında işlenir.

## Test
1. Tuvale resim ekle (+ menü → GÖRÜNTÜ)
2. Resme dokun → Yüzen menüde kırpma ikonu (ilk ikon) → tıkla
3. Kırpma çerçevesi belirir (daire köşeler, kare kenarlar)
4. Bir köşeyi parmakla/mouse ile sürükle → çerçeve GERÇEK ZAMANLI hareket eder
5. Yeşil ✓ → resim kırpılır; kırmızı ✗ → iptal

## S-Pen/Stylus notu
_handleCropPointerDown tüm pointer türlerini (touch, mouse, stylus) destekler.
Kırpma modu esnasında pan/zoom devre dışıdır (panEnabled: _cropImageId == null).
