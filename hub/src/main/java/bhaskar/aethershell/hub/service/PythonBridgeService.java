package bhaskar.aethershell.hub.service;

import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.http.client.ClientHttpRequestFactoryBuilder;
import org.springframework.boot.web.client.RestTemplateBuilder;
import org.springframework.stereotype.Service;
import org.springframework.web.client.ResourceAccessException;
import org.springframework.web.client.RestClientException;
import org.springframework.web.client.RestClientResponseException;
import org.springframework.web.client.RestTemplate;

import java.net.ConnectException;
import java.net.SocketTimeoutException;
import java.time.Duration;
import java.util.HashMap;
import java.util.List;
import java.util.Map;

/** Sends a session's frames to the Python vision worker and returns its result. */
@Service
public class PythonBridgeService {

    private static final Logger log = LoggerFactory.getLogger(PythonBridgeService.class);

    static final String WORKER_URL = "http://localhost:5001/process_vram";

    /** The worker runs on this computer, so a connection is immediate or refused. */
    static final Duration CONNECT_TIMEOUT = Duration.ofSeconds(2);

    /**
     * Rendering 100 frames of 16,000 points takes about 8 seconds on a recent laptop,
     * and the worker's Gemini call is capped at 10 seconds. A minute leaves room for
     * slower computers without holding a request thread indefinitely.
     */
    static final Duration READ_TIMEOUT = Duration.ofSeconds(60);

    private final RestTemplate restTemplate;
    private final String workerUrl;
    private final Duration readTimeout;

    @Autowired
    public PythonBridgeService(RestTemplateBuilder builder) {
        this(builder, WORKER_URL, READ_TIMEOUT);
    }

    PythonBridgeService(RestTemplateBuilder builder, String workerUrl, Duration readTimeout) {
        this.restTemplate = builder
                .requestFactoryBuilder(ClientHttpRequestFactoryBuilder.simple())
                .connectTimeout(CONNECT_TIMEOUT)
                .readTimeout(readTimeout)
                .build();
        this.workerUrl = workerUrl;
        this.readTimeout = readTimeout;
    }

    /**
     * Has the worker render the frames and classify the last one.
     *
     * @return the worker's result
     * @throws WorkerException if the worker is not running, does not answer in time, or fails
     */
    @SuppressWarnings("unchecked")
    public Map<String, Object> callPythonWorker(String sessionId, List<String> frames) throws WorkerException {
        Map<String, Object> request = new HashMap<>();
        request.put("session_id", sessionId);
        request.put("frames", frames);

        try {
            Map<String, Object> result = restTemplate.postForObject(workerUrl, request, Map.class);
            if (result == null) {
                throw failure(WorkerException.Reason.FAILED, "The vision worker returned an empty response", null);
            }
            return result;
        } catch (RestClientResponseException e) {
            String message = "The vision worker could not process the session";
            Object reference = workerReference(e);
            if (reference != null) message += " (worker reference " + reference + ")";
            throw failure(WorkerException.Reason.FAILED, message, e);
        } catch (ResourceAccessException e) {
            if (hasCause(e, SocketTimeoutException.class)) {
                throw failure(WorkerException.Reason.TIMEOUT,
                        "The vision worker did not answer within " + readTimeout.toSeconds() + " seconds", e);
            }
            if (hasCause(e, ConnectException.class)) {
                throw failure(WorkerException.Reason.UNREACHABLE,
                        "The vision worker is not running (nothing is listening on port 5001)", e);
            }
            throw failure(WorkerException.Reason.FAILED, "The connection to the vision worker failed", e);
        } catch (RestClientException e) {
            throw failure(WorkerException.Reason.FAILED, "The vision worker returned a response the hub cannot read", e);
        }
    }

    private static WorkerException failure(WorkerException.Reason reason, String message, Exception cause) {
        if (reason == WorkerException.Reason.UNREACHABLE || reason == WorkerException.Reason.TIMEOUT) {
            log.error(cause == null ? message : message + " (" + cause.getMessage() + ")");
            log.debug(message, cause);
        } else {
            log.error(message, cause);
        }
        return new WorkerException(reason, message, cause);
    }

    /** The reference the worker includes in an error response, if any. */
    private static Object workerReference(RestClientResponseException e) {
        try {
            Map<?, ?> body = e.getResponseBodyAs(Map.class);
            return body != null ? body.get("reference") : null;
        } catch (RuntimeException ignored) {
            return null;
        }
    }

    private static boolean hasCause(Throwable e, Class<? extends Throwable> type) {
        for (Throwable t = e; t != null; t = t.getCause()) {
            if (type.isInstance(t)) return true;
        }
        return false;
    }
}
