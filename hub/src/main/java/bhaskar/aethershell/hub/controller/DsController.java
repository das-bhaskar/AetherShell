package bhaskar.aethershell.hub.controller;

import bhaskar.aethershell.hub.service.PythonBridgeService;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.web.bind.annotation.*;

import java.io.File;
import java.util.*;
import java.util.concurrent.ConcurrentHashMap;
import java.util.List;

@RestController
@RequestMapping("/session")
public class DsController {

    @Autowired
    private PythonBridgeService pythonBridge;

    private final ConcurrentHashMap<String, List<String>> activeSessions = new ConcurrentHashMap<>();
    private final ConcurrentHashMap<String, Map<String, Object>> sessionResults = new ConcurrentHashMap<>();
    private volatile String currentSessionId = null;

    @GetMapping("/latest")
    public String getLatestSession() {
        return (currentSessionId != null) ? currentSessionId : "NONE";
    }

    @GetMapping("/new")
    public String startSession() {
        clearOutputFolder();
        currentSessionId = UUID.randomUUID().toString().substring(0, 8);
        activeSessions.put(currentSessionId, new ArrayList<>());
        System.out.println("\n[SESSION] New: " + currentSessionId);
        return currentSessionId;
    }

    @PostMapping("/frame")
    public String receiveFrame(@RequestBody String coordinateString) {
        if (currentSessionId == null) return "Error: No Session";
        activeSessions.get(currentSessionId).add(coordinateString.trim());
        return "Stored";
    }

    @GetMapping("/done")
    public Map<String, Object> finalizeSession() {
        if (currentSessionId == null) return Collections.singletonMap("error", "No session");
        List<String> allFrames = activeSessions.get(currentSessionId);
        Map<String, Object> result = pythonBridge.callPythonWorker(currentSessionId, allFrames);
        if (result != null) sessionResults.put(currentSessionId, result);
        return result;
    }

    @GetMapping("/results/{id}")
    public Map<String, Object> getResults(@PathVariable String id) {
        return sessionResults.getOrDefault(id, Collections.singletonMap("status", "processing"));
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