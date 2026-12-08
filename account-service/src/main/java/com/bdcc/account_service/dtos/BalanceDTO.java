package com.bdcc.account_service.dtos;

import java.math.BigDecimal;

import java.util.UUID;

public record BalanceDTO(
        UUID accountId,
        String currency,
        BigDecimal balance) {
}
