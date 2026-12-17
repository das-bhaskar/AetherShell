package bhaskar.aethershell.hub.config;

import org.springframework.context.annotation.Configuration;
import org.springframework.web.servlet.config.annotation.CorsRegistry;
import org.springframework.web.servlet.config.annotation.ResourceHandlerRegistry;
import org.springframework.web.servlet.config.annotation.WebMvcConfigurer;
import java.io.File;

@Configuration
public class WebConfig implements WebMvcConfigurer {

    @Override
    public void addResourceHandlers(ResourceHandlerRegistry registry) {

        String userDir = System.getProperty("user.dir");
        String finalPath = "file:" + userDir + "/static/";

        System.out.println("SERVERSIDE CHECK: Serving images from: " + finalPath);

        registry.addResourceHandler("/output/**")
                .addResourceLocations(finalPath + "output/")
                .setCachePeriod(0);
    }
    /**
     * Refuses every cross-origin request with 403, including the preflight. The DS
     * and the iOS app are not browsers and send no Origin header, so they are not
     * affected; this stops web pages from calling the hub from a visitor's browser.
     */
    @Override
    public void addCorsMappings(CorsRegistry registry) {
        registry.addMapping("/**").allowedOrigins();
    }
}