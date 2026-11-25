import java.net.URI
import java.util.zip.ZipFile

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "com.example.inkflow"
    compileSdk = 37
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
        // flutter_local_notifications (hatırlatmalar, madde 2) bunu gerektiriyor.
        isCoreLibraryDesugaringEnabled = true
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "com.example.inkflow"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    buildTypes {
        release {
            // TODO: Add your own signing config for the release build.
            // Signing with the debug keys for now, so `flutter run --release` works.
            signingConfig = signingConfigs.getByName("debug")
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")
        }
    }

    aaptOptions {
        ignoreAssetsPattern = "!.svn:!.git:!.ds_store:!*.scc:!CVS:!thumbs.db:!picasa.ini:!*~"
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}

dependencies {
    implementation("androidx.work:work-runtime:2.9.0")
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")
    // El yazısından matematik tanıma (bkz. MyScriptMathEngine.kt). Windows
    // tarafında (windows/myscript_helper/) uçtan uca doğrulanan aynı sürüm/
    // mimari -- "Raw Content" part + SetItemsType("Math") + konfigürasyon
    // enjeksiyonu (bkz. proje hafızası: myscript_iink_windows_integration).
    implementation("com.myscript:iink:4.5.1")
}

// MyScript matematik tanıma için gereken conf/kaynak paketlerini indirir
// (bkz. windows/myscript_helper/getRecognitionAssets.ps1 ile aynı mantık --
// Windows'ta "Invalid Analyzer configuration" hatasından kaçınmak için TAM
// resmi paket seti gerekiyordu, bkz. proje hafızası). Android'de bu
// kaynaklar src/main/assets/{conf,resources} altına konur ve motor onları
// APK içinden "zip://<packageCodePath>!/assets/conf" ile okur (bkz.
// MyScriptMathEngine.kt).
val recognitionAssetsDir = file("src/main/assets")
val recognitionAssetsMarker = file("$recognitionAssetsDir/conf/math.conf")

tasks.register("downloadRecognitionAssets") {
    onlyIf { !recognitionAssetsMarker.exists() }
    doLast {
        val tmpDir = file("$buildDir/tmp-recognition-assets")
        tmpDir.mkdirs()
        val zips = listOf(
            "myscript-iink-recognition-math.zip",
            "myscript-iink-recognition-math2.zip",
            "myscript-iink-recognition-diagram.zip",
            "myscript-iink-recognition-raw-content.zip",
            "myscript-iink-recognition-raw-content2.zip",
            "myscript-iink-recognition-text-en_US.zip",
            "myscript-iink-handwriting-recognition.zip"
        )
        zips.forEach { zipName ->
            val url = URI("https://download.myscript.com/iink/recognitionAssets_iink_4.5/$zipName").toURL()
            val zipFile = file("$tmpDir/$zipName")
            println("[myscript] Downloading $url")
            url.openStream().use { input ->
                zipFile.outputStream().use { output -> input.copyTo(output) }
            }
            // ÖNEMLİ: zip'in içinde zaten üst düzey bir "recognition-assets/"
            // klasörü var (Windows tarafında da aynı yapı doğrulandı) -- bu
            // yüzden tmpDir'e OLDUĞU GİBİ açılır, aşağıda recognition-assets/
            // alt klasörleri asıl hedefe (src/main/assets/) kopyalanır.
            ZipFile(zipFile).use { zip ->
                zip.entries().asSequence().forEach { entry ->
                    val outFile = file("$tmpDir/${entry.name}")
                    if (entry.isDirectory) {
                        outFile.mkdirs()
                    } else {
                        outFile.parentFile.mkdirs()
                        zip.getInputStream(entry).use { input ->
                            outFile.outputStream().use { output -> input.copyTo(output) }
                        }
                    }
                }
            }
            zipFile.delete()
        }
        recognitionAssetsDir.mkdirs()
        file("$tmpDir/recognition-assets").listFiles()?.forEach { topLevel ->
            topLevel.copyRecursively(file("$recognitionAssetsDir/${topLevel.name}"), overwrite = true)
        }
        tmpDir.deleteRecursively()
        println("[myscript] Recognition assets ready.")
    }
}

tasks.named("preBuild") {
    dependsOn("downloadRecognitionAssets")
}
