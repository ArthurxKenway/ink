// The engine that runs Windows games: Winlator 11.3's Android side, trimmed to what Ink uses.
// Where it comes from and what was changed is in NOTICE.md.

plugins {
    id("com.android.library")
}

// The engine only exists for 64-bit ARM. Building Ink for other processors leaves its native
// parts out, and the PC games screen says why it can't run there.
val arm = (findProperty("target-platform") as String? ?: "android-arm64,android-x64").contains("android-arm64")

android {
    namespace = "com.winlator"
    compileSdk = 36
    ndkVersion = "28.2.13676358"
    defaultConfig {
        minSdk = 26
        ndk { abiFilters += "arm64-v8a" }
    }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    if (arm) {
        externalNativeBuild {
            cmake {
                version = "3.22.1"
                path = file("src/main/cpp/CMakeLists.txt")
            }
        }
    }
    packaging {
        jniLibs {
            useLegacyPackaging = true
            keepDebugSymbols += listOf("**/libinkld.so", "**/libinkexec.so")
        }
    }
    lint { checkReleaseBuilds = false }
}

dependencies {
    implementation("androidx.appcompat:appcompat:1.7.1")
    implementation("com.google.android.material:material:1.12.0")
    implementation("com.github.luben:zstd-jni:1.5.7-6@aar")
    implementation("org.tukaani:xz:1.12")
    implementation("org.apache.commons:commons-compress:1.28.0")
    testImplementation("junit:junit:4.13.2")
}
