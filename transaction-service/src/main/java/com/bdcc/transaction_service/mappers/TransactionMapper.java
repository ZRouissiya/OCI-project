package com.bdcc.transaction_service.mappers;

import com.bdcc.transaction_service.dtos.*;
import com.bdcc.transaction_service.entities.Transaction;

import org.mapstruct.Mapper;
import org.mapstruct.Mapping;

import java.util.List;

@Mapper(componentModel = "spring")
public interface TransactionMapper {

    TransactionDTO toDTO(Transaction transaction);

    @Mapping(target = "id", ignore = true)
    @Mapping(target = "createdAt", ignore = true)
    @Mapping(target = "status", ignore = true)
    @Mapping(target = "reference", ignore = true)
    @Mapping(target = "idempotencyKey", ignore = true)
    @Mapping(target = "updatedAt", ignore = true)
    Transaction toEntity(CreateTransactionRequest request);

    default List<TransactionDTO> toDTOList(
            List<Transaction> transactions) {
        return transactions.stream()
                .map(this::toDTO)
                .toList();
    }
}
