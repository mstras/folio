# Folio for Android

Native Kotlin + Jetpack Compose Android app (`com.strasserco.folio`) supporting both standalone on-device mode (OPDS 1.2/2.0 & Audiobookshelf directly on your phone) and self-hosted Folio servers, with two-way handoff between modes.

## Build locally

Requires JDK 17+ (JDK 21 recommended) and Android SDK 35 (`ANDROID_HOME` set).

```bash
cd android
./gradlew testDebugUnitTest      # Run JUnit tests
./gradlew assembleDebug          # Debug APK for sideloading -> app/build/outputs/apk/debug/
./gradlew assembleRelease        # Release APK -> app/build/outputs/apk/release/
./gradlew bundleRelease          # Google Play Store AAB -> app/build/outputs/bundle/release/
```

## Signing for Google Play Store

Google Play requires a signed **Android App Bundle (`.aab`)** for store uploads.

1. Generate an upload keystore (keep it backed up and **never commit it**):
   ```bash
   keytool -genkeypair -v -keystore android/folio-upload.jks \
     -keyalg RSA -keysize 2048 -validity 10000 -alias folio
   ```
2. Copy `keystore.properties.example` to `android/keystore.properties` (gitignored) and fill in your passwords, **or** set GitHub Actions repository secrets (`FOLIO_KEYSTORE_BASE64`, `FOLIO_KEYSTORE_PASSWORD`, `FOLIO_KEY_ALIAS`, `FOLIO_KEY_PASSWORD`) so CI builds signed Play Store `.aab` and `.apk` artifacts automatically.
3. Upload `app/build/outputs/bundle/release/app-release.aab` in Google Play Console under **Testing → Internal testing** (or **Production**).
