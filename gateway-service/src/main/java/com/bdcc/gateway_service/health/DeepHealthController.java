package com.bdcc.gateway_service.health;

import org.springframework.beans.factory.annotation.Value;
import org.springframework.cloud.client.loadbalancer.reactive.ReactorLoadBalancerExchangeFilterFunction;
import org.springframework.http.HttpStatus;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.RestController;
import org.springframework.web.reactive.function.client.WebClient;

import reactor.core.publisher.Mono;

import java.time.Duration;
import java.util.LinkedHashMap;
import java.util.Map;

@RestController
public class DeepHealthController {

    private static final Duration TIMEOUT = Duration.ofSeconds(3);

    private final WebClient services;
    private final WebClient direct;
    private final String keycloakUrl;

    public DeepHealthController(
            ReactorLoadBalancerExchangeFilterFunction loadBalancer,
            @Value("${app.health.keycloak-url}") String keycloakUrl) {
        this.services = WebClient.builder().filter(loadBalancer).build();
        this.direct = WebClient.create();
        this.keycloakUrl = keycloakUrl;
    }

    @GetMapping("/internal/healthz")
    public Mono<ResponseEntity<Map<String, String>>> healthz() {
        return Mono.zip(
                        check(services, "http://account-service/actuator/health"),
                        check(services, "http://transaction-service/actuator/health"),
                        check(direct, keycloakUrl))
                .map(results -> {
                    Map<String, String> body = new LinkedHashMap<>();
                    body.put("account-service", results.getT1() ? "UP" : "DOWN");
                    body.put("transaction-service", results.getT2() ? "UP" : "DOWN");
                    body.put("keycloak", results.getT3() ? "UP" : "DOWN");
                    boolean up = results.getT1() && results.getT2() && results.getT3();
                    body.put("status", up ? "UP" : "DOWN");
                    return ResponseEntity.status(up ? HttpStatus.OK : HttpStatus.SERVICE_UNAVAILABLE).body(body);
                });
    }

    private Mono<Boolean> check(
            WebClient client,
            String url) {
        return client.get()
                .uri(url)
                .retrieve()
                .toBodilessEntity()
                .map(response -> response.getStatusCode().is2xxSuccessful())
                .timeout(TIMEOUT)
                .onErrorReturn(false);
    }
}
