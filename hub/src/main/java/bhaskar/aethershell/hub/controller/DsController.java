package bhaskar.aethershell.hub.controller;

import bhaskar.aethershell.hub.service.FrameFormat;
import bhaskar.aethershell.hub.service.PythonBridgeService;
import bhaskar.aethershell.hub.service.SessionStore;
import bhaskar.aethershell.hub.service.WorkerException;
import jakarta.servlet.http.HttpServletRequest;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.http.HttpStatus;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.*;

import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.IOException;
import java.io.InputStream;
import java.nio.charset.StandardCharsets;
import java.util.Collections;
import java.util.LinkedHashMap;
import java.util.Map;

@RestController
@RequestMapping("/session")
public class DsController {

    private static final Logger log = LoggerFactory.getLogger(DsController.class);

    private final PythonBridgeService pythonBridge;
    private final SessionStore sessions;

    public DsController(PythonBridgeService pythonBridge, SessionStore sessions) {
        this.pythonBridge = pythonBridge;
        this.sessions = sessions;
    }

    @GetMapping("/latest")
    public String getLatestSession() {
        String id = sessions.currentSessionId();
        return (id != null) ? id : "NONE";
    }

    // POST, because it deletes the previous session's images.
    @PostMapping("/new")
    public String startSession() {
        clearOutputFolder();
        String id = sessions.startSession();
        log.info("New session: {}", id);
        return id;
    }

    @PostMapping("/frame")
    public ResponseEntity<String> receiveFrame(HttpServletRequest request) {
        Upload upload = readUpload(request);
        if (upload == null) {
            return text(HttpStatus.PAYLOAD_TOO_LARGE, "Error: Frame is larger than " + FrameFormat.MAX_BYTES + " bytes");
        }

        String frame;
        try {
            frame = FrameFormat.normalize(upload.body(), upload.complete());
        } catch (IllegalArgumentException e) {
            return text(HttpStatus.BAD_REQUEST, "Error: " + e.getMessage());
        }

        SessionStore.AddResult added = sessions.addFrame(frame);
        return switch (added.outcome()) {
            case STORED -> text(HttpStatus.OK, "Stored");
            case NO_SESSION -> text(HttpStatus.CONFLICT, "Error: No Session");
            case SESSION_FULL -> text(HttpStatus.CONFLICT,
                    "Error: Session already has " + SessionStore.MAX_FRAMES_PER_SESSION + " frames");
        };
    }

    /** A frame body, and whether all of it arrived. */
    private record Upload(String body, boolean complete) {
    }

    /**
     * Reads the request body, up to {@link FrameFormat#MAX_BYTES}. Returns null if the
     * body is larger. If the connection ends before the declared length arrives (the
     * DS can stop sending part-way through a frame), returns what did arrive, marked
     * incomplete.
     */
    private static Upload readUpload(HttpServletRequest request) {
        long declared = request.getContentLengthLong();
        if (declared > FrameFormat.MAX_BYTES) return null;

        ByteArrayOutputStream received = new ByteArrayOutputStream();
        boolean complete = true;
        byte[] buffer = new byte[8192];
        try {
            InputStream in = request.getInputStream();
            int n;
            while ((n = in.read(buffer)) != -1) {
                received.write(buffer, 0, n);
                if (received.size() > FrameFormat.MAX_BYTES) return null;
            }
        } catch (IOException e) {
            complete = false;
        }
        if (declared >= 0 && received.size() < declared) complete = false;
        return new Upload(received.toString(StandardCharsets.ISO_8859_1), complete);
    }

    private static ResponseEntity<String> text(HttpStatus status, String body) {
        return ResponseEntity.status(status).body(body);
    }

    // POST, because it renders the session and asks Gemini to describe it.
    @PostMapping("/done")
    public ResponseEntity<Map<String, Object>> finalizeSession() {
        SessionStore.Snapshot session = sessions.currentSnapshot();
        if (session == null) return error(HttpStatus.CONFLICT, "No session");
        if (session.frames().isEmpty()) return error(HttpStatus.CONFLICT, "The session has no frames");

        try {
            Map<String, Object> result = pythonBridge.callPythonWorker(session.id(), session.frames());
            sessions.putResult(session.id(), result);
            return ResponseEntity.ok(result);
        } catch (WorkerException e) {
            // Recorded so that /session/results reports the failure instead of "processing".
            Map<String, Object> failure = errorBody(e.getMessage());
            sessions.putResult(session.id(), failure);
            return ResponseEntity.status(e.reason().status()).body(failure);
        }
    }

    private static ResponseEntity<Map<String, Object>> error(HttpStatus status, String message) {
        return ResponseEntity.status(status).body(errorBody(message));
    }

    private static Map<String, Object> errorBody(String message) {
        Map<String, Object> body = new LinkedHashMap<>();
        body.put("status", "error");
        body.put("error", message);
        return body;
    }

    @GetMapping("/results/{id}")
    public Map<String, Object> getResults(@PathVariable String id) {
        Map<String, Object> result = sessions.getResult(id);
        return (result != null) ? result : Collections.singletonMap("status", "processing");
    }

    private void clearOutputFolder() {
        try {
            // This gets the folder where the JAR is currently sitting
            String rootPath = System.getProperty("user.dir");

            // We change this to a simple "static/output" folder next to the JAR
            File outputDir = new File(rootPath + "/static/output/");

            if (!outputDir.exists()) {
                outputDir.mkdirs(); // Create it if it's missing
            }

            File[] files = outputDir.listFiles();
            if (files != null) {
                for (File f : files) if (f.getName().endsWith(".png")) f.delete();
            }
        } catch (Exception e) {
            log.warn("Could not clear the output folder", e);
        }
    }
}