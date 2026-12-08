package com.bdcc.account_service.dtos;

import jakarta.validation.constraints.NotNull;

import java.util.UUID;

public record ReverseOperationRequest(
        @NotNull(message = "Le compte de l'opération est obligatoire") UUID accountId) {
}
