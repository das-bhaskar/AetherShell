package bhaskar.aethershell.hub.config;

import org.springframework.boot.test.autoconfigure.web.servlet.MockMvcBuilderCustomizer;
import org.springframework.boot.test.context.TestConfiguration;
import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.Import;
import org.springframework.http.HttpHeaders;

import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;

/**
 * For MockMvc tests: adds the hub's key check, and sends the test key with every
 * request unless the request sets its own Authorization header.
 */
@TestConfiguration
@Import(HubKey.class)
public class WithHubKey {

    /** The same as aethershell.key in src/test/resources/config/application.properties. */
    public static final String KEY = "testkey12345";

    @Bean
    MockMvcBuilderCustomizer sendTheHubKey() {
        return builder -> builder.defaultRequest(get("/").header(HttpHeaders.AUTHORIZATION, "Bearer " + KEY));
    }
}
