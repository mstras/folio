# Kotlinx Serialization
-keepattributes *Annotation*, InnerClasses
-dontnote kotlinx.serialization.AnnotationsKt
-keepclassmembers class kotlinx.serialization.json.** {
    *** Companion;
}
-keepclasseswithmembers class kotlinx.serialization.json.** {
    kotlinx.serialization.KSerializer serializer(...);
}
-keep,includedescriptorclasses class com.strasserco.folio.data.**$$serializer { *; }
-keepclassmembers class com.strasserco.folio.data.** {
    *** Companion;
}
-keepclasseswithmembers class com.strasserco.folio.data.** {
    kotlinx.serialization.KSerializer serializer(...);
}

# Android WebView JS bridge
-keepclassmembers class * {
    @android.webkit.JavascriptInterface <methods>;
}

# OkHttp
-dontwarn okhttp3.**
-dontwarn okio.**
