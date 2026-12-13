package com.bdcc.transaction_service.events;

import com.bdcc.transaction_service.entities.OutboxEvent;
import com.bdcc.transaction_service.repositories.OutboxEventRepository;

import com.fasterxml.jackson.databind.ObjectMapper;

import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;

import org.slf4j.MDC;
import org.springframework.boot.autoconfigure.condition.ConditionalOnProperty;
import org.springframework.kafka.core.KafkaTemplate;
import org.springframework.scheduling.annotation.Scheduled;
import org.springframework.stereotype.Component;
import org.springframework.transaction.support.TransactionTemplate;

import java.time.Instant;
import java.util.List;
import java.util.concurrent.TimeUnit;

@Slf4j
@Component
@RequiredArgsConstructor
@ConditionalOnProperty(name = "app.scheduling.enabled", havingValue = "true", matchIfMissing = true)
public class OutboxPublisher {

    private final OutboxEventRepository outbox;
    private final KafkaTemplate<String, TransactionCreatedEvent> kafkaTemplate;
    private final ObjectMapper objectMapper;
    private final TransactionTemplate transactions;

    @Scheduled(fixedDelayString = "${app.outbox.interval:PT2S}")
    public void publish() {
        transactions.executeWithoutResult(status -> {
            List<OutboxEvent> pending = outbox.lockUnsent(50);
            for (OutboxEvent event : pending) {
                try {
                    TransactionCreatedEvent payload = objectMapper.readValue(
                            event.getPayload(), TransactionCreatedEvent.class);
                    kafkaTemplate.send(event.getTopic(), event.getEventKey(), payload)
                            .get(10, TimeUnit.SECONDS);
                    event.setSentAt(Instant.now());
                    try (MDC.MDCCloseable id = MDC.putCloseable("transactionId", event.getAggregateId().toString())) {
                        log.info("Événement {} publié sur {}", event.getId(), event.getTopic());
                    }
                } catch (Exception e) {
                    log.warn("Publication Kafka différée pour l'événement {} : {}", event.getId(), e.toString());
                    break;
                }
            }
        });
    }
}
