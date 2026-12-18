plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "com.codeview.codeview"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "com.codeview.codeview"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = 24
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        // Real devices only (arm64/v7a): drops the x86_64 emulator builds of
        // the VPN engine, keeping the APK size sane.
        ndk {
            abiFilters += listOf("arm64-v8a", "armeabi-v7a")
        }
    }

    buildTypes {
        release {
            // TODO: Add your own signing config for the release build.
            // Signing with the debug keys for now, so `flutter run --release` works.
            signingConfig = signingConfigs.getByName("debug")
        }
    }

    // The app only uses OpenVPN, but the plugin instantiates the
    // WireGuard GoBackend at registration, which loads libgojni — so the
    // WireGuard core must stay. Only the optional extras (tun2socks,
    // wg-quick userspace tool) are dropped. pickFirsts resolves the
    // duplicate wg libs (plugin jniLibs vs the tunnel AAR).
    packaging {
        jniLibs {
            // The OpenVPN engine EXECs libovpnexec.so from disk; with the
            // default extractNativeLibs=false the libs stay compressed in
            // the APK and the exec fails with "No such file or directory".
            useLegacyPackaging = true
            pickFirsts += listOf(
                "**/libwg.so",
                "**/libwg-go.so",
                "**/libwg-quick.so",
            )
            excludes += listOf(
                "**/libwg-quick.so",
                "**/libtun2socks.so",
            )
        }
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
