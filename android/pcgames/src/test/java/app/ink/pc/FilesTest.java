package app.ink.pc;

import static org.junit.Assert.assertEquals;

import com.winlator.core.FileUtils;

import org.junit.Test;

import java.io.File;

public class FilesTest {
    @Test
    public void aMissingFileReadsAsEmpty() {
        // Before the first setup there is no version file, and Ink asks for it all the same.
        assertEquals("", FileUtils.readString(new File("no/such/file")));
    }
}
