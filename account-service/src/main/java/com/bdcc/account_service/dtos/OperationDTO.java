package com.bdcc.account_service.dtos;

import com.bdcc.account_service.enums.OperationStatus;
import com.bdcc.account_service.enums.OperationType;

import java.math.BigDecimal;
import java.util.UUID;

public record OperationDTO(
        String reference,
        UUID accountId,
        UUID counterpartyAccountId,
        OperationType type,
        BigDecimal amount,
        OperationStatus status) {
}
