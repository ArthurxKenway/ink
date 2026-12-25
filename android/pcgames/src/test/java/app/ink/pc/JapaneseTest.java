package app.ink.pc;

import static org.junit.Assert.assertFalse;
import static org.junit.Assert.assertTrue;

import org.junit.Test;

public class JapaneseTest {
    @Test
    public void goesByTheNamesOfTheGameAndTheFilesBesideIt() {
        assertTrue(PcEngine.looksJapanese("/sdcard/Games/Trip/夏の旅.exe", null));
        assertTrue(PcEngine.looksJapanese("/sdcard/Games/Trip/game.exe", new String[]{"data.bin", "はじめに.txt"}));
        assertFalse(PcEngine.looksJapanese("/sdcard/Games/Trip/game.exe", new String[]{"readme.txt", "说明.txt"}));
        assertFalse(PcEngine.looksJapanese("/sdcard/Games/Trip/game.exe", null));
    }
}
