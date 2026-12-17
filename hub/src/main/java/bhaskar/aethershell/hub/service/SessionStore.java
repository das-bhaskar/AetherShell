package bhaskar.aethershell.hub.service;

import org.springframework.stereotype.Component;

import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.UUID;
import java.util.concurrent.atomic.AtomicReference;

/**
 * In-memory session state, safe to use from concurrent request threads.
 *
 * <p>Only the current session's frames are kept: {@code /session/done} always
 * finalizes the current session, and starting a new session deletes the earlier
 * sessions' images. Results are kept for the {@value #RESULTS_KEPT} most recently
 * finished sessions, so memory use stays bounded however long the hub runs.
 */
@Component
public class SessionStore {

    /** How many finished sessions keep their result available at /session/results/{id}. */
    public static final int RESULTS_KEPT = 10;

    /** The most frames one session accepts. */
    public static final int MAX_FRAMES_PER_SESSION = 100;

    /** A session's ID and its frames, in the order they arrived. */
    public record Snapshot(String id, List<String> frames) {
    }

    public enum AddOutcome { STORED, NO_SESSION, SESSION_FULL }

    /** What happened to a frame, and the session it was meant for (null if there was none). */
    public record AddResult(AddOutcome outcome, String sessionId) {
    }

    private static final class Session {
        private final String id;
        private final List<String> frames = new ArrayList<>();

        private Session(String id) {
            this.id = id;
        }

        private synchronized boolean add(String frame) {
            if (frames.size() >= MAX_FRAMES_PER_SESSION) return false;
            frames.add(frame);
            return true;
        }

        private synchronized Snapshot snapshot() {
            return new Snapshot(id, List.copyOf(frames));
        }
    }

    private final AtomicReference<Session> current = new AtomicReference<>();

    private final Map<String, Map<String, Object>> results = new LinkedHashMap<>() {
        @Override
        protected boolean removeEldestEntry(Map.Entry<String, Map<String, Object>> eldest) {
            return size() > RESULTS_KEPT;
        }
    };

    /** Starts a new session, makes it current and returns its eight-character ID. */
    public String startSession() {
        Session session = new Session(UUID.randomUUID().toString().substring(0, 8));
        current.set(session);
        return session.id;
    }

    /** The current session's ID, or null if no session has been started. */
    public String currentSessionId() {
        Session session = current.get();
        return session == null ? null : session.id;
    }

    /** Adds a frame to the current session, unless there is none or it is full. */
    public AddResult addFrame(String frame) {
        Session session = current.get();
        if (session == null) return new AddResult(AddOutcome.NO_SESSION, null);
        AddOutcome outcome = session.add(frame) ? AddOutcome.STORED : AddOutcome.SESSION_FULL;
        return new AddResult(outcome, session.id);
    }

    /** A copy of the current session's frames, or null if no session has been started. */
    public Snapshot currentSnapshot() {
        Session session = current.get();
        return session == null ? null : session.snapshot();
    }

    public void putResult(String sessionId, Map<String, Object> result) {
        synchronized (results) {
            results.put(sessionId, result);
        }
    }

    /** The stored result for a session, or null if there is none. */
    public Map<String, Object> getResult(String sessionId) {
        synchronized (results) {
            return results.get(sessionId);
        }
    }
}
