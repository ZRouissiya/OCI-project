package com.bdcc.transaction_service.config;

import feign.RequestInterceptor;

import io.micrometer.tracing.Span;
import io.micrometer.tracing.Tracer;
import io.micrometer.tracing.propagation.Propagator;

import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.Configuration;

/**
 * Transmet le contexte de trace (en-tête traceparent) aux appels Feign vers account-service : un paiement garde
 * le même traceId dans les journaux des deux services. S'appuie uniquement sur l'API Micrometer Tracing.
 */
@Configuration
public class TracePropagationConfig {

    @Bean
    RequestInterceptor tracePropagationInterceptor(Tracer tracer, Propagator propagator) {
        return template -> {
            Span span = tracer.currentSpan();
            if (span != null) {
                propagator.inject(span.context(), template, (request, key, value) -> request.header(key, value));
            }
        };
    }
}
