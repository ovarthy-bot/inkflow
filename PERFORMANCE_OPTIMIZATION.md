# InkFlow PDF / Drawing Performance Optimization

## Yapılan değişiklikler

- PDF arka planı ve çizim katmanı bağımsız kaldı.
- PDF sayfaları yalnızca görünür alan + yakın komşu sayfalar için widget olarak oluşturuluyor.
- Çok sayfalı PDF'te tüm sayfalar için `Expanded` + `Image` ağacı oluşturma kaldırıldı.
- PDF sayfa bitmapleri 800-2400 px aralığında hedef çözünürlükte render ediliyor; aktif sayfa zoom seviyesine göre yükseltiliyor.
- Uzak PDF sayfalarının bitmapleri bellekten çıkarılıyor.
- Finalize edilmiş çizimler sayfa bazında `ui.Picture` cache'inde tutuluyor.
- Pointer hareketinde artık `setState()` ile bütün widget ağacı yeniden build edilmiyor.
- Aktif stroke değişiklikleri `Listenable` tabanlı `CustomPainter(repaint: ...)` ile doğrudan paint aşamasına aktarılıyor.
- Çok yakın / tekrarlı pointer noktaları filtreleniyor.
- Normal kalem çiziminde tam-canvas `saveLayer()` kaldırıldı.
- Silgi sırasında `saveLayer()` sadece aktif silgi stroke'unun küçük bounding-box alanında kullanılıyor.
- Undo/Redo ve son sayfa silme işlemleri çizim cache'iyle senkron tutuluyor.
- PDF dokümanı sayfa değişiminde ve widget dispose olduğunda kapatılıyor; eski render işlemlerinin yeni PDF'e karışması generation token ile engelleniyor.
- Android tarafında `android:hardwareAccelerated="true"` zaten mevcut olduğundan değişiklik yapılmadı.

## Beklenen etki

En pahalı yol olan "her pointer hareketinde tüm stroke listesini tekrar perfect_freehand ile üretme" ortadan kaldırıldı. Normal kalem çiziminde paint maliyeti; görünür sayfaların cache edilmiş `Picture` kayıtlarını çizmek + yalnızca aktif stroke'u güncellemek seviyesine indirildi.

## Doğrulama notu

Bu çalışma ortamında Flutter/Dart SDK bulunmadığı için gerçek cihaz üzerinde `flutter analyze`, `flutter test` ve Profile modunda 60/120 FPS ölçümü çalıştırılamadı. Kaynak dosyanın parantez/braket dengesi ayrıca statik olarak doğrulandı.
