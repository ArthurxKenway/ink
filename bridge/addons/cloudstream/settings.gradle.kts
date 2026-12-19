pluginManagement {
    repositories {
        gradlePluginPortal()
        mavenCentral()
    }
}

dependencyResolutionManagement {
    repositories {
        mavenCentral()
        // androidx.annotation (annotations only, which the library declares as a runtime dependency).
        google { content { includeGroupByRegex("androidx\\..*") } }
        // The Cloudstream library and NiceHttp / NewPipeExtractor are published there.
        maven("https://jitpack.io")
    }
}

rootProject.name = "ink-cloudstream"

// Compiles against the add-on interface and Android compat classes of the bridge next door.
includeBuild("../..")
