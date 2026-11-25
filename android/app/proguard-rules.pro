# MyScript iink native kütüphanesi (libiink.so) JNI_OnLoad içinde Java
# sınıflarını/metotlarını adlarıyla arar; R8 bunları yeniden adlandırırsa
# JNI_OnLoad JNI_ERR döndürür ve release build'de "UnsatisfiedLinkError"
# ile çöker (S-Pen ile matematik yazmaya başlanınca tetiklenir).
-keep class com.myscript.** { *; }
-keepclasseswithmembernames,includedescriptorclasses class * {
    native <methods>;
}
-dontwarn com.myscript.**

-keep class androidx.work.** { *; }
-keep class androidx.room.** { *; }
-keep class androidx.sqlite.** { *; }
# Hatırlatmalar (madde 2): manifest'ten referans verilen receiver'lar R8
# tarafından kullanılmıyor sanılıp temizlenmesin.
-keep class com.dexterous.flutterlocalnotifications.** { *; }
-keep class com.google.android.gms.internal.mlkit_vision_digital_ink.** { *; }

-dontwarn com.google.mlkit.vision.text.chinese.**
-dontwarn com.google.mlkit.vision.text.devanagari.**
-dontwarn com.google.mlkit.vision.text.japanese.**
-dontwarn com.google.mlkit.vision.text.korean.**
-keep class com.google.mlkit.** { *; }
-keep interface com.google.mlkit.** { *; }
-keep class com.google.android.gms.internal.mlkit_vision_digital_ink.** { *; }
-keep class com.google_mlkit_text_recognition.** { *; }
-keep class com.google_mlkit_commons.** { *; }
