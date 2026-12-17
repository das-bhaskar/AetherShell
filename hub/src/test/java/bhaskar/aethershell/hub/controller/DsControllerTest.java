package bhaskar.aethershell.hub.controller;

import bhaskar.aethershell.hub.service.FrameFormat;
import bhaskar.aethershell.hub.service.PythonBridgeService;
import bhaskar.aethershell.hub.service.SessionStore;
import bhaskar.aethershell.hub.service.TunnelManager;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.autoconfigure.web.servlet.WebMvcTest;
import org.springframework.context.ApplicationContext;
import org.springframework.context.annotation.Import;
import org.springframework.http.MediaType;
import org.springframework.test.annotation.DirtiesContext;
import org.springframework.test.context.bean.override.mockito.MockitoBean;
import org.springframework.test.web.servlet.MockMvc;
import org.springframework.test.web.servlet.ResultActions;

import static org.assertj.core.api.Assertions.assertThat;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.post;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.content;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.status;

// Sessions are started through the store rather than GET /session/new, which
// deletes the images in hub/static/output. Each test gets a fresh SessionStore.
@WebMvcTest(DsController.class)
@Import(SessionStore.class)
@DirtiesContext(classMode = DirtiesContext.ClassMode.AFTER_EACH_TEST_METHOD)
class DsControllerTest {

    @Autowired
    private MockMvc mvc;

    @Autowired
    private SessionStore sessions;

    @Autowired
    private ApplicationContext context;

    @MockitoBean
    private PythonBridgeService pythonBridge;

    @Test
    void theTestContextStartsNoTunnels() {
        assertThat(context.getBeansOfType(TunnelManager.class)).isEmpty();
    }

    // ---------------------------------------------------------------- POST /session/frame

    @Test
    void aFrameBeforeAnySessionIsRefused() throws Exception {
        postFrame("10,10;").andExpect(status().isConflict()).andExpect(content().string("Error: No Session"));
    }

    @Test
    void aValidFrameIsStored() throws Exception {
        sessions.startSession();
        postFrame("10,10;20,15;255,255;").andExpect(status().isOk()).andExpect(content().string("Stored"));
        assertThat(sessions.currentSnapshot().frames()).containsExactly("10,10;20,15;255,255;");
    }

    @Test
    void aMalformedFrameIsRefusedAndNotStored() throws Exception {
        sessions.startSession();
        postFrame("10,10;../../etc;").andExpect(status().isBadRequest())
                .andExpect(content().string("Error: Point 2 is not of the form x,y with values from 0 to 255"));
        postFrame("").andExpect(status().isBadRequest());
        assertThat(sessions.currentSnapshot().frames()).isEmpty();
    }

    @Test
    void aFrameOfExactlyTheSizeLimitIsStored() throws Exception {
        sessions.startSession();
        String body = "1,1;".repeat(FrameFormat.MAX_BYTES / 4);
        assertThat(body).hasSize(FrameFormat.MAX_BYTES);
        postFrame(body).andExpect(status().isOk());
    }

    @Test
    void aFrameOverTheSizeLimitIsRefusedAndNotStored() throws Exception {
        sessions.startSession();
        postFrame("1,1;".repeat(FrameFormat.MAX_BYTES / 4) + "1").andExpect(status().isPayloadTooLarge());
        assertThat(sessions.currentSnapshot().frames()).isEmpty();
    }

    @Test
    void framesOverTheSessionLimitAreRefused() throws Exception {
        sessions.startSession();
        for (int i = 0; i < SessionStore.MAX_FRAMES_PER_SESSION; i++) {
            postFrame("1,1;").andExpect(status().isOk());
        }
        postFrame("1,1;").andExpect(status().isConflict());
        assertThat(sessions.currentSnapshot().frames()).hasSize(SessionStore.MAX_FRAMES_PER_SESSION);
    }

    private ResultActions postFrame(String body) throws Exception {
        return mvc.perform(post("/session/frame").contentType(MediaType.TEXT_PLAIN).content(body));
    }
}
