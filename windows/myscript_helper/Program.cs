// InkFlow'un Windows üzerinde el yazısından matematik ifadesi tanıma
// yardımcı işlemi. lib/services/myscript_windows_backend.dart tarafından
// Process.run ile çağrılır -- InkFlow'un ana penceresiyle aynı process'te
// değil, ayrı bir .exe olarak çalışır (bkz. windows_ocr_text_backend.dart'taki
// "PowerShell'e kabuk aç" deseniyle aynı felsefe: Flutter Windows runner'ı
// değiştirmeden/yeniden derlemeden native bir işlevi dışarıdan sağlamak).
//
// Protokol: args[0] girdi JSON dosyasının yolu, args[1] çıktı JSON dosyasının
// yolu. Girdi/çıktı şeması için bkz. StrokeInput/HelperOutput sınıfları.
using System.Text.Json;
using System.Text.Json.Serialization;
using MyScript.IInk;
using MyScript.Certificate;

if (args.Length < 2)
{
    Console.Error.WriteLine("Usage: com.example.inkflow.exe <input.json> <output.json>");
    return 2;
}

var inputPath = args[0];
var outputPath = args[1];

try
{
    var inputJson = File.ReadAllText(inputPath);
    var input = JsonSerializer.Deserialize<HelperInput>(inputJson, JsonOptions)
        ?? throw new InvalidDataException("empty input");

    var (latex, debug) = Recognize(input);
    WriteOutput(outputPath, new HelperOutput { Latex = latex, Error = null, Debug = debug });
    return 0;
}
catch (Exception e)
{
    WriteOutput(outputPath, new HelperOutput { Latex = null, Error = e.Message });
    return 1;
}

static (string Latex, string Debug) Recognize(HelperInput input)
{
    var baseDir = AppDomain.CurrentDomain.BaseDirectory;
    var engine = Engine.Create(MyCertificate.Bytes);

    // conf/ ve resources/ klasörleri .exe'nin yanında bulunur (bkz.
    // getRecognitionAssets.ps1 + .csproj'daki CopyToOutputDirectory kuralları).
    engine.Configuration.SetStringArray(
        "configuration-manager.search-path",
        new[] { Path.Combine(baseDir, "conf") }
    );
    var tempFolder = Path.Combine(Path.GetTempPath(), "inkflow_myscript_" + Guid.NewGuid());
    Directory.CreateDirectory(tempFolder);
    engine.Configuration.SetString("content-package.temp-folder", tempFolder);

    var pkgPath = Path.Combine(tempFolder, "math.iink");
    using var package = engine.CreatePackage(pkgPath);
    // Not: MyScript iink SDK'sında "Math" bağımsız bir OffscreenEditor part
    // türü olarak DESTEKLENMİYOR ("This part type is not supported for
    // offscreen editor") -- matematik blokları "Raw Content" part'ı içinde,
    // SetItemsType(..., "Math", true) ile işaretlenerek oluşturulur (bkz.
    // resmi WPF/Android örneklerindeki MathSolverController kullanımı,
    // editor.Part.Type == "Raw Content" kontrolü). Bu davranış gerçek
    // sertifika + gerçek kaynak dosyalarıyla uçtan uca doğrulandı.
    var part = package.CreatePart("Raw Content");

    using var editor = engine.CreateOffscreenEditor(input.ScaleUnitsPerMm, input.ScaleUnitsPerMm);
    editor.Part = part;

    // KRİTİK: "Raw Content" part'ı varsayılan olarak yalnızca "text"
    // sınıflandırması/tanıması yapar -- "math" tanıma motorunu AÇIKÇA
    // etkinleştirmek gerekiyor, yoksa SetItemsType(..., "Math", true) içeriği
    // "math" olarak ETİKETLER ama gerçek sembol tanıma hiç ÇALIŞMAZ (LaTeX
    // export'u sessizce boş döner, hata vermez). Bu konfigürasyon, resmi
    // WPF Demo'sunun "configurations/Raw Content/text_math_shape.json"
    // dosyasıyla birebir aynıdır (bkz. ContentRepository.kt/MainWindow.xaml.cs
    // -- editor.Configuration.Reset()+Inject(json) deseni); uçtan uca test
    // edilerek asıl eksik adımın bu olduğu doğrulandı.
    editor.Configuration.Reset();
    editor.Configuration.Inject(Program.RawContentMathProfileJson);

    var listenerLog = new List<string>();
    var listener = new DebugListener(listenerLog);
    editor.AddListener(listener);

    var events = new List<PointerEvent>();
    const int pointerId = 1;
    foreach (var stroke in input.Strokes)
    {
        if (stroke.Count == 0) continue;
        for (int i = 0; i < stroke.Count; i++)
        {
            var p = stroke[i];
            var type = i == 0
                ? PointerEventType.DOWN
                : (i == stroke.Count - 1 ? PointerEventType.UP : PointerEventType.MOVE);
            events.Add(new PointerEvent(
                type, (float)p.X, (float)p.Y, p.T, (float)p.P, PointerType.PEN, pointerId));
        }
        // Tek noktalı (nokta/dot) stroke'lar için DOWN zaten UP yerine geçmez;
        // motorun stroke'u kapatması için ayrı bir UP olayı ekleniyor.
        if (stroke.Count == 1)
        {
            var p = stroke[0];
            events.Add(new PointerEvent(
                PointerEventType.UP, (float)p.X, (float)p.Y, p.T, (float)p.P, PointerType.PEN, pointerId));
        }
    }

    if (events.Count == 0) return ("", "no events");

    var itemIds = editor.AddStrokes(events.ToArray(), true);
    editor.WaitForIdle();
    editor.SetItemsType(itemIds, "Math", true);
    editor.WaitForIdle();

    var supported = editor.GetSupportedExportMimeTypes(itemIds);
    var jiix = "";
    try { jiix = editor.Export_(itemIds, MimeType.JIIX) ?? ""; } catch (Exception e) { jiix = "JIIX export failed: " + e.Message; }

    var debug =
        $"strokes={input.Strokes.Count} events={events.Count} itemIds=[{string.Join(",", itemIds)}] " +
        $"mimeTypes=[{string.Join(",", supported)}] listener=[{string.Join(" | ", listenerLog)}] jiix={jiix}";

    if (Array.IndexOf(supported, MimeType.LATEX) < 0)
    {
        return ("", debug);
    }
    var latex = editor.Export_(itemIds, MimeType.LATEX) ?? "";
    return (latex, debug);
}

static void WriteOutput(string path, HelperOutput output)
{
    var json = JsonSerializer.Serialize(output, JsonOptions);
    File.WriteAllText(path, json);
}

partial class Program
{
    internal static readonly JsonSerializerOptions JsonOptions = new()
    {
        PropertyNameCaseInsensitive = true,
    };

    // MyScript'in resmi interactive-ink-examples-wpf/configurations/
    // Raw Content/text_math_shape.json dosyasının birebir kopyası (bkz.
    // Recognize()'daki editor.Configuration.Inject(...) çağrısı ve açıklayıcı
    // not).
    internal const string RawContentMathProfileJson = """
    {
      "raw-content": {
        "configuration": {
          "analyzer": { "bundle": "raw-content2", "name": "standard" },
          "math": { "bundle": "math2", "name": "standard" }
        },
        "classification": { "types": [ "text", "shape", "math", "drawing" ] },
        "recognition": { "types": [ "text", "shape", "math" ] },
        "convert": { "shape-on-hold": true },
        "shape": { "snap-axis": [ ] },
        "eraser": { "erase-precisely": false, "dynamic-radius": true },
        "auto-connection": false,
        "edge": { "policy": [ ] },
        "interactive-blocks": {
          "auto-classified": [ "text", "math", "shape" ],
          "feedback": [ "text", "math" ],
          "feedback-hints": [ "text", "math" ]
        },
        "pen": { "gestures": [ "scratch-out", "strike-through" ] },
        "line-pattern": "grid",
        "guides": {
          "show": [ "alignment", "text", "square", "square-inside", "image-aspect-ratio", "rotation" ],
          "snap": [ "alignment", "text", "square", "square-inside", "image-aspect-ratio", "rotation" ]
        }
      },
      "convert": { "convert-on-double-tap": true },
      "math": {
        "solver": {
          "options": "algebraic",
          "numerical-computation": [ "at-right-of-equal-sign", "at-question-mark" ],
          "enable-syntactic-correction": false,
          "display-implicit-multiply": false,
          "auto-variable-management": { "enable": true, "scoping-policy": "closest" }
        }
      }
    }
    """;
}

// GEÇİCİ TEŞHİS: OnError/ContentChanged ne zaman (ve tetikleniyor mu)
// görmek için. WaitForIdle()'ın recognition'ın gerçekten bittiğini garanti
// edip etmediğinden şüpheleniliyor -- bu listener bunu doğrulayacak.
sealed class DebugListener : IOffscreenEditorListener
{
    private readonly List<string> _log;
    public DebugListener(List<string> log) { _log = log; }

    public void OnError(OffscreenEditor editor, string blockId, EditorError error, string message)
        => _log.Add($"OnError(blockId={blockId}, error={error}, message={message})");

    public void ContentChanged(OffscreenEditor editor, string[] blockIds)
        => _log.Add($"ContentChanged(blockIds=[{string.Join(",", blockIds)}])");

    public void ContentChanged2(OffscreenEditor editor, string[] added, string[] removed, string[] updated)
        => _log.Add($"ContentChanged2(added=[{string.Join(",", added)}],removed=[{string.Join(",", removed)}],updated=[{string.Join(",", updated)}])");

    public void PartChanged(OffscreenEditor editor)
        => _log.Add("PartChanged");
}

public sealed class HelperInput
{
    // Girdi koordinatlarının (x,y) milimetreye çevrilme ölçeği -- "1 mm'ye
    // kaç birim ink koordinatı düşüyor". Dart tarafı canvas'taki piksel
    // koordinatlarını buna göre gönderir (bkz. MathInkPoint dokümantasyonu).
    [JsonPropertyName("scaleUnitsPerMm")]
    public float ScaleUnitsPerMm { get; set; } = 10.0f;

    [JsonPropertyName("strokes")]
    public List<List<InputPoint>> Strokes { get; set; } = new();
}

public sealed class InputPoint
{
    [JsonPropertyName("x")]
    public double X { get; set; }

    [JsonPropertyName("y")]
    public double Y { get; set; }

    // Stroke başlangıcına göre milisaniye; motor yalnızca göreli/artan
    // zaman damgası bekler, mutlak epoch zamanı gerekmez.
    [JsonPropertyName("t")]
    public long T { get; set; }

    [JsonPropertyName("p")]
    public double P { get; set; } = 1.0;
}

public sealed class HelperOutput
{
    [JsonPropertyName("latex")]
    public string? Latex { get; set; }

    [JsonPropertyName("error")]
    public string? Error { get; set; }

    [JsonPropertyName("debug")]
    public string? Debug { get; set; }
}
