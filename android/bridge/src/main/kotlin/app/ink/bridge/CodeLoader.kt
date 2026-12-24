package app.ink.bridge

import dalvik.system.DexClassLoader
import java.io.File
import java.net.URL
import java.util.zip.ZipFile

/** Android's CodeLoader: extensions are Android code already, so they load as they are. */
object CodeLoader {
    fun prepare(input: File, output: File) {
        ZipFile(input).use { requireNotNull(it.getEntry("classes.dex")) { "there is no classes.dex in it" } }
        input.copyTo(output, overwrite = true)
        // Android 14 and later refuse to load code from a file that can still be written to.
        output.setReadOnly()
    }

    fun open(code: File, parent: ClassLoader, shared: (String) -> Boolean): ClassLoader {
        if (code.canWrite()) code.setReadOnly()
        return ChildFirstDexLoader(code.absolutePath, parent, shared)
    }

    fun close(loader: ClassLoader?) = Unit

    fun addonDirs(): List<File> = emptyList()
}

private class ChildFirstDexLoader(
    path: String,
    parent: ClassLoader,
    private val shared: (String) -> Boolean,
) : DexClassLoader(path, null, null, parent) {
    override fun loadClass(name: String, resolve: Boolean): Class<*> {
        findLoadedClass(name)?.let { return it }
        return if (shared(name)) {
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
    }

    override fun getResource(name: String): URL? = findResource(name) ?: super.getResource(name)
}
