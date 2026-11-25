# MyScript Sertifikası (Android)

`MyCertificate.java` hesabınızın kullanım kotasına bağlı bir sertifika
içerdiği için `.gitignore`'da (`android/.gitignore`, `.env` ile aynı mantık).

## Kurulum (ilk kez / fresh clone)

1. developer.myscript.com > Applications > InkFlow > Android sertifikasını
   indirin (Identifier=`com.example.inkflow` — uygulamanın gerçek
   `applicationId`'siyle aynı olmalı, bkz. `android/app/build.gradle.kts`).
2. İndirilen `.java` dosyasının içeriğini bu klasördeki `MyCertificate.java`
   olarak kaydedin (`MyCertificate.java.template` yerine geçecek şekilde —
   şablon dosyası derlemeyi başarısız kılan bir placeholder'dır).

Matematik tanıma kaynak paketleri (`app/src/main/assets/conf`,
`.../resources`) `./gradlew` çalıştığında otomatik indirilir (bkz.
`app/build.gradle.kts`'teki `downloadRecognitionAssets` task'ı) — ayrıca bir
şey yapmanız gerekmez.

## Mimari

Windows tarafıyla ([windows/myscript_helper/README.md](../../../../../../../windows/myscript_helper/README.md))
birebir aynı: `Engine.create(certBytes)` → `"Raw Content"` part → editor'ün
konfigürasyonuna matematik tanımayı açıkça etkinleştiren bir JSON profili
enjekte edilir (bkz. `MyScriptMathEngine.kt`'teki `RAW_CONTENT_MATH_PROFILE_JSON`
— bu adım olmadan motor içeriği "math" olarak etiketler ama LaTeX export'u
sessizce boş döner) → `addStrokes` → `setItemsType(ids, "Math", true)` →
`export_(ids, MimeType.LATEX)`.
