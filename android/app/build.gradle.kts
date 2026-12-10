plugins {
    id("com.android.application")
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "media.vertixx.ascii_music"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    kotlinOptions {
        jvmTarget = JavaVersion.VERSION_17.toString()
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "media.vertixx.ascii_music"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    // The online engine's Python is stored as native libraries that must be unpacked on install.
    packaging {
        jniLibs {
            useLegacyPackaging = true
            // Flutter does not build for 32-bit x86, so a copy of Python for it would be dead weight.
            excludes += "lib/x86/**"
        }
    }

    buildTypes {
        release {
            // TODO: Add your own signing config for the release build.
            // Signing with the debug keys for now, so `flutter run --release` works.
            signingConfig = signingConfigs.getByName("debug")
            // Code shrinking renames classes the online engine looks up by name, which breaks it.
            isMinifyEnabled = false
            isShrinkResources = false
        }
    }
}

dependencies {
    // yt-dlp with its own Python, for online mode on phones (the same engine Lumora uses).
    implementation("io.github.junkfood02.youtubedl-android:library:0.18.1")
}

flutter {
    source = "../.."
}
