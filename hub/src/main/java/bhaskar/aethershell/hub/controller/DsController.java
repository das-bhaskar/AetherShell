package bhaskar.aethershell.hub.controller;

import bhaskar.aethershell.hub.service.PythonBridgeService;
import bhaskar.aethershell.hub.service.SessionStore;
import org.springframework.web.bind.annotation.*;

import java.io.File;
import java.util.Collections;
import java.util.Map;

@RestController
@RequestMapping("/session")
public class DsController {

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

    @GetMapping("/new")
    public String startSession() {
        clearOutputFolder();
        String id = sessions.startSession();
        System.out.println("\n[SESSION] New: " + id);
        return id;
    }

    @PostMapping("/frame")
    public String receiveFrame(@RequestBody String coordinateString) {
        if (sessions.addFrame(coordinateString.trim()) == null) return "Error: No Session";
        return "Stored";
    }

    @GetMapping("/done")
    public Map<String, Object> finalizeSession() {
        SessionStore.Snapshot session = sessions.currentSnapshot();
        if (session == null) return Collections.singletonMap("error", "No session");
        Map<String, Object> result = pythonBridge.callPythonWorker(session.id(), session.frames());
        if (result != null) sessions.putResult(session.id(), result);
        return result;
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
            System.err.println("Clear Folder Error: " + e.getMessage());
        }
    }
}