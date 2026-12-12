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
val okhttp = "5.4.0"
val serialization = "1.9.0"

dependencies {
    // --- Provided to extensions (same set the Aniyomi app exposes) ---
    implementation("org.jetbrains.kotlinx:kotlinx-coroutines-core:1.10.2")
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

    // --- Used by the bridge itself ---
    implementation("de.femtopedia.dex2jar:dex-translator:2.4.39")
    implementation("net.dongliu:apk-parser:2.6.10")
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
