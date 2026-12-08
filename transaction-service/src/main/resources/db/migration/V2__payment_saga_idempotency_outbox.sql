ALTER TABLE transactions
    ADD COLUMN status ENUM('PENDING', 'COMPLETED', 'FAILED') NOT NULL DEFAULT 'COMPLETED',
    ADD COLUMN reference VARCHAR(64) NULL,
    ADD COLUMN idempotency_key VARCHAR(64) NULL,
    ADD COLUMN updated_at DATETIME(6) NULL;

UPDATE transactions SET reference = id, updated_at = created_at WHERE reference IS NULL;

ALTER TABLE transactions
    MODIFY reference VARCHAR(64) NOT NULL,
    MODIFY updated_at DATETIME(6) NOT NULL,
    ALTER COLUMN status DROP DEFAULT,
    ADD CONSTRAINT uk_transaction_reference UNIQUE (reference),
    ADD CONSTRAINT uk_transaction_idempotency_key UNIQUE (idempotency_key),
    ADD KEY idx_transaction_status_updated (status, updated_at);

CREATE TABLE outbox_events (
    id CHAR(36) NOT NULL,
    aggregate_id CHAR(36) NOT NULL,
    topic VARCHAR(255) NOT NULL,
    event_key VARCHAR(64) NOT NULL,
    payload VARCHAR(4000) NOT NULL,
    created_at DATETIME(6) NOT NULL,
    sent_at DATETIME(6) NULL,
    PRIMARY KEY (id),
    KEY idx_outbox_pending (sent_at, created_at)
) ENGINE = InnoDB;
