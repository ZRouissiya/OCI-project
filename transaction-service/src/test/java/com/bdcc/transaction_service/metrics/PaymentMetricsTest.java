package com.bdcc.transaction_service.metrics;

import com.bdcc.transaction_service.enums.TransactionStatus;
import com.bdcc.transaction_service.repositories.OutboxEventRepository;
import com.bdcc.transaction_service.repositories.TransactionRepository;

import io.micrometer.core.instrument.simple.SimpleMeterRegistry;

import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;

import java.time.Instant;

import static org.assertj.core.api.Assertions.assertThat;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.when;

class PaymentMetricsTest {

    private final SimpleMeterRegistry registry = new SimpleMeterRegistry();
    private final TransactionRepository transactions = mock(TransactionRepository.class);
    private final OutboxEventRepository outbox = mock(OutboxEventRepository.class);
    private PaymentMetrics metrics;

    @BeforeEach
    void setUp() {
        metrics = new PaymentMetrics(registry, transactions, outbox);
    }

    @Test
    void countersExistFromStartupAndIncrementByStatus() {
        assertThat(registry.get("bank.payments").tag("status", "completed").counter().count()).isZero();

        metrics.completed();
        metrics.completed();
        metrics.failed();
        metrics.compensated();
        metrics.reconciledCompleted();
        metrics.reconciledFailed();

        assertThat(registry.get("bank.payments").tag("status", "completed").counter().count()).isEqualTo(2);
        assertThat(registry.get("bank.payments").tag("status", "failed").counter().count()).isEqualTo(1);
        assertThat(registry.get("bank.payments").tag("status", "compensated").counter().count()).isEqualTo(1);
        assertThat(registry.get("bank.payments").tag("status", "reconciled_completed").counter().count()).isEqualTo(1);
        assertThat(registry.get("bank.payments").tag("status", "reconciled_failed").counter().count()).isEqualTo(1);
    }

    @Test
    void refreshPublishesBacklogAndAge() {
        when(transactions.countByStatus(TransactionStatus.PENDING)).thenReturn(3L);
        when(transactions.oldestCreatedAt(TransactionStatus.PENDING)).thenReturn(Instant.now().minusSeconds(120));
        when(outbox.countBySentAtIsNull()).thenReturn(7L);
        when(outbox.oldestUnsentCreatedAt()).thenReturn(null);

        metrics.refresh();

        assertThat(registry.get("bank.payments.pending").gauge().value()).isEqualTo(3);
        assertThat(registry.get("bank.payments.pending.oldest.age").gauge().value()).isBetween(119.0, 125.0);
        assertThat(registry.get("bank.outbox.unsent").gauge().value()).isEqualTo(7);
        assertThat(registry.get("bank.outbox.oldest.age").gauge().value()).isZero();
    }

    @Test
    void refreshKeepsLastValuesWhenDatabaseIsDown() {
        when(transactions.countByStatus(TransactionStatus.PENDING)).thenReturn(2L);
        when(transactions.oldestCreatedAt(TransactionStatus.PENDING)).thenReturn(null);
        when(outbox.countBySentAtIsNull()).thenReturn(0L);
        metrics.refresh();

        when(transactions.countByStatus(TransactionStatus.PENDING)).thenThrow(new IllegalStateException("db down"));
        metrics.refresh();

        assertThat(registry.get("bank.payments.pending").gauge().value()).isEqualTo(2);
    }
}
