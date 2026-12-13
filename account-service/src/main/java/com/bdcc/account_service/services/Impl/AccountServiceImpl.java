package com.bdcc.account_service.services.Impl;

import com.bdcc.account_service.dtos.*;
import com.bdcc.account_service.entities.Account;
import com.bdcc.account_service.entities.BalanceOperation;
import com.bdcc.account_service.enums.AccountStatus;
import com.bdcc.account_service.enums.OperationStatus;
import com.bdcc.account_service.enums.OperationType;
import com.bdcc.account_service.exceptions.*;
import com.bdcc.account_service.mappers.AccountMapper;
import com.bdcc.account_service.repositories.AccountRepository;
import com.bdcc.account_service.repositories.BalanceOperationRepository;
import com.bdcc.account_service.services.AccountService;

import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;

import org.springframework.http.HttpStatus;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import java.math.BigDecimal;
import java.math.RoundingMode;
import java.util.List;
import java.util.Objects;
import java.util.UUID;
import java.util.regex.Pattern;

@Slf4j
@Service
@RequiredArgsConstructor
@Transactional
public class AccountServiceImpl implements AccountService {

        private static final Pattern REFERENCE = Pattern.compile("^[A-Za-z0-9._:-]{8,64}$");
        private static final String TRANSFER_PREFIX = "TRF-";

        private final AccountRepository repository;
        private final BalanceOperationRepository operations;
        private final AccountMapper mapper;

        @Override
        public AccountDTO create(CreateAccountRequest request) {
                Account account = mapper.toEntity(request);
                account.setCurrency(request.currency().toUpperCase());
                account.setBalance(request.balance().setScale(2, RoundingMode.HALF_UP));
                return mapper.toDTO(repository.saveAndFlush(account));
        }

        @Override
        @Transactional(readOnly = true)
        public AccountDTO get(UUID id) {
                return mapper.toDTO(findAccount(id));
        }

        @Override
        @Transactional(readOnly = true)
        public BalanceDTO getBalance(UUID id) {
                return mapper.toBalanceDTO(findAccount(id));
        }

        @Override
        @Transactional(readOnly = true)
        public List<AccountDTO> list() {
                return mapper.toDTOList(repository.findAll());
        }

        @Override
        @Transactional(readOnly = true)
        public List<AccountDTO> listByCustomerReference(
                        String customerReference) {
                return mapper.toDTOList(
                                repository.findByCustomerReference(customerReference));
        }

        @Override
        public AccountDTO updateStatus(
                        UUID id,
                        AccountStatus status) {
                Account account = findAccountForUpdate(id);
                account.setStatus(status);
                return mapper.toDTO(repository.save(account));
        }

        @Override
        public AccountDTO applyBalanceChange(
                        UUID id,
                        BigDecimal delta,
                        String reference) {
                Account account = findAccountForUpdate(id);

                if (reference == null) {
                        requireActive(account);
                        move(account, delta);
                        return mapper.toDTO(repository.save(account));
                }

                validReference(reference);
                BigDecimal amount = scaled(delta);
                BalanceOperation existing = operations.findById(reference).orElse(null);

                if (existing != null) {
                        requireReplayable(existing);
                        if (!existing.getAccountId().equals(id)
                                        || existing.getAmount().compareTo(amount) != 0) {
                                throw referenceReused(reference);
                        }
                        log.info("Opération {} déjà appliquée, rejeu sans effet", reference);
                        return mapper.toDTO(account);
                }

                requireActive(account);
                move(account, amount);
                repository.save(account);
                operations.save(operation(reference, id, null, OperationType.BALANCE_CHANGE, amount,
                                OperationStatus.APPLIED));
                log.info("Opération {} appliquée sur le compte {}", reference, id);
                return mapper.toDTO(account);
        }

        @Override
        public TransferResultDTO transfer(
                        TransferRequest request,
                        String idempotencyKey) {
                validAmount(request.amount());
                requireDistinct(
                                request.sourceAccountId(),
                                request.destinationAccountId());

                Account source;
                Account destination;

                if (request.sourceAccountId().compareTo(request.destinationAccountId()) < 0) {
                        source = findAccountForUpdate(request.sourceAccountId());
                        destination = findAccountForUpdate(request.destinationAccountId());
                } else {
                        destination = findAccountForUpdate(request.destinationAccountId());
                        source = findAccountForUpdate(request.sourceAccountId());
                }

                BigDecimal amount = scaled(request.amount());
                String reference = idempotencyKey == null ? null : TRANSFER_PREFIX + idempotencyKey;

                if (reference != null) {
                        validReference(reference);
                        BalanceOperation existing = operations.findById(reference).orElse(null);
                        if (existing != null) {
                                requireReplayable(existing);
                                if (!existing.getAccountId().equals(source.getId())
                                                || !Objects.equals(existing.getCounterpartyAccountId(), destination.getId())
                                                || existing.getAmount().compareTo(amount) != 0) {
                                        throw referenceReused(idempotencyKey);
                                }
                                return transferResult(source, destination, amount);
                        }
                }

                requireActive(source);
                requireActive(destination);
                requireSameCurrency(source, destination);

                move(source, amount.negate());
                move(destination, amount);

                repository.save(source);
                repository.save(destination);

                if (reference != null) {
                        operations.save(operation(reference, source.getId(), destination.getId(),
                                        OperationType.TRANSFER, amount, OperationStatus.APPLIED));
                }

                return transferResult(source, destination, amount);
        }

        @Override
        @Transactional(readOnly = true)
        public OperationDTO getOperation(String reference) {
                validReference(reference);
                return operations.findById(reference)
                                .map(this::toOperationDTO)
                                .orElseThrow(() -> new BankingException(
                                                HttpStatus.NOT_FOUND,
                                                "Opération introuvable : " + reference));
        }

        @Override
        public OperationDTO reverseOperation(
                        String reference,
                        UUID accountId) {
                validReference(reference);
                Account account = findAccountForUpdate(accountId);
                BalanceOperation existing = operations.findById(reference).orElse(null);

                if (existing == null) {
                        BalanceOperation tombstone = operations.save(operation(reference, accountId, null,
                                        OperationType.BALANCE_CHANGE, BigDecimal.ZERO.setScale(2),
                                        OperationStatus.CANCELLED));
                        log.warn("Opération {} inconnue : pierre tombale posée, tout débit tardif sera refusé", reference);
                        return toOperationDTO(tombstone);
                }

                if (!existing.getAccountId().equals(accountId)
                                || existing.getType() != OperationType.BALANCE_CHANGE) {
                        throw referenceReused(reference);
                }

                if (existing.getStatus() == OperationStatus.APPLIED) {
                        BigDecimal restored = account.getBalance()
                                        .subtract(existing.getAmount())
                                        .setScale(2, RoundingMode.HALF_UP);
                        account.setBalance(restored);
                        repository.save(account);
                        existing.setStatus(OperationStatus.REVERSED);
                        operations.save(existing);
                        log.warn("Opération {} annulée (compensation), solde du compte {} restauré", reference, accountId);
                }

                return toOperationDTO(existing);
        }

        private Account findAccount(UUID id) {
                return repository.findById(id)
                                .orElseThrow(() -> new AccountNotFoundException(id));
        }

        private Account findAccountForUpdate(UUID id) {
                return repository.findByIdForUpdate(id)
                                .orElseThrow(() -> new AccountNotFoundException(id));
        }

        private void requireActive(Account account) {
                if (account.getStatus() != AccountStatus.ACTIVE) {
                        throw new BankingException(
                                        HttpStatus.CONFLICT,
                                        "Le compte n'est pas actif : " + account.getId());
                }
        }

        private void requireSameCurrency(
                        Account source,
                        Account destination) {
                if (!source.getCurrency().equals(destination.getCurrency())) {
                        throw new BankingException(
                                        HttpStatus.CONFLICT,
                                        "Les comptes n'ont pas la même devise");
                }
        }

        private void requireDistinct(
                        UUID sourceAccountId,
                        UUID destinationAccountId) {
                if (sourceAccountId.equals(destinationAccountId)) {
                        throw new BankingException(
                                        HttpStatus.UNPROCESSABLE_ENTITY,
                                        "Les comptes source et destinataire doivent être différents");
                }
        }

        private void requireReplayable(BalanceOperation existing) {
                if (existing.getStatus() != OperationStatus.APPLIED) {
                        throw new BankingException(
                                        HttpStatus.CONFLICT,
                                        "Opération annulée : " + existing.getReference());
                }
        }

        private BankingException referenceReused(String reference) {
                return new BankingException(
                                HttpStatus.UNPROCESSABLE_ENTITY,
                                "Référence déjà utilisée pour une autre opération : " + reference);
        }

        private void validReference(String reference) {
                if (reference == null || !REFERENCE.matcher(reference).matches()) {
                        throw new BankingException(
                                        HttpStatus.UNPROCESSABLE_ENTITY,
                                        "Référence d'opération invalide (8 à 64 caractères alphanumériques)");
                }
        }

        private void validAmount(BigDecimal amount) {
                if (amount == null || amount.signum() <= 0) {
                        throw new BankingException(
                                        HttpStatus.UNPROCESSABLE_ENTITY,
                                        "Le montant doit être strictement positif");
                }
        }

        private void ensureSufficientFunds(
                        BigDecimal updatedBalance,
                        Account account) {
                if (updatedBalance.signum() < 0) {
                        throw new BankingException(
                                        HttpStatus.CONFLICT,
                                        "Solde insuffisant pour le compte : " + account.getId());
                }
        }

        private BigDecimal scaled(BigDecimal amount) {
                return amount.setScale(2, RoundingMode.HALF_UP);
        }

        private void move(
                        Account account,
                        BigDecimal delta) {
                BigDecimal updated = account.getBalance()
                                .add(delta)
                                .setScale(2, RoundingMode.HALF_UP);
                ensureSufficientFunds(updated, account);
                account.setBalance(updated);
        }

        private TransferResultDTO transferResult(
                        Account source,
                        Account destination,
                        BigDecimal amount) {
                return new TransferResultDTO(
                                source.getId(),
                                destination.getId(),
                                amount,
                                source.getBalance(),
                                destination.getBalance());
        }

        private BalanceOperation operation(
                        String reference,
                        UUID accountId,
                        UUID counterpartyAccountId,
                        OperationType type,
                        BigDecimal amount,
                        OperationStatus status) {
                BalanceOperation operation = new BalanceOperation();
                operation.setReference(reference);
                operation.setAccountId(accountId);
                operation.setCounterpartyAccountId(counterpartyAccountId);
                operation.setType(type);
                operation.setAmount(amount);
                operation.setStatus(status);
                return operation;
        }

        private OperationDTO toOperationDTO(BalanceOperation operation) {
                return new OperationDTO(
                                operation.getReference(),
                                operation.getAccountId(),
                                operation.getCounterpartyAccountId(),
                                operation.getType(),
                                operation.getAmount(),
                                operation.getStatus());
        }
}
