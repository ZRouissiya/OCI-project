package com.bdcc.notification_service.listeners;

import com.bdcc.notification_service.events.TransactionCreatedEvent;

import io.micrometer.core.instrument.MeterRegistry;

import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;

import org.apache.kafka.clients.consumer.ConsumerRecord;
import org.slf4j.MDC;

import org.springframework.kafka.annotation.KafkaListener;
import org.springframework.stereotype.Component;

@Slf4j
@Component
@RequiredArgsConstructor
public class TransactionEventListener {

    private final ProcessedEvents processedEvents;
    private final MeterRegistry registry;

    @KafkaListener(topics = "bank.transactions.created")
    public void onTransactionCreated(
            ConsumerRecord<String, TransactionCreatedEvent> record) {
        TransactionCreatedEvent event = record.value();

        try (MDC.MDCCloseable transaction = MDC.putCloseable("transactionId", String.valueOf(event.transactionId()));
                MDC.MDCCloseable id = MDC.putCloseable("eventId", String.valueOf(event.eventId()))) {
            handle(record, event);
        }
    }

    private void handle(
            ConsumerRecord<String, TransactionCreatedEvent> record,
            TransactionCreatedEvent event) {
        if (!processedEvents.firstTime(event.eventId())) {
            registry.counter("bank.notifications", "result", "duplicate").increment();
            log.info("Événement déjà traité, ignoré : eventId={} partition={} offset={}",
                    event.eventId(), record.partition(), record.offset());
            return;
        }

        log.info(
                "Événement reçu : topic={} partition={} offset={} clé={} eventId={} type={} transactionId={} accountId={} montant={} {} occurredAt={}",
                record.topic(),
                record.partition(),
                record.offset(),
                record.key(),
                event.eventId(),
                event.eventType(),
                event.transactionId(),
                event.accountId(),
                event.amount(),
                event.currency(),
                event.occurredAt());
        registry.counter("bank.notifications", "result", "processed").increment();
    }
}
