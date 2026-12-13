package com.bdcc.transaction_service.web;

import jakarta.servlet.FilterChain;
import jakarta.servlet.ServletException;
import jakarta.servlet.http.HttpServletRequest;
import jakarta.servlet.http.HttpServletResponse;

import org.slf4j.MDC;
import org.springframework.core.Ordered;
import org.springframework.core.annotation.Order;
import org.springframework.stereotype.Component;
import org.springframework.web.filter.OncePerRequestFilter;

import java.io.IOException;
import java.util.regex.Pattern;

/**
 * Copie la clé d'idempotence dans le MDC : toutes les lignes de journal d'une requête de paiement, y compris
 * les rejets, portent ainsi la même clé. La valeur est filtrée (mêmes caractères que la validation métier)
 * pour qu'un en-tête forgé ne puisse pas injecter de lignes dans les journaux.
 */
@Component
@Order(Ordered.LOWEST_PRECEDENCE)
public class RequestCorrelationFilter extends OncePerRequestFilter {

    static final String IDEMPOTENCY_KEY = "idempotencyKey";

    private static final Pattern SAFE = Pattern.compile("^[A-Za-z0-9._:-]{1,64}$");

    @Override
    protected void doFilterInternal(
            HttpServletRequest request,
            HttpServletResponse response,
            FilterChain chain) throws ServletException, IOException {
        String key = request.getHeader("Idempotency-Key");
        boolean tagged = key != null && SAFE.matcher(key).matches();
        if (tagged) {
            MDC.put(IDEMPOTENCY_KEY, key);
        }
        try {
            chain.doFilter(request, response);
        } finally {
            if (tagged) {
                MDC.remove(IDEMPOTENCY_KEY);
            }
        }
    }
}
