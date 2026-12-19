// ink-cloudstream: runs Cloudstream plugins (.cs3) inside ink-bridge.
// Licensed GPL-3.0-or-later (see LICENSE), because it links the GPL-3.0 Cloudstream library.
// It is built and shipped as its own jar; ink-bridge only loads it if the user puts it in place.

import org.jetbrains.kotlin.gradle.dsl.JvmTarget

plugins {
    kotlin("jvm") version "2.4.21"
    id("com.gradleup.shadow") version "9.6.1"
}

group = "app.ink"
version = "0.1.0"

val cloudstream = "4.9.1"

dependencies {
    // Bundled into the add-on jar, with everything it needs (NiceHttp/OkHttp, Jackson,
    // jsoup, coroutines, NewPipeExtractor, ...); plugins are compiled against these.
    implementation("com.github.recloudstream.cloudstream:library-jvm:$cloudstream")
    // The library's pom lists these as runtime-only; the add-on's own code uses them directly.
    implementation("com.github.Blatzar:NiceHttp:0.4.18")
    implementation("com.squareup.okhttp3:okhttp:5.3.2")
    implementation("org.jetbrains.kotlinx:kotlinx-coroutines-core:1.11.0")
    implementation("org.jetbrains.kotlinx:kotlinx-serialization-json:1.11.0")

    // Provided by ink-bridge at runtime: the add-on interface and the Android compat layer.
    compileOnly("app.ink:ink-bridge")
}

kotlin {
    compilerOptions {
        jvmTarget.set(JvmTarget.JVM_17)
        freeCompilerArgs.addAll("-Xsuppress-version-warnings", "-nowarn")
    }
}

java {
    sourceCompatibility = JavaVersion.VERSION_17
    targetCompatibility = JavaVersion.VERSION_17
}

tasks.shadowJar {
    archiveFileName.set("ink-cloudstream.jar")
    archiveClassifier.set("")
    mergeServiceFiles()
    exclude("META-INF/*.SF", "META-INF/*.DSA", "META-INF/*.RSA", "META-INF/*.EC", "module-info.class", "META-INF/versions/*/module-info.class")
    // The Kotlin standard library comes from ink-bridge (the add-on class loader shares it).
    dependencies {
        exclude(dependency("org.jetbrains.kotlin:kotlin-stdlib"))
        exclude(dependency("org.jetbrains.kotlin:kotlin-stdlib-jdk7"))
        exclude(dependency("org.jetbrains.kotlin:kotlin-stdlib-jdk8"))
        exclude(dependency("org.jetbrains:annotations"))
    }
    from("LICENSE") { into("META-INF") }
    from("NOTICE.md") { into("META-INF") }
    manifest {
        attributes("Implementation-Title" to "ink-cloudstream", "Implementation-Version" to project.version)
    }
}

tasks.build {
    dependsOn(tasks.shadowJar)
}
