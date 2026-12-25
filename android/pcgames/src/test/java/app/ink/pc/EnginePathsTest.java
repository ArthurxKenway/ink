package app.ink.pc;

import static org.junit.Assert.assertArrayEquals;
import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertNull;

import org.junit.Test;

import java.io.ByteArrayInputStream;
import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.nio.charset.StandardCharsets;
import java.util.Arrays;
import java.util.List;
import java.util.Random;

public class EnginePathsTest {
    private static byte[] b(String s) {
        return s.getBytes(StandardCharsets.ISO_8859_1);
    }

    /** A stream that hands out odd-sized pieces, like a decompressor does. */
    private static InputStream pieces(byte[] data, Random random) {
        return new ByteArrayInputStream(data) {
            @Override
            public synchronized int read(byte[] to, int off, int len) {
                return super.read(to, off, Math.min(len, 1 + random.nextInt(40)));
            }
        };
    }

    @Test
    public void sameLengthSoNothingMovesInsideAProgram() {
        assertEquals(EnginePaths.THEIRS.length(), EnginePaths.OURS.length());
    }

    @Test
    public void correctsEveryPathWhereverTheReadsFall() throws IOException {
        Random random = new Random(7);
        for (int round = 0; round < 300; round++) {
            StringBuilder in = new StringBuilder();
            for (int i = 0; i < 40; i++) {
                switch (random.nextInt(4)) {
                    case 0 -> in.append(EnginePaths.THEIRS).append("files/rootfs");
                    case 1 -> in.append("/data/data/com.winlato");
                    case 2 -> in.append("/data/data/").append((char)random.nextInt(256));
                    default -> in.append("winlator_bus_\0");
                }
            }
            byte[] data = b(in.toString());
            ByteArrayOutputStream out = new ByteArrayOutputStream();
            EnginePaths.copy(pieces(data, random), out);
            assertArrayEquals(b(in.toString().replace(EnginePaths.THEIRS, EnginePaths.OURS)), out.toByteArray());
        }
    }

    @Test
    public void worksAcrossTheWholeBuffer() throws IOException {
        for (int at = 256 * 1024 - 26; at < 256 * 1024 + 2; at++) {
            byte[] data = new byte[600_000];
            Arrays.fill(data, (byte)'/');
            byte[] theirs = b(EnginePaths.THEIRS);
            System.arraycopy(theirs, 0, data, at, theirs.length);
            ByteArrayOutputStream out = new ByteArrayOutputStream();
            EnginePaths.copy(new ByteArrayInputStream(data), out);
            System.arraycopy(b(EnginePaths.OURS), 0, data, at, theirs.length);
            assertArrayEquals(data, out.toByteArray());
        }
    }

    @Test
    public void windowsPaths() {
        List<String[]> drives = Arrays.asList(new String[]{"D", "/storage/emulated/0/Download"}, new String[]{"E", "/storage/emulated/0"});
        assertEquals("D:\\My Game\\a.exe", PcEngine.dosPath("/storage/emulated/0/Download/My Game/a.exe", drives));
        assertEquals("E:\\Games\\a.exe", PcEngine.dosPath("/storage/emulated/0/Games/a.exe", drives));
        assertEquals("C:\\Program Files\\X\\a.exe", PcEngine.dosPath("/data/user/0/app.ink.ink/files/rootfs/home/xuser-2/.wine/drive_c/Program Files/X/a.exe", drives));
        assertNull(PcEngine.dosPath("/storage/AAAA-BBBB/a.exe", drives));
    }
}
