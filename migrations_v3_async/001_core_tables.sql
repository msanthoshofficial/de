-- ============================================================
-- Migration 001 V3: Async Core Domain Tables
-- CASM Data Aggregation Engine
-- No master batch table. Features independent source tracking.
-- ============================================================

BEGIN;

-- ============================================================
-- 1. DOMAIN TABLE: ANTIVIRUS (AV)
-- ============================================================
CREATE TABLE IF NOT EXISTS domain_av (
    computer_id         UUID NOT NULL REFERENCES computers(computer_id) ON DELETE CASCADE,
    av_product          VARCHAR(255),
    av_version          VARCHAR(128),
    definitions_date    TIMESTAMPTZ,
    real_time_status    VARCHAR(50),
    scan_status         VARCHAR(50),
    is_compliant        BOOLEAN NOT NULL DEFAULT FALSE,
    payload             JSONB DEFAULT '{}',
    
    -- Independent ingestion tracking
    source_status       VARCHAR(50) DEFAULT 'ok',
    source_last_updated TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    
    PRIMARY KEY (computer_id)
);

-- ============================================================
-- 2. DOMAIN TABLE: PATCH MANAGEMENT
-- ============================================================
CREATE TABLE IF NOT EXISTS domain_patch (
    computer_id             UUID NOT NULL REFERENCES computers(computer_id) ON DELETE CASCADE,
    pending_patches         INT DEFAULT 0,
    critical_patches        INT DEFAULT 0,
    last_patch_scan         TIMESTAMPTZ,
    patch_policy_status     VARCHAR(50),
    reboot_pending          BOOLEAN DEFAULT FALSE,
    is_compliant            BOOLEAN NOT NULL DEFAULT FALSE,
    payload                 JSONB DEFAULT '{}',

    -- Independent ingestion tracking
    source_status           VARCHAR(50) DEFAULT 'ok',
    source_last_updated     TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    
    PRIMARY KEY (computer_id)
);

-- ============================================================
-- 3. DOMAIN TABLE: ENDPOINT DETECTION & RESPONSE (EDR)
-- ============================================================
CREATE TABLE IF NOT EXISTS domain_edr (
    computer_id         UUID NOT NULL REFERENCES computers(computer_id) ON DELETE CASCADE,
    edr_product         VARCHAR(255),
    agent_status        VARCHAR(50),
    last_heartbeat      TIMESTAMPTZ,
    isolation_status    VARCHAR(50),
    is_compliant        BOOLEAN NOT NULL DEFAULT FALSE,
    payload             JSONB DEFAULT '{}',

    -- Independent ingestion tracking
    source_status       VARCHAR(50) DEFAULT 'ok',
    source_last_updated TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    
    PRIMARY KEY (computer_id)
);

-- ============================================================
-- 4. DOMAIN TABLE: DISK ENCRYPTION
-- ============================================================
CREATE TABLE IF NOT EXISTS domain_encryption (
    computer_id             UUID NOT NULL REFERENCES computers(computer_id) ON DELETE CASCADE,
    encryption_product      VARCHAR(255),
    encryption_status       VARCHAR(50),
    algorithm               VARCHAR(128),
    is_compliant            BOOLEAN NOT NULL DEFAULT FALSE,
    payload                 JSONB DEFAULT '{}',

    -- Independent ingestion tracking
    source_status           VARCHAR(50) DEFAULT 'ok',
    source_last_updated     TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    
    PRIMARY KEY (computer_id)
);

-- ============================================================
-- 5. DOMAIN TABLE: VULNERABILITY MANAGEMENT
-- ============================================================
CREATE TABLE IF NOT EXISTS domain_vulnerability (
    computer_id         UUID NOT NULL REFERENCES computers(computer_id) ON DELETE CASCADE,
    critical_count      INT DEFAULT 0,
    high_count          INT DEFAULT 0,
    medium_count        INT DEFAULT 0,
    low_count           INT DEFAULT 0,
    last_scan_time      TIMESTAMPTZ,
    scanner_product     VARCHAR(255),
    is_compliant        BOOLEAN NOT NULL DEFAULT FALSE,
    payload             JSONB DEFAULT '{}',

    -- Independent ingestion tracking
    source_status       VARCHAR(50) DEFAULT 'ok',
    source_last_updated TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    
    PRIMARY KEY (computer_id)
);

COMMIT;
