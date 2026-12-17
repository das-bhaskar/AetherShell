package bhaskar.aethershell.hub.config;

import bhaskar.aethershell.hub.controller.DsController;
import bhaskar.aethershell.hub.service.PythonBridgeService;
import bhaskar.aethershell.hub.service.SessionStore;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.autoconfigure.web.servlet.WebMvcTest;
import org.springframework.context.annotation.Import;
import org.springframework.http.HttpHeaders;
import org.springframework.http.MediaType;
import org.springframework.test.annotation.DirtiesContext;
import org.springframework.test.context.bean.override.mockito.MockitoBean;
import org.springframework.test.web.servlet.MockMvc;

import static org.assertj.core.api.Assertions.assertThat;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.options;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.post;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.content;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.header;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.status;

@WebMvcTest(DsController.class)
@Import({SessionStore.class, WithHubKey.class})
@DirtiesContext(classMode = DirtiesContext.ClassMode.AFTER_EACH_TEST_METHOD)
class CorsTest {

    private static final String OTHER_SITE = "https://example.com";

    @Autowired
    private MockMvc mvc;

    @Autowired
    private SessionStore sessions;

    @MockitoBean
    private PythonBridgeService pythonBridge;

    @Test
    void requestsWithoutAnOriginAreServedAsBefore() throws Exception {
        // The DS and the iOS app send no Origin header.
        mvc.perform(get("/session/latest")).andExpect(status().isOk()).andExpect(content().string("NONE"));
    }

    @Test
    void aCrossOriginReadIsRefused() throws Exception {
        mvc.perform(get("/session/latest").header(HttpHeaders.ORIGIN, OTHER_SITE))
                .andExpect(status().isForbidden())
                .andExpect(header().doesNotExist(HttpHeaders.ACCESS_CONTROL_ALLOW_ORIGIN));
    }

    @Test
    void aCrossOriginFrameIsRefusedAndNotStored() throws Exception {
        // A plain-text POST needs no preflight, so it must be refused on arrival.
        sessions.startSession();
        mvc.perform(post("/session/frame").header(HttpHeaders.ORIGIN, OTHER_SITE)
                        .contentType(MediaType.TEXT_PLAIN).content("10,10;"))
                .andExpect(status().isForbidden());
        assertThat(sessions.currentSnapshot().frames()).isEmpty();
    }

    @Test
    void aCrossOriginPreflightIsRefused() throws Exception {
        mvc.perform(options("/session/frame").header(HttpHeaders.ORIGIN, OTHER_SITE)
                        .header(HttpHeaders.ACCESS_CONTROL_REQUEST_METHOD, "POST"))
                .andExpect(status().isForbidden())
                .andExpect(header().doesNotExist(HttpHeaders.ACCESS_CONTROL_ALLOW_ORIGIN));
    }

    @Test
    void crossOriginImageRequestsAreRefused() throws Exception {
        mvc.perform(get("/output/missing_frame_0.png").header(HttpHeaders.ORIGIN, OTHER_SITE))
                .andExpect(status().isForbidden());
        mvc.perform(get("/output/missing_frame_0.png")).andExpect(status().isNotFound());
    }

    @Test
    void aSameOriginRequestIsServed() throws Exception {
        mvc.perform(get("/session/latest").header(HttpHeaders.ORIGIN, "http://localhost"))
                .andExpect(status().isOk());
    }
}
