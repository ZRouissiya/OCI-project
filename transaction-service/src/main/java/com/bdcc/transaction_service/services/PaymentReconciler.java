package com.bdcc.transaction_service.services;

import com.bdcc.transaction_service.clients.AccountClient;
import com.bdcc.transaction_service.clients.ServiceTokenProvider;
import com.bdcc.transaction_service.entities.Transaction;
import com.bdcc.transaction_service.exceptions.BankingException;
import com.bdcc.transaction_service.metrics.PaymentMetrics;
import com.bdcc.transaction_service.repositories.TransactionRepository;

import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;

import org.slf4j.MDC;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.boot.autoconfigure.condition.ConditionalOnProperty;
import org.springframework.scheduling.annotation.Scheduled;
import org.springframework.stereotype.Component;
import org.springframework.transaction.support.TransactionTemplate;

import java.time.Duration;
import java.time.Instant;
import java.util.List;

@Slf4j
@Component
@RequiredArgsConstructor
@ConditionalOnProperty(name = "app.scheduling.enabled", havingValue = "true", matchIfMissing = true)
public class PaymentReconciler {

    private final TransactionRepository repository;
    private final AccountClient accountClient;
    private final ServiceTokenProvider serviceToken;
    private final PaymentLedger ledger;
    private final TransactionTemplate transactions;
    private final PaymentMetrics metrics;

    @Value("${app.reconciliation.stale-after:PT2M}")
    private Duration staleAfter;

    @Scheduled(fixedDelayString = "${app.reconciliation.interval:PT1M}")
    public void reconcile() {
        transactions.executeWithoutResult(status -> {
            List<Transaction> stale = repository.lockStalePending(Instant.now().minus(staleAfter), 20);
            for (Transaction transaction : stale) {
                resolve(transaction);
            }
        });
    }

    private void resolve(Transaction transaction) {
        try (MDC.MDCCloseable id = MDC.putCloseable("transactionId", transaction.getId().toString());
                MDC.MDCCloseable ref = MDC.putCloseable("paymentReference", transaction.getReference())) {
            doResolve(transaction);
        }
    }

    private void doResolve(Transaction transaction) {
        String authorization = serviceToken.authorization();
        AccountClient.OperationResponse operation = null;
        try {
            operation = accountClient.getOperation(transaction.getReference(), authorization);
        } catch (BankingException e) {
            if (e.getStatus().value() != 404) {
                log.warn("Réconciliation de {} reportée : {}", transaction.getReference(), e.getMessage());
                return;
            }
        } catch (RuntimeException e) {
            log.warn("Réconciliation de {} reportée : {}", transaction.getReference(), e.getMessage());
            return;
        }

        if (operation != null && "APPLIED".equals(operation.status())) {
            ledger.complete(transaction.getId());
            metrics.reconciledCompleted();
            log.info("Paiement {} confirmé par la réconciliation", transaction.getReference());
            return;
        }

        if (operation == null) {
            accountClient.reverseOperation(
                    transaction.getReference(),
                    new AccountClient.ReverseRequest(transaction.getAccountId()),
                    authorization);
        }
        ledger.fail(transaction.getId());
        metrics.reconciledFailed();
        log.info("Paiement {} annulé par la réconciliation", transaction.getReference());
    }
}
