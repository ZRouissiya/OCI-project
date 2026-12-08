package com.bdcc.notification_service.listeners;

import com.bdcc.notification_service.events.TransactionCreatedEvent;

import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;

import org.apache.kafka.clients.consumer.ConsumerRecord;

import org.springframework.kafka.annotation.KafkaListener;
import org.springframework.stereotype.Component;

@Slf4j
@Component
@RequiredArgsConstructor
public class TransactionEventListener {

    private final ProcessedEvents processedEvents;

    @KafkaListener(topics = "bank.transactions.created")
    public void onTransactionCreated(
            ConsumerRecord<String, TransactionCreatedEvent> record) {
        TransactionCreatedEvent event = record.value();

        if (!processedEvents.firstTime(event.eventId())) {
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
    }
}
