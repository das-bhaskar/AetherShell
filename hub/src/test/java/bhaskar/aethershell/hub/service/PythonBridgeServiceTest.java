package bhaskar.aethershell.hub.service;

import com.sun.net.httpserver.HttpServer;
import org.junit.jupiter.api.AfterEach;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.extension.ExtendWith;
import org.springframework.boot.test.system.CapturedOutput;
import org.springframework.boot.test.system.OutputCaptureExtension;
import org.springframework.boot.web.client.RestTemplateBuilder;

import java.io.IOException;
import java.io.OutputStream;
import java.net.InetSocketAddress;
import java.net.ServerSocket;
import java.nio.charset.StandardCharsets;
import java.time.Duration;
import java.util.List;
import java.util.Map;
import java.util.concurrent.Executors;

import static org.assertj.core.api.Assertions.assertThat;
import static org.assertj.core.api.Assertions.assertThatThrownBy;

/** Runs the bridge against a stand-in worker on a free local port. */
@ExtendWith(OutputCaptureExtension.class)
class PythonBridgeServiceTest {

    private static final Duration SHORT_READ_TIMEOUT = Duration.ofSeconds(1);

    private HttpServer worker;

    @AfterEach
    void stopWorker() {
        if (worker != null) worker.stop(0);
    }

    @Test
    void returnsTheWorkersResult() throws Exception {
        PythonBridgeService bridge = bridgeTo(answering(200, "{\"status\":\"success\",\"ai_description\":\"A\",\"images\":[\"x.png\"]}"));
        assertThat(bridge.callPythonWorker("abcd1234", List.of("1,1;")))
                .containsEntry("status", "success").containsEntry("ai_description", "A");
    }

    @Test
    void aWorkerErrorIsReportedWithTheWorkersReference() throws Exception {
        PythonBridgeService bridge = bridgeTo(answering(500, "{\"error\":\"Processing failed\",\"reference\":\"ab12cd34\"}"));
        assertThatThrownBy(() -> bridge.callPythonWorker("abcd1234", List.of("1,1;")))
                .isInstanceOfSatisfying(WorkerException.class, e -> {
                    assertThat(e.reason()).isEqualTo(WorkerException.Reason.FAILED);
                    assertThat(e.getMessage()).contains("ab12cd34");
                });
    }

    @Test
    void anEmptyResponseIsAFailure() throws Exception {
        PythonBridgeService bridge = bridgeTo(answering(200, ""));
        assertThatThrownBy(() -> bridge.callPythonWorker("abcd1234", List.of("1,1;")))
                .isInstanceOfSatisfying(WorkerException.class,
                        e -> assertThat(e.reason()).isEqualTo(WorkerException.Reason.FAILED));
    }

    @Test
    void anUnreadableResponseIsAFailure() throws Exception {
        PythonBridgeService bridge = bridgeTo(answering(200, "<html>not json</html>"));
        assertThatThrownBy(() -> bridge.callPythonWorker("abcd1234", List.of("1,1;")))
                .isInstanceOfSatisfying(WorkerException.class,
                        e -> assertThat(e.reason()).isEqualTo(WorkerException.Reason.FAILED));
    }

    @Test
    void aStalledWorkerTimesOutWithinTheReadTimeout() throws Exception {
        PythonBridgeService bridge = bridgeTo(stalling());
        long start = System.nanoTime();
        assertThatThrownBy(() -> bridge.callPythonWorker("abcd1234", List.of("1,1;")))
                .isInstanceOfSatisfying(WorkerException.class,
                        e -> assertThat(e.reason()).isEqualTo(WorkerException.Reason.TIMEOUT));
        assertThat(Duration.ofNanos(System.nanoTime() - start)).isLessThan(Duration.ofSeconds(10));
    }

    @Test
    void aWorkerThatIsNotRunningIsUnreachable(CapturedOutput output) throws Exception {
        int closedPort;
        try (ServerSocket s = new ServerSocket(0)) {
            closedPort = s.getLocalPort();
        }
        PythonBridgeService bridge = new PythonBridgeService(new RestTemplateBuilder(),
                "http://localhost:" + closedPort + "/process_vram", SHORT_READ_TIMEOUT);
        assertThatThrownBy(() -> bridge.callPythonWorker("abcd1234", List.of("1,1;")))
                .isInstanceOfSatisfying(WorkerException.class,
                        e -> assertThat(e.reason()).isEqualTo(WorkerException.Reason.UNREACHABLE));
        assertThat(output.getOut()).contains("The vision worker is not running");
        assertThat(output.getOut()).doesNotContain("\n\tat ");
    }

    @Test
    void reasonsMapToGatewayStatuses() {
        assertThat(WorkerException.Reason.UNREACHABLE.status().value()).isEqualTo(503);
        assertThat(WorkerException.Reason.TIMEOUT.status().value()).isEqualTo(504);
        assertThat(WorkerException.Reason.FAILED.status().value()).isEqualTo(502);
    }

    // ---------------------------------------------------------------- stand-in worker

    private PythonBridgeService bridgeTo(HttpServer server) {
        worker = server;
        worker.start();
        return new PythonBridgeService(new RestTemplateBuilder(),
                "http://localhost:" + worker.getAddress().getPort() + "/process_vram", SHORT_READ_TIMEOUT);
    }

    private static HttpServer answering(int status, String json) throws IOException {
        HttpServer server = HttpServer.create(new InetSocketAddress("127.0.0.1", 0), 0);
        server.createContext("/process_vram", exchange -> {
            exchange.getRequestBody().readAllBytes();
            byte[] body = json.getBytes(StandardCharsets.UTF_8);
            exchange.getResponseHeaders().set("Content-Type", "application/json");
            exchange.sendResponseHeaders(status, body.length == 0 ? -1 : body.length);
            try (OutputStream out = exchange.getResponseBody()) {
                out.write(body);
            }
        });
        return server;
    }

    private static HttpServer stalling() throws IOException {
        HttpServer server = HttpServer.create(new InetSocketAddress("127.0.0.1", 0), 0);
        server.setExecutor(Executors.newCachedThreadPool(r -> {
            Thread t = new Thread(r);
            t.setDaemon(true);
            return t;
        }));
        server.createContext("/process_vram", exchange -> {
            exchange.getRequestBody().readAllBytes();
            try {
                Thread.sleep(30_000);
            } catch (InterruptedException ignored) {
                Thread.currentThread().interrupt();
            }
            exchange.close();
        });
        return server;
    }
}
