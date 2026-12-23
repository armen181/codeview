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
        // Device tests clear the app's settings: with
        // CODEVIEW_APP_ID_SUFFIX=.test they run in a copy of the app, next to
        // the one in use.
        System.getenv("CODEVIEW_APP_ID_SUFFIX")?.takeIf { it.isNotEmpty() }?.let {
            applicationIdSuffix = it
        }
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

    // Release APKs are signed with the app's key: locally the usual debug
    // keystore; in CI (release.yml) the same keystore restored from the
    // secret to the path in CODEVIEW_KEYSTORE. The path is explicit because
    // a build machine may keep its debug keystore elsewhere (GitHub's runner
    // did, and signed v1.0.0 with a key of its own).
    val ciKeystore = System.getenv("CODEVIEW_KEYSTORE")
    signingConfigs {
        if (!ciKeystore.isNullOrEmpty()) {
            create("app") {
                storeFile = file(ciKeystore)
                storePassword = "android"
                keyAlias = "androiddebugkey"
                keyPassword = "android"
            }
        }
    }

    buildTypes {
        release {
            signingConfig =
                signingConfigs.findByName("app") ?: signingConfigs.getByName("debug")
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

dependencies {
    // Plain JVM tests of the native side's logic (src/test), nothing in the
    // app itself: cd android && ./gradlew :app:testDebugUnitTest
    testImplementation("junit:junit:4.13.2")
}
