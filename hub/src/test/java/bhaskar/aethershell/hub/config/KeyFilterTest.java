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
import org.springframework.test.web.servlet.request.MockHttpServletRequestBuilder;

import java.util.List;

import static org.assertj.core.api.Assertions.assertThat;
import static org.mockito.Mockito.verifyNoInteractions;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.post;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.content;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.header;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.status;

// Without WithHubKey, so requests carry no key unless a test adds one.
// POST /session/new is never sent with the key: it deletes the images in hub/static/output.
@WebMvcTest(DsController.class)
@Import({SessionStore.class, HubKey.class})
@DirtiesContext(classMode = DirtiesContext.ClassMode.AFTER_EACH_TEST_METHOD)
class KeyFilterTest {

    private static final String RIGHT = "Bearer " + WithHubKey.KEY;

    @Autowired
    private MockMvc mvc;

    @Autowired
    private SessionStore sessions;

    @MockitoBean
    private PythonBridgeService pythonBridge;

    /** Every endpoint, on either port, and the images. */
    private static List<MockHttpServletRequestBuilder> everyRequest() {
        return List.of(
                get("/session/latest"),
                post("/session/new"),
                post("/session/frame").contentType(MediaType.TEXT_PLAIN).content("10,10;"),
                post("/session/done"),
                get("/session/results/12345678"),
                get("/output/12345678_frame_0.png"),
                get("/no-such-path"));
    }

    @Test
    void everyRequestWithoutTheKeyIsRefused() throws Exception {
        sessions.startSession();
        for (MockHttpServletRequestBuilder request : everyRequest()) {
            mvc.perform(request).andExpect(status().isUnauthorized())
                    .andExpect(header().string(HttpHeaders.WWW_AUTHENTICATE, "Bearer"))
                    .andExpect(content().string("Error: Missing or wrong key"));
        }
        assertThat(sessions.currentSnapshot().frames()).isEmpty();
        verifyNoInteractions(pythonBridge);
    }

    @Test
    void aWrongOrMalformedKeyIsRefused() throws Exception {
        for (String value : List.of("Bearer wrongkey1234", "Bearer " + WithHubKey.KEY + "x", "Bearer ",
                "Basic " + WithHubKey.KEY, WithHubKey.KEY, "Bearer " + WithHubKey.KEY.toUpperCase())) {
            mvc.perform(get("/session/latest").header(HttpHeaders.AUTHORIZATION, value))
                    .andExpect(status().isUnauthorized());
        }
    }

    @Test
    void theRightKeyIsAccepted() throws Exception {
        mvc.perform(get("/session/latest").header(HttpHeaders.AUTHORIZATION, RIGHT))
                .andExpect(status().isOk()).andExpect(content().string("NONE"));
        // The scheme is case-insensitive, and surrounding spaces are ignored.
        mvc.perform(get("/session/latest").header(HttpHeaders.AUTHORIZATION, "  bearer  " + WithHubKey.KEY + " "))
                .andExpect(status().isOk());
        mvc.perform(get("/output/missing_frame_0.png").header(HttpHeaders.AUTHORIZATION, RIGHT))
                .andExpect(status().isNotFound());
    }

    @Test
    void theTwoChangingOperationsNoLongerAnswerGet() throws Exception {
        sessions.startSession();
        sessions.addFrame("10,10;");
        mvc.perform(get("/session/new").header(HttpHeaders.AUTHORIZATION, RIGHT)).andExpect(status().isMethodNotAllowed());
        mvc.perform(get("/session/done").header(HttpHeaders.AUTHORIZATION, RIGHT)).andExpect(status().isMethodNotAllowed());
        assertThat(sessions.currentSnapshot().frames()).containsExactly("10,10;");
        verifyNoInteractions(pythonBridge);
    }
}
