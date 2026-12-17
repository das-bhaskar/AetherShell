package bhaskar.aethershell.hub.service;

import com.google.zxing.BarcodeFormat;
import com.google.zxing.EncodeHintType;
import com.google.zxing.MultiFormatWriter;
import com.google.zxing.common.BitMatrix;
import com.google.zxing.qrcode.decoder.ErrorCorrectionLevel;
import bhaskar.aethershell.hub.config.HubKey;
import jakarta.annotation.PostConstruct;
import jakarta.annotation.PreDestroy;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.stereotype.Component;

import java.io.BufferedReader;
import java.io.File;
import java.io.InputStreamReader;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.EnumMap;
import java.util.List;
import java.util.Map;
import java.util.concurrent.TimeUnit;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/**
 * Starts the two tunnels (cloudflared for the iPhone, ngrok for the DS), prints
 * the DS configuration and the iPhone QR code when each reports its address, and
 * stops both when the hub shuts down.
 */
@Component
public class TunnelManager {

    private static final long STOP_GRACE_SECONDS = 5;

    private final List<Process> processes = new ArrayList<>();
    private final boolean enabled;
    private final HubKey key;
    private boolean stopped = false;

    /**
     * @param enabled {@code aethershell.tunnels.enabled}; the tests set it to false
     *                so that starting the application never opens public tunnels.
     * @param key     printed for the DS, and put in the iPhone's QR code
     */
    public TunnelManager(@Value("${aethershell.tunnels.enabled:true}") boolean enabled, HubKey key) {
        this.enabled = enabled;
        this.key = key;
    }

    @PostConstruct
    public void start() {
        System.out.println("\n--- AETHERSHELL HUB STARTING ---");
        if (!enabled) {
            System.out.println("Tunnels are off (aethershell.tunnels.enabled=false).");
            return;
        }

        // Backstop for shutdowns that skip the application context's own cleanup.
        Runtime.getRuntime().addShutdownHook(new Thread(this::stop, "tunnel-shutdown"));

        // Launch Tunnels (Handles local binaries or system brew)
        startTunnel("cloudflared", "tunnel", "--url", "http://localhost:8443");
        startTunnel("ngrok", "http", "8080", "--scheme", "http", "--log=stdout");
    }

    /** Stops every tunnel this hub started. Safe to call more than once. */
    @PreDestroy
    public void stop() {
        List<Process> toStop;
        synchronized (this) {
            stopped = true;
            toStop = new ArrayList<>(processes);
            processes.clear();
        }
        for (Process process : toStop) {
            terminate(process);
        }
    }

    /** Records a started tunnel, or stops it at once if the hub is already shutting down. */
    private boolean register(Process process) {
        synchronized (this) {
            if (!stopped) {
                processes.add(process);
                return true;
            }
        }
        terminate(process);
        return false;
    }

    private static void terminate(Process process) {
        process.descendants().forEach(ProcessHandle::destroy);
        process.destroy();
        try {
            if (!process.waitFor(STOP_GRACE_SECONDS, TimeUnit.SECONDS)) {
                process.descendants().forEach(ProcessHandle::destroyForcibly);
                process.destroyForcibly();
            }
        } catch (InterruptedException e) {
            process.destroyForcibly();
            Thread.currentThread().interrupt();
        }
    }

    private void startTunnel(String binName, String... args) {
        Thread thread = new Thread(() -> {
            try {
                // Portable logic: use ./bin if present (User mode), else use system bin (Dev mode)
                File localBin = new File(System.getProperty("user.dir") + "/" + binName);
                String commandToRun = localBin.exists() ? "./" + binName : binName;

                List<String> command = new ArrayList<>();
                command.add(commandToRun);
                command.addAll(Arrays.asList(args));

                ProcessBuilder pb = new ProcessBuilder(command);
                pb.redirectErrorStream(true);
                Process process = pb.start();
                if (!register(process)) return;

                BufferedReader reader = new BufferedReader(new InputStreamReader(process.getInputStream()));
                String line;

                // Matches http or https for Cloudflare and Ngrok.
                // ngrok free-plan dev domains use ngrok-free.app or (newer accounts) ngrok-free.dev.
                Pattern pattern = Pattern.compile("http(s)?://[a-zA-Z0-9.-]+\\.(trycloudflare\\.com|ngrok-free\\.(?:app|dev))");

                while ((line = reader.readLine()) != null) {
                    Matcher matcher = pattern.matcher(line);
                    if (matcher.find()) {
                        String url = matcher.group();
                        if (url.contains("cloudflare")) {
                            printQRCode(url);
                        } else if (url.contains("ngrok")) {
                            printDsConfig(url);
                        }
                    }
                }
            } catch (Exception e) {
                synchronized (this) {
                    if (stopped) return; // the stream closes when the tunnel is stopped
                }
                System.err.println("[ERROR] " + binName + " Tunnel Failed: " + e.getMessage());
            }
        }, "tunnel-" + binName);
        thread.setDaemon(true);
        thread.start();
    }

    private void printQRCode(String url) {
        try {
            // Extraction logic for iPhone scan
            String id = url.replace("https://", "").replace(".trycloudflare.com", "");
            // The iOS app reads the tunnel ID and the key from "<id>#<key>".
            String code = id + "#" + key.value();
            Map<EncodeHintType, Object> hints = new EnumMap<>(EncodeHintType.class);
            hints.put(EncodeHintType.CHARACTER_SET, "UTF-8");
            hints.put(EncodeHintType.ERROR_CORRECTION, ErrorCorrectionLevel.L);
            hints.put(EncodeHintType.MARGIN, 1);

            BitMatrix matrix = new MultiFormatWriter().encode(code, BarcodeFormat.QR_CODE, 0, 0, hints);

            System.out.println("\n[ SCAN FOR IPHONE ]");
            for (int y = 0; y < matrix.getHeight(); y++) {
                StringBuilder sb = new StringBuilder("    ");
                for (int x = 0; x < matrix.getWidth(); x++) {
                    sb.append(matrix.get(x, y) ? "██" : "  ");
                }
                System.out.println(sb.toString());
            }
            System.out.println("    ID: " + id);
            System.out.println("    KEY: " + key.value());
            System.out.println("    URL: " + url);
        } catch (Exception e) {
            System.err.println("QR Print Error: " + e.getMessage());
        }
    }

    private void printDsConfig(String url) {
        String cleanUrl = url.replace("http://", "").replace("https://", "");
        System.out.println("\n[ NDS SD CARD: config.txt PLEASE PASTE AS IS]");
        System.out.println("--------------------------------");
        System.out.println("SERVER_HOST=" + cleanUrl);
        System.out.println("SERVER_PORT=80");
        System.out.println("SERVER_KEY=" + key.value());
        System.out.println("--------------------------------");
        System.out.println("Or, on the DS, press SELECT and type: " + cleanUrl.split("\\.", 2)[0]);
        System.out.println("Then the key: " + key.value());
    }
}
