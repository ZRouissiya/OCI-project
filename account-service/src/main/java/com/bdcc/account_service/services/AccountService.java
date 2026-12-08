package com.bdcc.account_service.services;

import com.bdcc.account_service.dtos.*;
import com.bdcc.account_service.enums.AccountStatus;

import java.math.BigDecimal;
import java.util.List;
import java.util.UUID;

public interface AccountService {

        AccountDTO create(CreateAccountRequest request);

        AccountDTO get(UUID id);

        BalanceDTO getBalance(UUID id);

        List<AccountDTO> list();

        List<AccountDTO> listByCustomerReference(String customerReference);

        AccountDTO updateStatus(
                        UUID id,
                        AccountStatus status);

        default AccountDTO applyBalanceChange(
                        UUID id,
                        BigDecimal delta) {
                return applyBalanceChange(id, delta, null);
        }

        AccountDTO applyBalanceChange(
                        UUID id,
                        BigDecimal delta,
                        String reference);

        default TransferResultDTO transfer(TransferRequest request) {
                return transfer(request, null);
        }

        TransferResultDTO transfer(
                        TransferRequest request,
                        String idempotencyKey);

        OperationDTO getOperation(String reference);

        OperationDTO reverseOperation(
                        String reference,
                        UUID accountId);
}
