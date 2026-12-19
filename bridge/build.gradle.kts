import org.jetbrains.kotlin.gradle.dsl.JvmTarget

plugins {
    kotlin("jvm") version "2.4.21"
    kotlin("plugin.serialization") version "2.4.21"
    id("com.gradleup.shadow") version "9.6.1"
    application
}

group = "app.ink"
version = "0.1.0"

// Versions follow what the Aniyomi app itself ships, because extensions are
// compiled against these APIs and expect the app to provide them at runtime.
val okhttp = "5.5.0"
val serialization = "1.11.0"
val ktor = "3.6.0"

// IReader's source-api (MPL-2.0), the desktop build, as IReader's own desktop app uses it.
// Its pom names an unpublished android-compat module, so its dependencies are listed below
// instead of resolved transitively; and only its ireader.* classes are kept (see ireaderApiJar).
val ireaderApi: Configuration by configurations.creating { isTransitive = false }

val ireaderApiJar = tasks.register<Jar>("ireaderApiJar") {
    archiveFileName.set("ireader-source-api.jar")
    destinationDirectory.set(layout.buildDirectory.dir("ireader"))
    from({ ireaderApi.map { zipTree(it) } }) {
        // The jar also carries IReader's own copies of Mihon / Tachiyomi classes, which would
        // clash with the bridge's. Its Cloudflare-bypass, FlareSolverr and fingerprint-evasion
        // code is left out too: Ink never works around bot checks.
        include("ireader/**", "META-INF/*.kotlin_module")
        // The classes that use that code go too. HttpClients (Ink provides HttpClientsInterface
        // itself) and BrowserEngine (Ink's own, in src/main/kotlin/ireader) are replaced.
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
    // --- Provided to extensions (same set the Aniyomi app exposes) ---
    implementation("org.jetbrains.kotlinx:kotlinx-coroutines-core:1.11.0")
    implementation("org.jetbrains.kotlinx:kotlinx-serialization-json:$serialization")
    implementation("org.jetbrains.kotlinx:kotlinx-serialization-json-okio:$serialization")
    implementation("org.jetbrains.kotlinx:kotlinx-serialization-protobuf:$serialization")
    implementation("com.squareup.okhttp3:okhttp:$okhttp")
    implementation("com.squareup.okhttp3:logging-interceptor:$okhttp")
    implementation("com.squareup.okhttp3:okhttp-brotli:$okhttp")
    implementation("com.squareup.okhttp3:okhttp-dnsoverhttps:$okhttp")
    implementation("org.jsoup:jsoup:1.22.2")
    implementation("io.reactivex:rxjava:1.3.8")
    implementation("uy.kohesive.injekt:injekt-core:1.16.1")
    implementation("org.nanohttpd:nanohttpd:2.3.1")
    implementation("org.json:json:20260814") // org.json is part of the Android platform
    implementation("org.mozilla:rhino:1.9.2") // backs the app.cash.quickjs shim

    // --- Provided to IReader novel extensions (what IReader's desktop app ships) ---
    ireaderApi("io.github.ireaderorg:source-api-desktop:1.5.3")
    implementation(files(ireaderApiJar))
    implementation("org.jetbrains.kotlin:kotlin-stdlib:2.5.0") // IReader extensions build with Kotlin 2.5
    implementation("io.ktor:ktor-client-core:$ktor")
    implementation("io.ktor:ktor-client-okhttp:$ktor")
    implementation("io.ktor:ktor-client-content-negotiation:$ktor")
    implementation("io.ktor:ktor-serialization-kotlinx-json:$ktor")
    implementation("io.ktor:ktor-serialization-gson:$ktor")
    implementation("com.squareup.okhttp3:okhttp-zstd:$okhttp")
    implementation("org.jetbrains.kotlinx:kotlinx-datetime:0.8.0")
    implementation("com.fleeksoft.ksoup:ksoup:0.2.6")
    implementation("com.fleeksoft.ksoup:ksoup-network:0.2.6")
    implementation("co.touchlab:kermit:2.2.0")
    implementation("io.insert-koin:koin-core:4.2.2")

    // --- Used by the bridge itself ---
    implementation("de.femtopedia.dex2jar:dex-translator:2.4.39")
    implementation("net.dongliu:apk-parser:2.6.10")
    implementation("org.luaj:luaj-jse:3.0.1") // runs Shosetsu novel extensions (Lua)
}

kotlin {
    compilerOptions {
        jvmTarget.set(JvmTarget.JVM_17)
        // Kotlin 2.2+ defaults to -jvm-default=enable: interface bodies become JVM default
        // methods *and* DefaultImpls bridges are kept, so extensions compiled either way link.
        freeCompilerArgs.addAll("-Xsuppress-version-warnings", "-nowarn")
        optIn.addAll(
            "kotlinx.serialization.ExperimentalSerializationApi",
            "kotlinx.coroutines.ExperimentalCoroutinesApi",
            "kotlinx.coroutines.DelicateCoroutinesApi",
        )
    }
}

// Builds with any JDK 17+; the output always targets Java 17.
java {
    sourceCompatibility = JavaVersion.VERSION_17
    targetCompatibility = JavaVersion.VERSION_17
}

tasks.withType<JavaCompile>().configureEach {
    options.release.set(17)
    options.encoding = "UTF-8"
}

application {
    mainClass.set("app.ink.bridge.MainKt")
}

tasks.shadowJar {
    archiveFileName.set("ink-bridge.jar")
    mergeServiceFiles()
    // Signature files from dependencies would make the merged jar fail verification.
    exclude("META-INF/*.SF", "META-INF/*.DSA", "META-INF/*.RSA", "META-INF/*.EC")
    manifest {
        attributes(
            "Main-Class" to "app.ink.bridge.MainKt",
            "Implementation-Version" to project.version,
        )
    }
}

tasks.build {
    dependsOn(tasks.shadowJar)
}
