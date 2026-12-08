package com.bdcc.transaction_service.config;

import org.springframework.boot.context.properties.ConfigurationProperties;

@ConfigurationProperties(prefix = "app.service-account")
public record ServiceAccountProperties(
        String tokenUri,
        String clientId,
        String clientSecret) {
}
