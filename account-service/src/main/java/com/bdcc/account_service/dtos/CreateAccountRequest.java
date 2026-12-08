package com.bdcc.account_service.dtos;

import java.math.BigDecimal;

import jakarta.validation.constraints.*;

public record CreateAccountRequest(
        @NotBlank(message = "La référence client est obligatoire") String customerReference,

        @NotBlank(message = "La devise est obligatoire") @Size(min = 3, max = 3, message = "La devise doit comporter 3 caractères") String currency,

        @NotNull(message = "Le solde initial est obligatoire") @PositiveOrZero(message = "Le solde initial ne peut pas être négatif") @Digits(integer = 17, fraction = 2, message = "Montant invalide") BigDecimal balance) {
}
