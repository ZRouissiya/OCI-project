CREATE TABLE IF NOT EXISTS accounts (
    id CHAR(36) NOT NULL,
    balance DOUBLE NOT NULL,
    currency VARCHAR(3) NOT NULL,
    customer_reference VARCHAR(255) NOT NULL,
    status ENUM('ACTIVE', 'BLOCKED') NOT NULL,
    PRIMARY KEY (id)
) ENGINE = InnoDB;
