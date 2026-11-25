# Vardiya Raporu Kelime Önerisi

Rapor yazma alanında, tamamlanmış bir kelimeden hemen sonra geçmiş vardiya
raporlarında en sık geçen kelimeleri önerir ("sonraki kelime" önerisi).

## Açma / Kapama

Ayrı bir Ayarlar anahtarı YOKTUR — bu özellik, **Ayarlar > VARDİYA RAPORU**
anahtarıyla aynı anda açılıp kapanır (`AppSettings.isVardiyaRaporuEnabled`,
`lib/providers/settings_provider.dart`). VARDİYA RAPORU pasifken hiçbir öneri
gösterilmez; bu davranış mevcut yarım-kelime tamamlama özelliğiyle birebir
aynıdır.

Sözlük verisi ise bu anahtardan BAĞIMSIZ olarak her zaman arka planda güncel
tutulur (bkz. aşağıdaki "Sözlüğün Otomatik Üretimi") — böylece özellik
açıldığı anda sözlük zaten hazırdır, ayrıca bir bekleme/yeniden hesaplama
gerekmez.

## Sözlüğün Otomatik Üretimi

Öneri sözlüğü iki kaynaktan beslenir ve bunlar birleştirilir (bkz.
`ShiftSuccessorService._rebuild`):

1. **Statik temel sözlük** — `assets/dictionary/shift_successors.json`.
   Build-time bir script ile üretilir (bkz. "Statik Sözlüğü Yeniden Üretme"),
   uygulama bu dosyayı açılışta bir kez yükler. Kullanıcı henüz hiç not
   etiketlememişken bile makul öneriler sunar.
2. **Dinamik not sözlüğü** — kullanıcının notlarından **otomatik olarak**,
   elle hiçbir işlem gerekmeden üretilir (bkz.
   `lib/providers/shift_successor_provider.dart`):
   - Notlardan **"vardiya raporu"** adında bir etikete sahip olanlar
     (büyük/küçük harf ve Türkçe aksan farkı gözetilmez — "Vardiya Raporu",
     "VARDİYA RAPORU", "vardiya raporu" hepsi eşleşir) kaynak olarak alınır.
   - Her notun el yazısından tanınan metni + tüm metin kutuları + tüm
     yapılacaklar/liste satırları birleştirilip tek bir döküman olarak
     tokenize edilir (bkz. `_noteCorpusText`).
   - Not eklendiğinde/düzenlendiğinde/silindiğinde ya da bir etiket
     yeniden adlandırıldığında/silindiğinde (bkz. `notesProvider`/
     `tagsProvider` dinleyicileri) sözlük kısa bir yazma-duraklaması
     sonrasında (1.5 sn, not kaydetme debounce'uyla aynı desen) TAMAMEN
     yeniden hesaplanır — artımlı değildir, her seferinde o anki TÜM
     etiketli notlar taranır.
   - Hiçbir not bu etikete sahip değilse dinamik sözlük boş kalır ve yalnızca
     statik temel sözlük kullanılır.

Kullanıcı yeni bir vardiya raporu notu yazıp **"vardiya raporu"** etiketini
eklediği anda, bu notun kelimeleri az sonra (debounce süresi dolunca) öneri
havuzuna otomatik olarak katılır — ayrı bir script çalıştırmaya veya dosya
eklemeye gerek yoktur.

## Statik Sözlüğü Yeniden Üretme (isteğe bağlı)

Statik temel sözlük yalnızca build-time bir script ile üretilir; bu script
günlük kullanımda ÇALIŞTIRILMASI GEREKMEZ (dinamik not sözlüğü günlük veriyi
zaten otomatik yakalar). Yeni bir e-posta arşivi / geçmiş rapor kümesi temel
sözlüğe eklenmek istenirse:

Kaynak veri `tool/shift_reports_corpus/` dizinindeki `.md` dosyalarıdır
(geçmiş vardiya raporu e-postaları, yalnızca `## Content` bölümleri işlenir
— e-posta başlıkları ve imza/iletişim bilgisi otomatik olarak dışarıda
bırakılır, bkz. `ShiftSuccessorBuilder.extractContent`). Aynı dizine `.md`
dosyası olarak ekleyip aşağıdaki komutu çalıştırmanız yeterlidir:

```bash
dart run scripts/build_shift_successors.dart
```

İsteğe bağlı olarak farklı bir kaynak dizin / çıktı dosyası verilebilir:

```bash
dart run scripts/build_shift_successors.dart <kaynak_dizin> <çıktı_dosyası>
```

Script her çalıştığında `shift_successors.json`'ı baştan üretir (önceki
içerik korunmaz); bu yüzden kaynak dizindeki TÜM raporların güncel olması
gerekir.

## Öneri Algoritması

1. Her kaynak dökümanı (e-posta `## Content` bölümü veya bir notun birleşik
   metni), Türkçe locale ile büyük harfe çevrilir (`toLocaleUpperCase('tr-TR')`
   karşılığı: `TurkishText.toUpper`).
2. Aşağıdaki regex ile token'lara ayrılır — Türkçe harfler, rakamlar ve kod
   parçalarını birleştiren `/ - _ . :` ayraçları korunur
   (`LH/RH`, `EO-A320-2560-088`, `W/O:3881052` gibi kod token'ları bozulmaz):

   ```
   [A-ZÇĞİÖŞÜ0-9]+(?:[/\-_.:][A-ZÇĞİÖŞÜ0-9]+)*
   ```

3. Her token için HEMEN SONRAKİ token sayılır (bigram frekansı) VE aynı
   zamanda ardışık iki token'lık bağlam için ONDAN SONRAKİ token sayılır
   (trigram frekansı — bağlam anahtarı `"TOKEN1 TOKEN2"` biçiminde, aradaki
   tek boşlukla; gerçek token'lar asla boşluk içermediğinden bu anahtarlar
   tek-token anahtarlarla çakışmaz). Aynı anahtar farklı dökümanlarda
   geçtiğinde sayılar birlikte toplanır; bir dökümanın son kelime(leri)
   başka bir dökümanın ilk kelimesine bağlanıp sahte bigram/trigram
   oluşturmaz (her döküman ayrı ayrı işlenir). Tek karakterli token'lar
   anahtar (veya bağlam anahtarının bir parçası) olarak kabul edilmez.
4. Çalışma zamanında (`ShiftSuccessorService.successorsOf`): kullanıcının
   imlecin HEMEN ÖNCESİNDE tamamladığı son İKİ token (varsa) Türkçe büyük
   harfe çevrilir. Önce bu iki kelimenin birlikte oluşturduğu bağlam
   (`"ÖNCEKİ SON"`) sözlükte aranır — bu daha spesifik eşleşme bulunursa
   sonuçların ÖNÜNE eklenir. Bağlam eşleşmesi 5 öneriyi doldurmazsa (veya
   hiç yoksa) kalan yerler, son tek token için TAM eşleşen ardıllarla
   (`takıldı` == `TAKILDI`) aynı kelime iki kez sayılmadan tamamlanır. Hiçbir
   eşleşme yoksa hiçbir şey gösterilmez. Aynı önceliklendirme ("önce 2 kelime
   bağlamı, sonra 1 kelime") yarım kelime tamamlamasında
   (`suggestPrefix`/`matchingSymbolTerms`) da geçerlidir.
5. Öneri yalnızca imleç metnin MUTLAK SONUNDAYKEN hesaplanır — imleç bir
   kelimenin ortasındaysa (örn. geriye gidip düzenleme yapılıyorsa) öneri
   gösterilmez.

## Kabul / Kapatma

- **Dokunma/tıklama**: öneri çipine dokunmak kelimeyi (tek boşlukla) metnin
  sonuna ekler.
- **Klavye** (yalnızca bu öneri türü gösterilirken etkin):
  `Tab` seçili öneriyi kabul eder, `ArrowLeft`/`ArrowRight`
  (`ArrowUp`/`ArrowDown` ile aynı) öneriler arasında gezinir, `Esc` çubuğu
  kapatır (yazılan metin korunur). **`Enter` kasıtlı olarak kabul için
  kullanılmaz** — not yazarken en yaygın anlamı "yeni satıra geç"tir;
  çubuk açıkken bile her zaman normal yeni-satır davranışına düşer.

## Sınır Durumları

- Büyük/küçük harf farkı gözetmez (`takıldı` ⇄ `TAKILDI`).
- Bilinmeyen bir kelimeden sonra (sözlükte anahtar yoksa) öneri gösterilmez.
- İmleç metnin ortasındaysa öneri gösterilmez.
- Ard arda boşluk/noktalama olsa da son anlamlı token kullanılır.
- Mevcut yarım-kelime tamamlama önerisi (Ayarlar > VARDİYA RAPORU) varsa
  bu öneri türü öncelikli gösterilir; "sonraki kelime" önerisi yalnızca
  tamamlama önerisi boşken denenir — aynı anda iki çubuk üst üste binmez.
