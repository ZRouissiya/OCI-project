package com.bdcc.transaction_service.metrics;

import com.bdcc.transaction_service.enums.TransactionStatus;
import com.bdcc.transaction_service.repositories.OutboxEventRepository;
import com.bdcc.transaction_service.repositories.TransactionRepository;

import io.micrometer.core.instrument.Gauge;
import io.micrometer.core.instrument.MeterRegistry;

import lombok.extern.slf4j.Slf4j;

import org.springframework.stereotype.Component;

import java.time.Duration;
import java.time.Instant;
import java.util.concurrent.atomic.AtomicLong;

/**
 * Métriques métier du circuit de paiement (saga et outbox).
 *
 * Les compteurs sont incrémentés après le commit de l'écriture concernée. Les jauges lisent des valeurs
 * rafraîchies en arrière-plan : un scrape Prometheus ne déclenche donc jamais de requête SQL et ne peut pas
 * être bloqué par une base indisponible. Chaque réplique calcule les mêmes valeurs : agréger avec max(), pas sum().
 */
@Slf4j
@Component
public class PaymentMetrics {

    static final String PAYMENTS = "bank.payments";

    private static final String[] STATUSES = {
            "completed", "failed", "compensated", "reconciled_completed", "reconciled_failed"
    };

    private final MeterRegistry registry;
    private final TransactionRepository transactions;
    private final OutboxEventRepository outbox;

    private final AtomicLong pending = new AtomicLong();
    private final AtomicLong pendingOldestAge = new AtomicLong();
    private final AtomicLong outboxUnsent = new AtomicLong();
    private final AtomicLong outboxOldestAge = new AtomicLong();

    public PaymentMetrics(
            MeterRegistry registry,
            TransactionRepository transactions,
            OutboxEventRepository outbox) {
        this.registry = registry;
        this.transactions = transactions;
        this.outbox = outbox;

        for (String status : STATUSES) {
            registry.counter(PAYMENTS, "status", status);
        }
        Gauge.builder("bank.payments.pending", pending, AtomicLong::get)
                .description("Paiements en attente de confirmation (statut PENDING)")
                .register(registry);
        Gauge.builder("bank.payments.pending.oldest.age", pendingOldestAge, AtomicLong::get)
                .description("Ancienneté du plus vieux paiement PENDING")
                .baseUnit("seconds")
                .register(registry);
        Gauge.builder("bank.outbox.unsent", outboxUnsent, AtomicLong::get)
                .description("Événements de l'outbox pas encore publiés sur Kafka")
                .register(registry);
        Gauge.builder("bank.outbox.oldest.age", outboxOldestAge, AtomicLong::get)
                .description("Ancienneté du plus vieil événement non publié")
                .baseUnit("seconds")
                .register(registry);
    }

    public void completed() {
        count("completed");
    }

    public void failed() {
        count("failed");
    }

    public void compensated() {
        count("compensated");
    }

    public void reconciledCompleted() {
        count("reconciled_completed");
    }

    public void reconciledFailed() {
        count("reconciled_failed");
    }

    public void refresh() {
        try {
            Instant now = Instant.now();
            pending.set(transactions.countByStatus(TransactionStatus.PENDING));
            pendingOldestAge.set(ageSeconds(now, transactions.oldestCreatedAt(TransactionStatus.PENDING)));
            outboxUnsent.set(outbox.countBySentAtIsNull());
            outboxOldestAge.set(ageSeconds(now, outbox.oldestUnsentCreatedAt()));
        } catch (RuntimeException e) {
            log.debug("Rafraîchissement des métriques de paiement impossible : {}", e.toString());
        }
    }

    private void count(String status) {
        registry.counter(PAYMENTS, "status", status).increment();
    }

    private static long ageSeconds(Instant now, Instant since) {
        return since == null ? 0 : Math.max(0, Duration.between(since, now).toSeconds());
    }
}
