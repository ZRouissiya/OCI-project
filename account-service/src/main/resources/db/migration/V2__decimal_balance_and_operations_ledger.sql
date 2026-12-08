ALTER TABLE accounts MODIFY balance DECIMAL(19, 2) NOT NULL;

CREATE TABLE balance_operations (
    reference VARCHAR(64) NOT NULL,
    account_id CHAR(36) NOT NULL,
    counterparty_account_id CHAR(36) NULL,
    type ENUM('BALANCE_CHANGE', 'TRANSFER') NOT NULL,
    amount DECIMAL(19, 2) NOT NULL,
    status ENUM('APPLIED', 'REVERSED', 'CANCELLED') NOT NULL,
    created_at DATETIME(6) NOT NULL,
    updated_at DATETIME(6) NOT NULL,
    PRIMARY KEY (reference),
    KEY idx_operation_account (account_id, created_at)
) ENGINE = InnoDB;
