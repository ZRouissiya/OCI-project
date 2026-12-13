package com.bdcc.transaction_service.metrics;

import lombok.RequiredArgsConstructor;

import org.springframework.boot.autoconfigure.condition.ConditionalOnProperty;
import org.springframework.scheduling.annotation.Scheduled;
import org.springframework.stereotype.Component;

@Component
@RequiredArgsConstructor
@ConditionalOnProperty(name = "app.scheduling.enabled", havingValue = "true", matchIfMissing = true)
public class PaymentMetricsRefresher {

    private final PaymentMetrics metrics;

    @Scheduled(fixedDelayString = "${app.metrics.refresh-interval:PT15S}")
    public void refresh() {
        metrics.refresh();
    }
}
