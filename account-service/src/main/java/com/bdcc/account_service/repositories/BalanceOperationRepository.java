package com.bdcc.account_service.repositories;

import com.bdcc.account_service.entities.BalanceOperation;

import org.springframework.data.jpa.repository.JpaRepository;

public interface BalanceOperationRepository
        extends JpaRepository<BalanceOperation, String> {
}
