package bhaskar.aethershell.hub.config;

import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.stereotype.Component;

import java.io.IOException;
import java.io.UncheckedIOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.attribute.PosixFilePermissions;
import java.security.MessageDigest;
import java.security.SecureRandom;
import java.util.regex.Pattern;

/**
 * The key that the DS and the iOS app send with every request, as
 * {@code Authorization: Bearer <key>}.
 *
 * <p>It is read from the property {@code aethershell.key} if that is set, otherwise
 * from {@value #FILE_NAME} in the hub's working directory. If neither exists, a new
 * key is created and saved there, so it stays the same from one start to the next.
 *
 * <p>The DS connects over plain HTTP, so the key can be read by anyone who can see
 * that traffic. It keeps out callers who only know the tunnel's address.
 */
@Component
public class HubKey {

    public static final String FILE_NAME = "aethershell-key.txt";

    /** Lowercase letters and digits, without 0, 1, l and o, which look alike. */
    private static final String ALPHABET = "abcdefghijkmnpqrstuvwxyz23456789";
    static final int GENERATED_LENGTH = 12;

    /** What the DS and the iOS app accept: lowercase letters and digits. */
    private static final Pattern VALID = Pattern.compile("[a-z0-9]{8,64}");

    private static final String BEARER = "Bearer ";

    private final String value;
    private final byte[] valueBytes;

    @Autowired
    public HubKey(@Value("${aethershell.key:}") String configured) {
        this(configured, Path.of(System.getProperty("user.dir"), FILE_NAME));
    }

    HubKey(String configured, Path file) {
        if (configured != null && !configured.isBlank()) {
            value = check(configured.trim(), "The property aethershell.key");
        } else {
            value = loadOrCreate(file);
        }
        valueBytes = value.getBytes(StandardCharsets.US_ASCII);
    }

    public String value() {
        return value;
    }

    /** Whether an {@code Authorization} header carries this key. */
    public boolean matches(String authorization) {
        if (authorization == null) return false;
        String header = authorization.trim();
        if (!header.regionMatches(true, 0, BEARER, 0, BEARER.length())) return false;
        byte[] given = header.substring(BEARER.length()).trim().getBytes(StandardCharsets.UTF_8);
        return MessageDigest.isEqual(given, valueBytes);
    }

    private static String check(String key, String source) {
        if (!VALID.matcher(key).matches()) {
            throw new IllegalStateException(source + " must be 8 to 64 lowercase letters and digits.");
        }
        return key;
    }

    private static String loadOrCreate(Path file) {
        try {
            if (Files.exists(file)) {
                String key = Files.readString(file, StandardCharsets.UTF_8).trim();
                if (!key.isEmpty()) {
                    return check(key, file.toAbsolutePath() + " (delete it to create a new key)");
                }
                // Left empty by a start that stopped while writing it.
                Files.delete(file);
            }
            String key = generate();
            write(file, key);
            System.out.println("[KEY] Created a new key in " + file.toAbsolutePath()
                    + ". Enter it once on the DS and in the iPhone app.");
            return key;
        } catch (IOException e) {
            throw new UncheckedIOException("Could not read or create " + file.toAbsolutePath(), e);
        }
    }

    private static String generate() {
        SecureRandom random = new SecureRandom();
        StringBuilder key = new StringBuilder(GENERATED_LENGTH);
        for (int i = 0; i < GENERATED_LENGTH; i++) {
            key.append(ALPHABET.charAt(random.nextInt(ALPHABET.length())));
        }
        return key.toString();
    }

    /** Creates the file, readable only by its owner where the file system supports that. */
    private static void write(Path file, String key) throws IOException {
        Path created;
        try {
            created = Files.createFile(file, PosixFilePermissions.asFileAttribute(PosixFilePermissions.fromString("rw-------")));
        } catch (UnsupportedOperationException e) {
            created = Files.createFile(file); // Windows
        }
        Files.writeString(created, key + System.lineSeparator(), StandardCharsets.UTF_8);
    }
}
