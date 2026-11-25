# MyScript iink Matematik Tanıma Yardımcı İşlemi (Windows)

InkFlow'un Windows'ta el yazısından matematik ifadesi tanıması, bu klasördeki
ayrı bir .NET Framework 4.8.1 konsol uygulaması (`com.example.inkflow.exe`)
üzerinden çalışır. Flutter'ın Windows runner'ı (C++) MyScript'in .NET
SDK'sını doğrudan çağıramadığı için, `lib/services/myscript_windows_backend.dart`
bu .exe'yi `Process.run` ile ayrı bir process olarak başlatır (bkz.
`windows_ocr_text_backend.dart`'taki PowerShell'e kabuk açma deseniyle aynı
felsefe).

## Kurulum (ilk kez / fresh clone)

`MyCertificate.cs`, hesabınızın kullanım kotasına bağlı bir sertifika
içerdiği için `.gitignore`'da (`.env` ile aynı mantık) — repoyu yeni klonlayan
biri önce şunu yapmalı:

1. developer.myscript.com > Applications > InkFlow > Windows sertifikasını
   indirin (Identifier=`com.example.inkflow`).
2. İndirilen `.cs` dosyasının içeriğini bu klasördeki `MyCertificate.cs`
   olarak kaydedin ( `MyCertificate.cs.template` yerine geçecek şekilde —
   şablon dosyası derlemeyi başarısız kılan bir placeholder'dır).

## Derleme

Bu proje **`flutter build windows` tarafından OTOMATİK derlenmez** — CMake
yalnızca ÖNCEDEN derlenmiş çıktısını kopyalar (bkz. `windows/CMakeLists.txt`
içindeki `CopyRecognitionAssets`/install adımı). Kaynak kodu (`Program.cs`,
`MyCertificate.cs`) değiştiğinde veya ilk kurulumda, bu klasörde bir kez
çalıştırmanız gerekir:

```bash
cd windows/myscript_helper
dotnet build -c Release -p:Platform=x64
```

Bu komut:
1. `getRecognitionAssets.ps1` ile MyScript'in matematik tanıma kaynak
   paketlerini (`conf/`, `resources/` — toplam ~21 dosya, ilk seferde
   indirilir, sonraki derlemelerde atlanır) indirir.
2. `.exe`'yi + native MyScript DLL'lerini + conf/resources'ı
   `bin\x64\Release\net481\` altında derler.

Ardından normal şekilde `flutter build windows` çalıştırdığınızda, bu çıktı
otomatik olarak `build\windows\x64\runner\<Config>\myscript\` altına
kopyalanır (inkflow.exe'nin yanına).

## Neden gerekli, nasıl çalışıyor

Sertifika ([MyCertificate.cs](MyCertificate.cs)) developer.myscript.com'daki
**InkFlow** uygulaması altında, Identifier=`com.example.inkflow`,
Platform=Windows ile oluşturuldu. **Bu .exe'nin `AssemblyName`'i
(`MyScriptMathHelper.csproj`) kesinlikle `com.example.inkflow` olarak
kalmalı** — değişirse motor sertifikayı reddeder (bkz. `.csproj`'daki not ve
proje hafızasındaki `myscript_iink_windows_integration` notu).

`Program.cs`, `MyScript.IInk.Engine.CreateOffscreenEditor(...)` ile (görünür
bir pencere/renderer GEREKTİRMEYEN) headless bir editör oluşturur, bir
"Raw Content" part'ına stroke'ları ekler, `SetItemsType(ids, "Math", true)`
ile matematik olarak işaretler ve `MimeType.LATEX` ile dışa aktarır.

## Test

```bash
echo '{"scaleUnitsPerMm":10.0,"strokes":[[{"x":0,"y":75,"t":0,"p":1.0},{"x":150,"y":75,"t":15,"p":1.0}]]}' > input.json
bin\x64\Release\net481\com.example.inkflow.exe input.json output.json
cat output.json
```
