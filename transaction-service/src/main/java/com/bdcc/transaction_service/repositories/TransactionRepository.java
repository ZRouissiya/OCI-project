package com.bdcc.transaction_service.repositories;

import com.bdcc.transaction_service.entities.Transaction;
import com.bdcc.transaction_service.enums.TransactionStatus;

import org.springframework.data.domain.Page;
import org.springframework.data.domain.Pageable;
import org.springframework.data.jpa.repository.JpaRepository;
import org.springframework.data.jpa.repository.Query;
import org.springframework.data.repository.query.Param;

import java.time.Instant;
import java.util.List;
import java.util.Optional;
import java.util.UUID;

public interface TransactionRepository
        extends JpaRepository<Transaction, UUID> {

    Page<Transaction> findByAccountIdAndStatus(
            UUID accountId,
            TransactionStatus status,
            Pageable pageable);

    Optional<Transaction> findByIdempotencyKey(String idempotencyKey);

    long countByStatus(TransactionStatus status);

    @Query("SELECT MIN(t.createdAt) FROM Transaction t WHERE t.status = :status")
    Instant oldestCreatedAt(@Param("status") TransactionStatus status);

    @Query(value = """
            SELECT * FROM transactions
            WHERE status = 'PENDING' AND updated_at < :cutoff
            ORDER BY updated_at
            LIMIT :batch
            FOR UPDATE SKIP LOCKED
            """, nativeQuery = true)
    List<Transaction> lockStalePending(
            @Param("cutoff") Instant cutoff,
            @Param("batch") int batch);
}
