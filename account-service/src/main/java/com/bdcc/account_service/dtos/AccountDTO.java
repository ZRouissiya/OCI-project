package com.bdcc.account_service.dtos;

import java.math.BigDecimal;

import com.bdcc.account_service.enums.AccountStatus;

import java.util.UUID;

public record AccountDTO(
        UUID id,
        String customerReference,
        AccountStatus status,
        String currency,
        BigDecimal balance) {
}
