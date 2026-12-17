package bhaskar.aethershell.hub.config;

import jakarta.servlet.FilterChain;
import jakarta.servlet.ServletException;
import jakarta.servlet.http.HttpServletRequest;
import jakarta.servlet.http.HttpServletResponse;
import org.springframework.core.Ordered;
import org.springframework.core.annotation.Order;
import org.springframework.http.HttpHeaders;
import org.springframework.stereotype.Component;
import org.springframework.web.filter.OncePerRequestFilter;

import java.io.IOException;

/**
 * Refuses, with 401, every request that does not carry the hub's key, on both
 * ports and for every path, including the images under /output.
 *
 * <p>There is no exception for requests from this computer: both tunnels deliver
 * the internet's requests from localhost.
 */
@Component
@Order(Ordered.HIGHEST_PRECEDENCE)
public class KeyFilter extends OncePerRequestFilter {

    private final HubKey key;

    public KeyFilter(HubKey key) {
        this.key = key;
    }

    @Override
    protected void doFilterInternal(HttpServletRequest request, HttpServletResponse response, FilterChain chain)
            throws ServletException, IOException {
        if (key.matches(request.getHeader(HttpHeaders.AUTHORIZATION))) {
            chain.doFilter(request, response);
            return;
        }
        response.setStatus(HttpServletResponse.SC_UNAUTHORIZED);
        response.setHeader(HttpHeaders.WWW_AUTHENTICATE, "Bearer");
        response.setContentType("text/plain;charset=UTF-8");
        response.getWriter().write("Error: Missing or wrong key");
    }
}
