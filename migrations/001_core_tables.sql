-- ============================================================
-- Migration 001: Core Domain Tables & Batch Tracking
-- CASM Data Aggregation Engine
-- Author: Auto-generated
-- Date: 2026-04-16
-- ============================================================

BEGIN;

-- ============================================================
-- 1. BATCH TRACKING TABLE
-- Tracks every hourly ingestion cycle with deterministic
-- logical date resolution for midnight-boundary batches.
-- ============================================================
CREATE TABLE IF NOT EXISTS ingestion_batches (
    batch_id        UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    logical_date    DATE NOT NULL,
    started_at      TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    completed_at    TIMESTAMPTZ,
    status          VARCHAR(20) NOT NULL DEFAULT 'running'
                    CHECK (status IN ('running', 'completed', 'failed', 'cancelled')),
    source_type     VARCHAR(100) NOT NULL,
    record_count    INT DEFAULT 0,
    error_message   TEXT,
    metadata        JSONB DEFAULT '{}',
    created_at      TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX idx_batches_logical_date ON ingestion_batches (logical_date);
CREATE INDEX idx_batches_status ON ingestion_batches (status);
CREATE INDEX idx_batches_source_type ON ingestion_batches (source_type);
CREATE INDEX idx_batches_started ON ingestion_batches (started_at DESC);

COMMENT ON TABLE ingestion_batches IS 'Tracks every hourly ingestion cycle with deterministic logical date assignment';
COMMENT ON COLUMN ingestion_batches.logical_date IS 'Business date this batch belongs to (midnight-boundary resolved)';

-- ============================================================
-- 2. LOGICAL DATE RESOLUTION FUNCTION
-- Deterministically assigns a business date to batches that
-- cross the midnight boundary (e.g., 11:55 PM → 12:05 AM).
-- ============================================================
CREATE OR REPLACE FUNCTION resolve_logical_date(batch_start TIMESTAMPTZ)
RETURNS DATE AS $$
BEGIN
    -- Batches starting in the midnight hour (00:00–00:59 UTC)
    -- are attributed to the PREVIOUS business day.
    IF EXTRACT(HOUR FROM batch_start AT TIME ZONE 'UTC') = 0 THEN
        RETURN (batch_start AT TIME ZONE 'UTC' - INTERVAL '1 day')::DATE;
    ELSE
        RETURN (batch_start AT TIME ZONE 'UTC')::DATE;
    END IF;
END;
$$ LANGUAGE plpgsql IMMUTABLE;

COMMENT ON FUNCTION resolve_logical_date(TIMESTAMPTZ) IS 'Resolves midnight-crossing batches to the correct business day';

-- ============================================================
-- 3. DOMAIN TABLE: ANTIVIRUS (AV)
-- ============================================================
CREATE TABLE IF NOT EXISTS domain_av (
    computer_id         UUID NOT NULL REFERENCES computers(computer_id) ON DELETE CASCADE,
    av_product          VARCHAR(255),
    av_version          VARCHAR(128),
    definitions_date    TIMESTAMPTZ,
    definitions_version VARCHAR(128),
    real_time_status    VARCHAR(50) CHECK (real_time_status IN ('enabled', 'disabled', 'unknown', NULL)),
    scan_status         VARCHAR(50),
    last_full_scan      TIMESTAMPTZ,
    last_quick_scan     TIMESTAMPTZ,
    threats_found       INT DEFAULT 0,
    is_compliant        BOOLEAN NOT NULL DEFAULT FALSE,
    payload             JSONB DEFAULT '{}',
    batch_id            UUID NOT NULL REFERENCES ingestion_batches(batch_id),
    ingested_at         TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    PRIMARY KEY (computer_id)
);

COMMENT ON TABLE domain_av IS 'Antivirus compliance state per asset — upserted hourly';

-- ============================================================
-- 4. DOMAIN TABLE: PATCH MANAGEMENT
-- ============================================================
CREATE TABLE IF NOT EXISTS domain_patch (
    computer_id             UUID NOT NULL REFERENCES computers(computer_id) ON DELETE CASCADE,
    total_patches           INT DEFAULT 0,
    pending_patches         INT DEFAULT 0,
    critical_patches        INT DEFAULT 0,
    security_patches        INT DEFAULT 0,
    optional_patches        INT DEFAULT 0,
    last_patch_scan         TIMESTAMPTZ,
    last_patch_install      TIMESTAMPTZ,
    patch_policy_status     VARCHAR(50),
    reboot_pending          BOOLEAN DEFAULT FALSE,
    wsus_status             VARCHAR(50),
    is_compliant            BOOLEAN NOT NULL DEFAULT FALSE,
    payload                 JSONB DEFAULT '{}',
    batch_id                UUID NOT NULL REFERENCES ingestion_batches(batch_id),
    ingested_at             TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    PRIMARY KEY (computer_id)
);

COMMENT ON TABLE domain_patch IS 'Patch management compliance state per asset — upserted hourly';

-- ============================================================
-- 5. DOMAIN TABLE: ENDPOINT DETECTION & RESPONSE (EDR)
-- ============================================================
CREATE TABLE IF NOT EXISTS domain_edr (
    computer_id         UUID NOT NULL REFERENCES computers(computer_id) ON DELETE CASCADE,
    edr_product         VARCHAR(255),
    edr_version         VARCHAR(128),
    agent_status        VARCHAR(50) CHECK (agent_status IN ('active', 'inactive', 'degraded', 'unknown', NULL)),
    last_heartbeat      TIMESTAMPTZ,
    last_policy_update  TIMESTAMPTZ,
    isolation_status    VARCHAR(50),
    sensor_mode         VARCHAR(50),
    detection_count_24h INT DEFAULT 0,
    is_compliant        BOOLEAN NOT NULL DEFAULT FALSE,
    payload             JSONB DEFAULT '{}',
    batch_id            UUID NOT NULL REFERENCES ingestion_batches(batch_id),
    ingested_at         TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    PRIMARY KEY (computer_id)
);

COMMENT ON TABLE domain_edr IS 'EDR agent compliance state per asset — upserted hourly';

-- ============================================================
-- 6. DOMAIN TABLE: DISK ENCRYPTION
-- ============================================================
CREATE TABLE IF NOT EXISTS domain_encryption (
    computer_id             UUID NOT NULL REFERENCES computers(computer_id) ON DELETE CASCADE,
    encryption_product      VARCHAR(255),
    encryption_status       VARCHAR(50) CHECK (encryption_status IN ('encrypted', 'partial', 'none', 'unknown', NULL)),
    algorithm               VARCHAR(128),
    key_protector_type      VARCHAR(128),
    encrypted_drives        INT DEFAULT 0,
    total_drives            INT DEFAULT 0,
    recovery_key_escrowed   BOOLEAN DEFAULT FALSE,
    tpm_status              VARCHAR(50),
    is_compliant            BOOLEAN NOT NULL DEFAULT FALSE,
    payload                 JSONB DEFAULT '{}',
    batch_id                UUID NOT NULL REFERENCES ingestion_batches(batch_id),
    ingested_at             TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    PRIMARY KEY (computer_id)
);

COMMENT ON TABLE domain_encryption IS 'Disk encryption compliance state per asset — upserted hourly';

-- ============================================================
-- 7. DOMAIN TABLE: VULNERABILITY MANAGEMENT
-- ============================================================
CREATE TABLE IF NOT EXISTS domain_vulnerability (
    computer_id         UUID NOT NULL REFERENCES computers(computer_id) ON DELETE CASCADE,
    critical_count      INT DEFAULT 0,
    high_count          INT DEFAULT 0,
    medium_count        INT DEFAULT 0,
    low_count           INT DEFAULT 0,
    info_count          INT DEFAULT 0,
    exploitable_count   INT DEFAULT 0,
    last_scan_time      TIMESTAMPTZ,
    scanner_product     VARCHAR(255),
    scanner_version     VARCHAR(128),
    scan_profile        VARCHAR(255),
    is_compliant        BOOLEAN NOT NULL DEFAULT FALSE,
    payload             JSONB DEFAULT '{}',
    batch_id            UUID NOT NULL REFERENCES ingestion_batches(batch_id),
    ingested_at         TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    PRIMARY KEY (computer_id)
);

COMMENT ON TABLE domain_vulnerability IS 'Vulnerability scan compliance state per asset — upserted hourly';

COMMIT;
