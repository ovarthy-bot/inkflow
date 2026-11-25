package com.example.inkflow

import android.content.Context
import com.myscript.certificate.MyCertificate
import com.myscript.iink.Engine
import com.myscript.iink.MimeType
import com.myscript.iink.PointerEvent
import com.myscript.iink.PointerEventType
import com.myscript.iink.PointerType
import java.io.File

/**
 * El yazısından matematik ifadesi tanıma (MyScript iink SDK).
 *
 * Windows tarafında (windows/myscript_helper/Program.cs) uçtan uca
 * doğrulanan MİMARİNİN BİREBİR AYNISI (bkz. proje hafızası:
 * myscript_iink_windows_integration):
 *  1. "Raw Content" part'ı -- bağımsız bir "Math" OffscreenEditor part
 *     türü YOKTUR.
 *  2. editor.configuration.reset()+inject(RAW_CONTENT_MATH_PROFILE_JSON) --
 *     bu olmadan içerik "math" olarak ETİKETLENİR ama gerçek sembol tanıma
 *     ÇALIŞMAZ (export sessizce boş string döner, hata vermez). Bu, en çok
 *     zaman kaybettiren bulguydu.
 *  3. addStrokes → waitForIdle → setItemsType(ids, "Math", true) →
 *     waitForIdle → export_(ids, MimeType.LATEX).
 *
 * MethodChannel üzerinden MainActivity.kt tarafından çağrılır.
 */
class MyScriptMathEngine(private val context: Context) {
    private var engine: Engine? = null

    @Synchronized
    private fun getOrCreateEngine(): Engine {
        var e = engine
        if (e == null) {
            e = Engine.create(MyCertificate.getBytes())
            val conf = e.configuration
            // Kaynak paketleri APK'nın assets'inde (bkz.
            // app/build.gradle.kts'teki downloadRecognitionAssets task'ı) --
            // "zip://" şeması ile doğrudan APK içinden okunur (bkz. resmi
            // Android örneklerindeki aynı desen).
            val confDir = "zip://" + context.packageCodePath + "!/assets/conf"
            conf.setStringArray("configuration-manager.search-path", arrayOf(confDir))
            val tempDir = File(context.filesDir, "myscript_tmp").apply { mkdirs() }
            conf.setString("content-package.temp-folder", tempDir.path)
            engine = e
        }
        return e
    }

    /**
     * [strokes]: her biri bir stroke'u temsil eden noktalar listesi; her
     * nokta `{x, y, t, p}` (piksel, piksel, stroke başlangıcına göre ms,
     * basınç) alanlarını içeren bir Map. [scaleUnitsPerMm]: giriş
     * koordinatlarının milimetreye çevrilme ölçeği (Windows tarafıyla aynı
     * sözleşme, bkz. myscript_windows_backend.dart).
     *
     * Dönüş: tanınan ifadenin LaTeX gösterimi, tanınamadıysa boş string.
     * Bu fonksiyon BLOKLAYICIDIR -- çağıran taraf (MainActivity) arka plan
     * thread'inden çağırmalı.
     */
    fun recognize(strokes: List<List<Map<String, Any>>>, scaleUnitsPerMm: Float): String {
        val engine = getOrCreateEngine()
        val pkgFile = File(context.cacheDir, "math_${System.currentTimeMillis()}.iink")
        val pkg = engine.createPackage(pkgFile)
        try {
            val part = pkg.createPart("Raw Content")
            val editor = engine.createOffscreenEditor(scaleUnitsPerMm, scaleUnitsPerMm)
            try {
                editor.part = part
                editor.configuration.reset()
                editor.configuration.inject(RAW_CONTENT_MATH_PROFILE_JSON)

                val events = mutableListOf<PointerEvent>()
                for (stroke in strokes) {
                    if (stroke.isEmpty()) continue
                    stroke.forEachIndexed { i, p ->
                        val x = (p["x"] as Number).toFloat()
                        val y = (p["y"] as Number).toFloat()
                        val t = (p["t"] as Number).toLong()
                        val pressure = (p["p"] as Number).toFloat()
                        val type = when {
                            i == 0 -> PointerEventType.DOWN
                            i == stroke.size - 1 -> PointerEventType.UP
                            else -> PointerEventType.MOVE
                        }
                        events.add(PointerEvent(type, x, y, t, pressure, PointerType.PEN, 1))
                    }
                    if (stroke.size == 1) {
                        val p = stroke[0]
                        val x = (p["x"] as Number).toFloat()
                        val y = (p["y"] as Number).toFloat()
                        val t = (p["t"] as Number).toLong()
                        val pressure = (p["p"] as Number).toFloat()
                        events.add(PointerEvent(PointerEventType.UP, x, y, t, pressure, PointerType.PEN, 1))
                    }
                }
                if (events.isEmpty()) return ""

                val itemIds = editor.addStrokes(events.toTypedArray(), true)
                editor.waitForIdle()
                editor.setItemsType(itemIds, "Math", true)
                editor.waitForIdle()

                val supported = editor.getSupportedExportMimeTypes(itemIds)
                if (!supported.contains(MimeType.LATEX)) return ""
                return editor.export_(itemIds, MimeType.LATEX) ?: ""
            } finally {
                editor.close()
            }
        } finally {
            pkg.close()
            pkgFile.delete()
        }
    }

    companion object {
        // MyScript'in resmi interactive-ink-examples-wpf/configurations/
        // Raw Content/text_math_shape.json dosyasının birebir kopyası (bkz.
        // windows/myscript_helper/Program.cs'teki RawContentMathProfileJson).
        private const val RAW_CONTENT_MATH_PROFILE_JSON = """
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
        """
    }
}
