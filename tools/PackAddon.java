import java.io.*;
import java.nio.file.*;
import java.util.*;
import java.util.zip.*;

/** Copies a jar without its .class files and adds the .dex files made from them: java PackAddon.java in.jar dexFolder out.jar */
class PackAddon {
    public static void main(String[] a) throws IOException {
        try (ZipFile in = new ZipFile(a[0]); ZipOutputStream out = new ZipOutputStream(new BufferedOutputStream(new FileOutputStream(a[2])))) {
            File[] dex = new File(a[1]).listFiles((d, n) -> n.endsWith(".dex"));
            Arrays.sort(dex);
            for (File f : dex) {
                out.putNextEntry(new ZipEntry(f.getName()));
                Files.copy(f.toPath(), out);
            }
            for (ZipEntry e : Collections.list(in.entries())) {
                if (e.isDirectory() || e.getName().endsWith(".class")) continue;
                out.putNextEntry(new ZipEntry(e.getName()));
                in.getInputStream(e).transferTo(out);
            }
        }
    }
}
