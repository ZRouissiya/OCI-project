package com.bdcc.transaction_service.services.Impl;

import com.bdcc.transaction_service.clients.AccountClient;
import com.bdcc.transaction_service.clients.ServiceTokenProvider;
import com.bdcc.transaction_service.config.TransactionProperties;
import com.bdcc.transaction_service.dtos.*;
import com.bdcc.transaction_service.entities.Transaction;
import com.bdcc.transaction_service.enums.TransactionStatus;
import com.bdcc.transaction_service.exceptions.*;
import com.bdcc.transaction_service.metrics.PaymentMetrics;
import com.bdcc.transaction_service.mappers.TransactionMapper;
import com.bdcc.transaction_service.repositories.TransactionRepository;
import com.bdcc.transaction_service.services.PaymentLedger;
import com.bdcc.transaction_service.services.TransactionService;

import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;

import org.slf4j.MDC;
import org.springframework.dao.DataIntegrityViolationException;
import org.springframework.data.domain.Page;
import org.springframework.data.domain.Pageable;
import org.springframework.http.HttpStatus;
import org.springframework.security.core.context.SecurityContextHolder;
import org.springframework.security.oauth2.server.resource.authentication.JwtAuthenticationToken;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.web.server.ResponseStatusException;

import java.math.BigDecimal;
import java.math.RoundingMode;
import java.util.Optional;
import java.util.UUID;
import java.util.regex.Pattern;

@Slf4j
@Service
@RequiredArgsConstructor
public class TransactionServiceImpl implements TransactionService {

        private static final Pattern IDEMPOTENCY_KEY = Pattern.compile("^[A-Za-z0-9._:-]{8,64}$");

        private final TransactionRepository repository;
        private final TransactionMapper mapper;
        private final AccountClient accountClient;
        private final TransactionProperties properties;
        private final PaymentLedger ledger;
        private final ServiceTokenProvider serviceToken;
        private final PaymentMetrics metrics;

        @Override
        public TransactionDTO create(
                        CreateTransactionRequest request,
                        String idempotencyKey) {
                validAmount(request.amount());
                String key = validKey(idempotencyKey);

                if (key != null) {
                        Optional<Transaction> existing = repository.findByIdempotencyKey(key);
                        if (existing.isPresent()) {
                                return replay(existing.get(), request);
                        }
                }

                String authorization = bearerToken();

                AccountClient.AccountResponse account = accountClient.getAccount(
                                request.accountId(),
                                authorization);

                requireActive(account);
                requireSameCurrency(account, request.currency());
                ensureSufficientFunds(account, request.amount());

                Transaction transaction = mapper.toEntity(request);
                transaction.setAmount(request.amount().setScale(2, RoundingMode.HALF_UP));
                transaction.setCurrency(request.currency().toUpperCase());
                transaction.setCountry(request.country().toUpperCase());
                transaction.setIdempotencyKey(key);

                Transaction pending;
                try {
                        pending = ledger.savePending(transaction);
                } catch (DataIntegrityViolationException e) {
                        if (key != null) {
                                return replay(repository.findByIdempotencyKey(key).orElseThrow(() -> e), request);
                        }
                        throw e;
                }

                try (MDC.MDCCloseable id = MDC.putCloseable("transactionId", pending.getId().toString());
                                MDC.MDCCloseable ref = MDC.putCloseable("paymentReference", pending.getReference())) {
                        log.info("Paiement enregistré (PENDING), débit en cours");
                        return settle(pending, authorization);
                }
        }

        private TransactionDTO settle(
                        Transaction pending,
                        String authorization) {
                try {
                        debit(pending, authorization);
                } catch (RuntimeException e) {
                        if (isRejection(e)) {
                                ledger.fail(pending.getId());
                                metrics.failed();
                                log.info("Paiement refusé par le service de comptes : {}", e.getMessage());
                                throw e;
                        }
                        compensate(pending);
                        throw new ResponseStatusException(
                                        HttpStatus.SERVICE_UNAVAILABLE,
                                        "Le paiement n'a pas pu être confirmé et a été annulé, réessayez plus tard",
                                        e);
                }

                TransactionDTO completed = ledger.complete(pending.getId());
                metrics.completed();
                log.info("Paiement confirmé (COMPLETED)");
                return completed;
        }

        @Override
        @Transactional(readOnly = true)
        public TransactionDTO get(UUID id) {
                Transaction transaction = findTransaction(id);
                accountClient.getAccount(
                                transaction.getAccountId(),
                                bearerToken());
                return mapper.toDTO(transaction);
        }

        @Override
        @Transactional(readOnly = true)
        public Page<TransactionDTO> listByAccount(
                        UUID accountId,
                        Pageable pageable) {
                accountClient.getAccount(accountId, bearerToken());
                return repository.findByAccountIdAndStatus(accountId, TransactionStatus.COMPLETED, pageable)
                                .map(mapper::toDTO);
        }

        private void debit(
                        Transaction transaction,
                        String authorization) {
                AccountClient.BalanceChangeRequest change = new AccountClient.BalanceChangeRequest(
                                transaction.getAmount().negate());
                try {
                        accountClient.applyBalanceChange(
                                        transaction.getAccountId(), change, authorization, transaction.getReference());
                } catch (RuntimeException first) {
                        if (isRejection(first)) {
                                throw first;
                        }
                        log.warn("Débit {} incertain, nouvelle tentative idempotente", transaction.getReference());
                        accountClient.applyBalanceChange(
                                        transaction.getAccountId(), change, authorization, transaction.getReference());
                }
        }

        private void compensate(Transaction transaction) {
                try {
                        accountClient.reverseOperation(
                                        transaction.getReference(),
                                        new AccountClient.ReverseRequest(transaction.getAccountId()),
                                        serviceToken.authorization());
                        ledger.fail(transaction.getId());
                        metrics.compensated();
                        log.warn("Paiement {} annulé par compensation", transaction.getReference());
                } catch (RuntimeException e) {
                        log.error("Compensation du paiement {} impossible, reprise par la réconciliation",
                                        transaction.getReference(), e);
                }
        }

        private TransactionDTO replay(
                        Transaction existing,
                        CreateTransactionRequest request) {
                boolean samePayment = existing.getAccountId().equals(request.accountId())
                                && existing.getAmount().compareTo(request.amount().setScale(2, RoundingMode.HALF_UP)) == 0;
                if (!samePayment) {
                        throw new BankingException(
                                        HttpStatus.UNPROCESSABLE_ENTITY,
                                        "Clé d'idempotence déjà utilisée pour un autre paiement");
                }
                if (existing.getStatus() == TransactionStatus.FAILED) {
                        throw new BankingException(
                                        HttpStatus.CONFLICT,
                                        "Le paiement associé à cette clé d'idempotence a échoué");
                }
                return mapper.toDTO(existing);
        }

        static boolean isRejection(RuntimeException e) {
                if (e instanceof BankingException banking) {
                        return banking.getStatus().is4xxClientError();
                }
                if (e instanceof ResponseStatusException status) {
                        return status.getStatusCode().is4xxClientError();
                }
                return false;
        }

        private Transaction findTransaction(UUID id) {
                return repository.findById(id)
                                .orElseThrow(() -> new TransactionNotFoundException(id));
        }

        private String validKey(String idempotencyKey) {
                if (idempotencyKey == null || idempotencyKey.isBlank()) {
                        return null;
                }
                if (!IDEMPOTENCY_KEY.matcher(idempotencyKey).matches()) {
                        throw new BankingException(
                                        HttpStatus.UNPROCESSABLE_ENTITY,
                                        "Clé d'idempotence invalide (8 à 64 caractères alphanumériques)");
                }
                return idempotencyKey;
        }

        private void validAmount(BigDecimal amount) {
                if (amount == null || amount.signum() <= 0) {
                        throw new BankingException(
                                        HttpStatus.UNPROCESSABLE_ENTITY,
                                        "Le montant doit être strictement positif");
                }

                if (amount.compareTo(properties.maxAmount()) > 0) {
                        throw new BankingException(
                                        HttpStatus.UNPROCESSABLE_ENTITY,
                                        "Le montant dépasse le plafond autorisé : " + properties.maxAmount());
                }
        }

        private void requireActive(AccountClient.AccountResponse account) {
                if (!"ACTIVE".equals(account.status())) {
                        throw new BankingException(
                                        HttpStatus.CONFLICT,
                                        "Le compte n'est pas actif : " + account.id());
                }
        }

        private void requireSameCurrency(
                        AccountClient.AccountResponse account,
                        String currency) {
                if (!account.currency().equalsIgnoreCase(currency)) {
                        throw new BankingException(
                                        HttpStatus.CONFLICT,
                                        "La devise de la transaction ne correspond pas à celle du compte : "
                                                        + account.currency());
                }
        }

        private void ensureSufficientFunds(
                        AccountClient.AccountResponse account,
                        BigDecimal amount) {
                if (account.balance().compareTo(amount) < 0) {
                        throw new BankingException(
                                        HttpStatus.CONFLICT,
                                        "Solde insuffisant pour le compte : " + account.id());
                }
        }

        private String bearerToken() {
                var authentication = SecurityContextHolder
                                .getContext()
                                .getAuthentication();

                if (!(authentication instanceof JwtAuthenticationToken jwtAuth)) {
                        throw new ResponseStatusException(
                                        HttpStatus.UNAUTHORIZED,
                                        "Authentification JWT valide requise");
                }

                return "Bearer " + jwtAuth.getToken().getTokenValue();
        }
}
