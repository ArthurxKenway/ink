// ink-bridge inside the Android app. It compiles the desktop bridge's own sources
// (../../bridge) against the real Android APIs; the files here replace the few parts that
// only make sense on a desktop JVM (dex2jar, the android.* stubs, the JDK's HTTP server).

plugins {
    id("com.android.library")
    id("org.jetbrains.kotlin.android")
    id("org.jetbrains.kotlin.plugin.serialization")
}

val desktop = rootProject.file("../bridge")

val sharedSources = tasks.register<Sync>("sharedBridgeSources") {
    from(File(desktop, "src/main/kotlin")) {
        exclude(
            "app/ink/bridge/Main.kt", "app/ink/bridge/DexToJar.kt", "app/ink/bridge/CodeLoader.kt",
            "eu/kanade/tachiyomi/network/AndroidCookieJar.kt",
            // Android has these itself (QuickJS comes from its Android library below).
            "android/**", "app/cash/**",
        )
        into("kotlin")
    }
    // The headless settings screen, which describes an extension's options to Ink.
    from(File(desktop, "src/main/java")) {
        include("androidx/preference/**")
        into("java")
    }
    into(layout.buildDirectory.dir("shared"))
}

android {
    namespace = "app.ink.bridge.android"
    compileSdk = 36
    defaultConfig { minSdk = 26 }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    sourceSets.getByName("main") {
        java.srcDir(layout.buildDirectory.dir("shared/java").get().asFile)
        java.srcDir(layout.buildDirectory.dir("shared/kotlin").get().asFile)
        resources.srcDir(File(desktop, "src/main/resources"))
    }
    lint { checkReleaseBuilds = false }
}

tasks.named("preBuild") { dependsOn(sharedSources) }

kotlin {
    compilerOptions {
        jvmTarget.set(org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17)
        freeCompilerArgs.addAll("-Xsuppress-version-warnings", "-nowarn")
        optIn.addAll(
            "kotlinx.serialization.ExperimentalSerializationApi",
            "kotlinx.coroutines.ExperimentalCoroutinesApi",
            "kotlinx.coroutines.DelicateCoroutinesApi",
        )
    }
}

// Same versions as ../../bridge/build.gradle.kts; see the notes there.
// okhttp-android 5.4+ needs compileSdk 37, which the Android Gradle plugin in use does not support yet.
val okhttp = "5.3.2"
val serialization = "1.11.0"
val ktor = "3.6.0"

configurations.configureEach {
    resolutionStrategy.eachDependency {
        if (requested.group == "com.squareup.okhttp3") useVersion(okhttp)
    }
}

val ireaderApi: Configuration by configurations.creating { isTransitive = false }
val ireaderApiJar = tasks.register<Jar>("ireaderApiJar") {
    archiveFileName.set("ireader-source-api.jar")
    destinationDirectory.set(layout.buildDirectory.dir("ireader"))
    from({ ireaderApi.map { zipTree(it) } }) {
        include("ireader/**", "META-INF/*.kotlin_module")
        exclude(
            "ireader/core/http/cloudflare/**", "ireader/core/http/fingerprint/**",
            "ireader/core/http/BrowserEngine.class", "ireader/core/http/BrowserEngine$*",
            "ireader/core/http/EnhancedHttpClients*", "ireader/core/http/FetchConfig*",
            "ireader/core/http/HttpClients.class", "ireader/core/http/HttpClients$*",
            "ireader/core/http/HttpClientsFactory*", "ireader/core/source/CloudflareHttpSource*",
            "ireader/core/http/WebViewManger*", "ireader/core/http/WebViewFlareSolverr*",
        )
    }
}

dependencies {
    implementation("org.jetbrains.kotlinx:kotlinx-coroutines-android:1.11.0")
    implementation("org.jetbrains.kotlinx:kotlinx-serialization-json:$serialization")
    implementation("org.jetbrains.kotlinx:kotlinx-serialization-json-okio:$serialization")
    implementation("org.jetbrains.kotlinx:kotlinx-serialization-protobuf:$serialization")
    implementation("com.squareup.okhttp3:okhttp:$okhttp")
    implementation("com.squareup.okhttp3:logging-interceptor:$okhttp")
    implementation("com.squareup.okhttp3:okhttp-brotli:$okhttp")
    implementation("com.squareup.okhttp3:okhttp-dnsoverhttps:$okhttp")
    implementation("com.squareup.okhttp3:okhttp-zstd:$okhttp")
    implementation("org.jsoup:jsoup:1.22.2")
    implementation("io.reactivex:rxjava:1.3.8")
    implementation("uy.kohesive.injekt:injekt-core:1.16.1")
    implementation("org.nanohttpd:nanohttpd:2.3.1")
    implementation("app.cash.quickjs:quickjs-android:0.9.2")

    ireaderApi("io.github.ireaderorg:source-api-desktop:1.5.3")
    implementation(files(ireaderApiJar))
    implementation("org.jetbrains.kotlin:kotlin-stdlib:2.5.0")
    implementation("io.ktor:ktor-client-core:$ktor")
    implementation("io.ktor:ktor-client-okhttp:$ktor")
    implementation("io.ktor:ktor-client-content-negotiation:$ktor")
    implementation("io.ktor:ktor-serialization-kotlinx-json:$ktor")
    implementation("io.ktor:ktor-serialization-gson:$ktor")
    implementation("org.jetbrains.kotlinx:kotlinx-datetime:0.8.0")
    implementation("com.fleeksoft.ksoup:ksoup:0.2.6")
    implementation("com.fleeksoft.ksoup:ksoup-network:0.2.6")
    implementation("co.touchlab:kermit:2.2.0")
    implementation("io.insert-koin:koin-core:4.2.2")

    implementation("net.dongliu:apk-parser:2.6.10")
    implementation("org.luaj:luaj-jse:3.0.1")
}
