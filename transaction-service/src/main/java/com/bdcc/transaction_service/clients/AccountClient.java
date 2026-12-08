package com.bdcc.transaction_service.clients;

import org.springframework.cloud.openfeign.FeignClient;
import org.springframework.web.bind.annotation.*;

import java.math.BigDecimal;
import java.util.UUID;

@FeignClient(name = "account-service", fallbackFactory = AccountClientFallback.class)
public interface AccountClient {

    @GetMapping("/api/accounts/{id}")
    AccountResponse getAccount(
            @PathVariable("id") UUID id,
            @RequestHeader("Authorization") String authorization);

    @PutMapping("/api/accounts/{id}/balance")
    AccountResponse applyBalanceChange(
            @PathVariable("id") UUID id,
            @RequestBody BalanceChangeRequest request,
            @RequestHeader("Authorization") String authorization,
            @RequestHeader("X-Operation-Reference") String reference);

    @GetMapping("/api/accounts/operations/{reference}")
    OperationResponse getOperation(
            @PathVariable("reference") String reference,
            @RequestHeader("Authorization") String authorization);

    @PostMapping("/api/accounts/operations/{reference}/reverse")
    OperationResponse reverseOperation(
            @PathVariable("reference") String reference,
            @RequestBody ReverseRequest request,
            @RequestHeader("Authorization") String authorization);

    record AccountResponse(
            UUID id,
            String customerReference,
            String status,
            String currency,
            BigDecimal balance) {
    }

    record BalanceChangeRequest(
            BigDecimal delta) {
    }

    record OperationResponse(
            String reference,
            UUID accountId,
            String status,
            BigDecimal amount) {
    }

    record ReverseRequest(
            UUID accountId) {
    }
}
