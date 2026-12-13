package com.bdcc.account_service.web;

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
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/**
 * Relie les lignes de journal d'une requête à l'opération métier : la référence de paiement (en-tête
 * X-Operation-Reference ou chemin /operations/{reference}) et la clé d'idempotence rejoignent le MDC.
 * Les valeurs sont filtrées pour qu'un en-tête forgé ne puisse pas injecter de lignes dans les journaux.
 */
@Component
@Order(Ordered.LOWEST_PRECEDENCE)
public class RequestCorrelationFilter extends OncePerRequestFilter {

    private static final Pattern SAFE = Pattern.compile("^[A-Za-z0-9._:-]{1,64}$");
    private static final Pattern OPERATION_PATH = Pattern.compile("^/api/accounts/operations/([^/]+)");

    @Override
    protected void doFilterInternal(
            HttpServletRequest request,
            HttpServletResponse response,
            FilterChain chain) throws ServletException, IOException {
        boolean reference = put("paymentReference", referenceOf(request));
        boolean key = put("idempotencyKey", request.getHeader("Idempotency-Key"));
        try {
            chain.doFilter(request, response);
        } finally {
            if (reference) {
                MDC.remove("paymentReference");
            }
            if (key) {
                MDC.remove("idempotencyKey");
            }
        }
    }

    private static String referenceOf(HttpServletRequest request) {
        String header = request.getHeader("X-Operation-Reference");
        if (header != null) {
            return header;
        }
        Matcher path = OPERATION_PATH.matcher(request.getRequestURI());
        return path.find() ? path.group(1) : null;
    }

    private static boolean put(String name, String value) {
        if (value == null || !SAFE.matcher(value).matches()) {
            return false;
        }
        MDC.put(name, value);
        return true;
    }
}
