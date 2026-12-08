package com.bdcc.transaction_service.dtos;

import com.bdcc.transaction_service.enums.TransactionStatus;

import java.math.BigDecimal;
import java.time.Instant;
import java.util.UUID;

public record TransactionDTO(
        UUID id,
        UUID accountId,
        BigDecimal amount,
        String currency,
        String merchantCategory,
        String country,
        Instant createdAt,
        TransactionStatus status) {
}
