package bhaskar.aethershell.hub.config;

import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.io.TempDir;

import java.nio.file.FileSystems;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.attribute.PosixFilePermissions;

import static org.assertj.core.api.Assertions.assertThat;
import static org.assertj.core.api.Assertions.assertThatThrownBy;

class HubKeyTest {

    @TempDir
    Path dir;

    private Path file() {
        return dir.resolve(HubKey.FILE_NAME);
    }

    @Test
    void aNewKeyIsCreatedSavedAndKept() throws Exception {
        HubKey first = new HubKey("", file());
        assertThat(first.value()).hasSize(HubKey.GENERATED_LENGTH).matches("[a-km-np-z2-9]+");
        assertThat(Files.readString(file()).trim()).isEqualTo(first.value());
        assertThat(new HubKey("", file()).value()).isEqualTo(first.value());
        if (FileSystems.getDefault().supportedFileAttributeViews().contains("posix")) {
            assertThat(PosixFilePermissions.toString(Files.getPosixFilePermissions(file()))).isEqualTo("rw-------");
        }
    }

    @Test
    void twoNewKeysDiffer() {
        assertThat(new HubKey("", dir.resolve("a")).value()).isNotEqualTo(new HubKey("", dir.resolve("b")).value());
    }

    @Test
    void theFileMayHoldAnyValidKey() throws Exception {
        Files.writeString(file(), "  mykey2024abc\r\n");
        assertThat(new HubKey("", file()).value()).isEqualTo("mykey2024abc");
    }

    @Test
    void anEmptyFileIsReplacedWithANewKey() throws Exception {
        Files.writeString(file(), "\n");
        String key = new HubKey("", file()).value();
        assertThat(key).hasSize(HubKey.GENERATED_LENGTH);
        assertThat(Files.readString(file()).trim()).isEqualTo(key);
    }

    @Test
    void anInvalidFileStopsTheHubAndIsLeftAlone() throws Exception {
        for (String bad : new String[]{"short", "Has-Capitals1", "has space 123", "x".repeat(65)}) {
            Files.writeString(file(), bad);
            assertThatThrownBy(() -> new HubKey("", file()))
                    .isInstanceOf(IllegalStateException.class).hasMessageContaining("delete it");
            assertThat(Files.readString(file())).isEqualTo(bad);
        }
    }

    @Test
    void thePropertyTakesPrecedenceAndCreatesNoFile() {
        assertThat(new HubKey(" fromproperty1 ", file()).value()).isEqualTo("fromproperty1");
        assertThat(file()).doesNotExist();
        assertThatThrownBy(() -> new HubKey("NOPE", file())).isInstanceOf(IllegalStateException.class)
                .hasMessageContaining("aethershell.key");
    }

    @Test
    void matchesOnlyABearerHeaderWithTheKey() {
        HubKey key = new HubKey("abcdefgh2345", file());
        assertThat(key.matches("Bearer abcdefgh2345")).isTrue();
        assertThat(key.matches("BEARER abcdefgh2345")).isTrue();
        assertThat(key.matches(null)).isFalse();
        assertThat(key.matches("")).isFalse();
        assertThat(key.matches("Bearer")).isFalse();
        assertThat(key.matches("Bearer abcdefgh234")).isFalse();
        assertThat(key.matches("Bearerabcdefgh2345")).isFalse();
        assertThat(key.matches("Bearer abcdefgh2345é")).isFalse();
    }
}
