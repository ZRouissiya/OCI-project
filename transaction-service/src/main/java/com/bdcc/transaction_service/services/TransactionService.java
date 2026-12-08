package com.bdcc.transaction_service.services;

import com.bdcc.transaction_service.dtos.CreateTransactionRequest;
import com.bdcc.transaction_service.dtos.TransactionDTO;

import org.springframework.data.domain.Page;
import org.springframework.data.domain.Pageable;

import java.util.UUID;

public interface TransactionService {

        default TransactionDTO create(CreateTransactionRequest request) {
                return create(request, null);
        }

        TransactionDTO create(
                        CreateTransactionRequest request,
                        String idempotencyKey);

        TransactionDTO get(UUID id);

        Page<TransactionDTO> listByAccount(
                        UUID accountId,
                        Pageable pageable);
}
