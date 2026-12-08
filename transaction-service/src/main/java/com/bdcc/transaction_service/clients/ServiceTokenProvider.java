package com.bdcc.transaction_service.clients;

import com.bdcc.transaction_service.config.ServiceAccountProperties;

import com.fasterxml.jackson.annotation.JsonProperty;

import org.springframework.http.MediaType;
import org.springframework.stereotype.Component;
import org.springframework.util.LinkedMultiValueMap;
import org.springframework.util.MultiValueMap;
import org.springframework.web.client.RestClient;

import java.time.Instant;

@Component
public class ServiceTokenProvider {

    private final ServiceAccountProperties properties;
    private final RestClient restClient = RestClient.create();

    private String token;
    private Instant expiresAt = Instant.EPOCH;

    public ServiceTokenProvider(ServiceAccountProperties properties) {
        this.properties = properties;
    }

    public synchronized String authorization() {
        if (token == null || Instant.now().isAfter(expiresAt.minusSeconds(30))) {
            MultiValueMap<String, String> form = new LinkedMultiValueMap<>();
            form.add("grant_type", "client_credentials");
            form.add("client_id", properties.clientId());
            form.add("client_secret", properties.clientSecret());

            TokenResponse response = restClient.post()
                    .uri(properties.tokenUri())
                    .contentType(MediaType.APPLICATION_FORM_URLENCODED)
                    .body(form)
                    .retrieve()
                    .body(TokenResponse.class);

            if (response == null || response.accessToken() == null) {
                throw new IllegalStateException("Jeton de service indisponible");
            }

            token = response.accessToken();
            expiresAt = Instant.now().plusSeconds(response.expiresIn());
        }
        return "Bearer " + token;
    }

    record TokenResponse(
            @JsonProperty("access_token") String accessToken,
            @JsonProperty("expires_in") long expiresIn) {
    }
}
