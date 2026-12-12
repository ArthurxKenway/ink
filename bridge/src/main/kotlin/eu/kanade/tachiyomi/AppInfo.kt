package eu.kanade.tachiyomi

/** Extensions read this to adapt to the host app. Reported as a recent Aniyomi release. */
@Suppress("UNUSED")
object AppInfo {
    fun getVersionCode(): Int = 130

    fun getVersionName(): String = "0.18.1.0"

    fun getSupportedImageMimeTypes(): List<String> = listOf("image/jpeg", "image/png", "image/gif", "image/webp")
}
