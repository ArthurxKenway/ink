import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
    // Python inside the app, to run yt-dlp for the Music tab.
    id("com.chaquo.python")
}

// Your release key: android/key.properties, which is never committed. See docs/android-release.md.
val key = Properties().apply {
    val f = rootProject.file("key.properties")
    if (f.isFile) f.inputStream().use { load(it) }
}

// 64-bit only (Python has no 32-bit build any more): phones are arm64-v8a, emulators x86_64.
// `flutter build apk --target-platform android-arm64` builds just the one.
val abis = (findProperty("target-platform") as String? ?: "android-arm64,android-x64").split(',')
    .mapNotNull { mapOf("android-arm64" to "arm64-v8a", "android-x64" to "x86_64")[it.trim()] }

android {
    namespace = "app.ink.ink"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "app.ink.ink"
        minSdk = 26
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        ndk { abiFilters += abis }
    }

    signingConfigs {
        if (key.containsKey("storeFile")) {
            create("release") {
                storeFile = rootProject.file(key.getProperty("storeFile"))
                storePassword = key.getProperty("storePassword")
                keyAlias = key.getProperty("keyAlias")
                keyPassword = key.getProperty("keyPassword")
            }
        }
    }

    buildTypes {
        release {
            // Without your key the APK is signed with this computer's debug key: fine for trying
            // it, but a copy signed with another key can't update it.
            signingConfig = signingConfigs.findByName("release") ?: signingConfigs.getByName("debug")
            // Extensions are compiled against these libraries and look their classes up by
            // name, so nothing may be renamed or removed.
            isMinifyEnabled = false
            isShrinkResources = false
        }
    }

    packaging {
        jniLibs {
            // Android only runs programs it has unpacked itself: the torrent, download and PC game engines.
            useLegacyPackaging = true
            keepDebugSymbols += listOf("**/libtorrserver.so", "**/libaria2c.so", "**/libinkld.so", "**/libinkexec.so")
            // The PC engine and media_kit both bring the C++ runtime.
            pickFirsts += "**/libc++_shared.so"
        }
        resources {
            excludes += listOf(
                "META-INF/DEPENDENCIES", "META-INF/LICENSE*", "META-INF/NOTICE*", "META-INF/*.md",
                "META-INF/INDEX.LIST", "META-INF/io.netty.versions.properties", "META-INF/versions/9/OSGI-INF/MANIFEST.MF",
            )
        }
    }
    lint { checkReleaseBuilds = false }
}

chaquopy {
    defaultConfig {
        version = "3.13"
        // Keep .py files as they are, so building needs no matching Python on this computer.
        pyc {
            src = false
            pip = false
            stdlib = true
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

// The same okhttp as :bridge; newer ones need compileSdk 37.
configurations.configureEach {
    resolutionStrategy.eachDependency {
        if (requested.group == "com.squareup.okhttp3") useVersion("5.3.2")
    }
}

dependencies {
    implementation(project(":bridge"))
    implementation(project(":pcgames"))
    implementation("androidx.core:core:1.17.0")
    implementation("androidx.webkit:webkit:1.14.0")
}

flutter {
    source = "../.."
}
