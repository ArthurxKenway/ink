package app.ink.bridge

import java.io.Closeable
import java.io.File
import java.net.URL
import java.net.URLClassLoader

/**
 * How this platform runs an extension's code. This is the JVM's way: Dalvik code is converted
 * to a jar with dex2jar. Android has its own CodeLoader (android/bridge), which loads it as it is.
 */
object CodeLoader {
    /** Turns the Dalvik code in [input] (an APK or .cs3) into a file [open] can load. */
    fun prepare(input: File, output: File) = DexToJar.convert(input, output)

    /**
     * Loads [code], its own classes first. Names [shared] accepts come from [parent] first, so
     * types like AnimeSource, OkHttpClient and kotlin.* are the same classes on both sides.
     */
    fun open(code: File, parent: ClassLoader, shared: (String) -> Boolean): ClassLoader =
        ChildFirstClassLoader(arrayOf(code.toURI().toURL()), parent, shared)

    fun close(loader: ClassLoader?) {
        runCatching { (loader as? Closeable)?.close() }
    }

    /** Where add-ons are looked for besides the data folder: next to the bridge's own jar. */
    fun addonDirs(): List<File> = runCatching {
        val self = File(CodeLoader::class.java.protectionDomain.codeSource.location.toURI())
        if (self.isFile) listOf(File(self.parentFile, "addons")) else emptyList()
    }.getOrDefault(emptyList())
}

private class ChildFirstClassLoader(
    urls: Array<URL>,
    parent: ClassLoader,
    private val shared: (String) -> Boolean,
) : URLClassLoader(urls, parent) {
    override fun loadClass(name: String, resolve: Boolean): Class<*> {
        synchronized(getClassLoadingLock(name)) {
            findLoadedClass(name)?.let { return it }
            val c = if (shared(name)) {
                try {
                    parent.loadClass(name)
                } catch (_: ClassNotFoundException) {
                    findClass(name)
                }
            } else {
                try {
                    findClass(name)
                } catch (_: ClassNotFoundException) {
                    parent.loadClass(name)
                }
            }
            if (resolve) resolveClass(c)
            return c
        }
    }

    override fun getResource(name: String): URL? = findResource(name) ?: super.getResource(name)
}
