CREATE TABLE IF NOT EXISTS transactions (
    id CHAR(36) NOT NULL,
    account_id CHAR(36) NOT NULL,
    amount DECIMAL(19, 2) NOT NULL,
    country VARCHAR(2) NOT NULL,
    created_at DATETIME(6) NOT NULL,
    currency VARCHAR(3) NOT NULL,
    merchant_category VARCHAR(255) NOT NULL,
    PRIMARY KEY (id),
    KEY idx_transaction_account_date (account_id, created_at)
) ENGINE = InnoDB;
