package bhaskar.aethershell.hub.service;

import org.springframework.http.HttpStatus;

/** The vision worker could not process a session. */
public class WorkerException extends Exception {

    public enum Reason {
        /** Nothing is listening on the worker's port. */
        UNREACHABLE(HttpStatus.SERVICE_UNAVAILABLE),
        /** The worker did not answer in time. */
        TIMEOUT(HttpStatus.GATEWAY_TIMEOUT),
        /** The worker answered with an error or an unusable response. */
        FAILED(HttpStatus.BAD_GATEWAY);

        private final HttpStatus status;

        Reason(HttpStatus status) {
            this.status = status;
        }

        /** The status the hub returns to its own caller. */
        public HttpStatus status() {
            return status;
        }
    }

    private final Reason reason;

    public WorkerException(Reason reason, String message, Throwable cause) {
        super(message, cause);
        this.reason = reason;
    }

    public Reason reason() {
        return reason;
    }
}
