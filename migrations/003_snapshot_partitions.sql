-- ============================================================
-- Migration 003: Historical Snapshot Tables (Range-Partitioned)
-- Stores the finalized end-of-day state of every asset
-- Partitioned by snapshot_date (monthly partitions)
-- ============================================================

BEGIN;

-- ============================================================
-- 1. PARTITIONED SNAPSHOT TABLE
-- ============================================================
CREATE TABLE IF NOT EXISTS daily_asset_snapshots (
    snapshot_date           DATE NOT NULL,
    computer_id             UUID NOT NULL,

    -- Denormalized identity (no joins needed for reads)
    computer_name           VARCHAR(255),
    serial_number           VARCHAR(255),
    canonical_identifier    VARCHAR(255),

    -- Per-domain compliance flags
    av_compliant            BOOLEAN DEFAULT FALSE,
    patch_compliant         BOOLEAN DEFAULT FALSE,
    edr_compliant           BOOLEAN DEFAULT FALSE,
    encryption_compliant    BOOLEAN DEFAULT FALSE,
    vuln_compliant          BOOLEAN DEFAULT FALSE,
    overall_compliant       BOOLEAN DEFAULT FALSE,

    -- Domain detail summaries (JSONB for flexible schema)
    av_summary              JSONB DEFAULT '{}',
    patch_summary           JSONB DEFAULT '{}',
    edr_summary             JSONB DEFAULT '{}',
    encryption_summary      JSONB DEFAULT '{}',
    vuln_summary            JSONB DEFAULT '{}',

    -- Canonical attributes snapshot (for historical filtering)
    attributes              JSONB DEFAULT '{}',

    -- Employee context snapshot (denormalized for historical accuracy)
    employee_name           VARCHAR(255),
    department              VARCHAR(255),
    work_email              VARCHAR(255),

    -- Metadata
    batch_id                UUID,
    snapshot_created_at     TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    PRIMARY KEY (snapshot_date, computer_id)
) PARTITION BY RANGE (snapshot_date);

COMMENT ON TABLE daily_asset_snapshots IS 'End-of-day asset compliance snapshots. Range-partitioned by month.';

-- ============================================================
-- 2. AUTO-PARTITION CREATION FUNCTION
-- Creates monthly partitions for a given date range
-- ============================================================
CREATE OR REPLACE FUNCTION create_snapshot_partition(
    p_year INT,
    p_month INT
) RETURNS TEXT AS $$
DECLARE
    partition_name TEXT;
    start_date DATE;
    end_date DATE;
BEGIN
    partition_name := format('daily_asset_snapshots_%s_%s',
        p_year, LPAD(p_month::TEXT, 2, '0'));
    start_date := make_date(p_year, p_month, 1);
    end_date := start_date + INTERVAL '1 month';

    -- Check if partition already exists
    IF EXISTS (
        SELECT 1 FROM pg_class WHERE relname = partition_name
    ) THEN
        RETURN format('Partition %s already exists', partition_name);
    END IF;

    EXECUTE format(
        'CREATE TABLE %I PARTITION OF daily_asset_snapshots
         FOR VALUES FROM (%L) TO (%L)',
        partition_name, start_date, end_date
    );

    -- Create local indexes on the partition
    EXECUTE format(
        'CREATE INDEX %I ON %I (overall_compliant)',
        'idx_' || partition_name || '_overall', partition_name
    );

    EXECUTE format(
        'CREATE INDEX %I ON %I USING GIN (attributes jsonb_path_ops)',
        'idx_' || partition_name || '_attrs', partition_name
    );

    EXECUTE format(
        'CREATE INDEX %I ON %I (department)',
        'idx_' || partition_name || '_dept', partition_name
    );

    RETURN format('Created partition %s [%s, %s)', partition_name, start_date, end_date);
END;
$$ LANGUAGE plpgsql;

-- ============================================================
-- 3. GENERATE 12 MONTHS OF PARTITIONS (current + 11 forward)
-- ============================================================
DO $$
DECLARE
    cur_date DATE := date_trunc('month', CURRENT_DATE)::DATE;
    i INT;
BEGIN
    FOR i IN 0..11 LOOP
        PERFORM create_snapshot_partition(
            EXTRACT(YEAR FROM cur_date + (i || ' months')::INTERVAL)::INT,
            EXTRACT(MONTH FROM cur_date + (i || ' months')::INTERVAL)::INT
        );
    END LOOP;
END;
$$;

-- ============================================================
-- 4. FUNCTION TO AUTO-CREATE NEXT MONTH'S PARTITION
-- Schedule via pg_cron on the 25th of each month
-- ============================================================
CREATE OR REPLACE FUNCTION ensure_future_partitions(months_ahead INT DEFAULT 3)
RETURNS VOID AS $$
DECLARE
    target_date DATE;
    i INT;
BEGIN
    FOR i IN 1..months_ahead LOOP
        target_date := date_trunc('month', CURRENT_DATE + (i || ' months')::INTERVAL)::DATE;
        PERFORM create_snapshot_partition(
            EXTRACT(YEAR FROM target_date)::INT,
            EXTRACT(MONTH FROM target_date)::INT
        );
    END LOOP;
END;
$$ LANGUAGE plpgsql;

COMMENT ON FUNCTION ensure_future_partitions(INT) IS 'Pre-creates monthly partitions. Run monthly via pg_cron.';

-- ============================================================
-- 5. SNAPSHOT RETENTION — DROP OLD PARTITIONS
-- Drops partitions older than retention_days
-- ============================================================
CREATE OR REPLACE FUNCTION drop_old_snapshot_partitions(retention_days INT DEFAULT 30)
RETURNS TABLE(dropped_partition TEXT) AS $$
DECLARE
    cutoff_date DATE := CURRENT_DATE - retention_days;
    rec RECORD;
    partition_start DATE;
BEGIN
    FOR rec IN
        SELECT c.relname AS partition_name,
               pg_get_expr(c.relpartbound, c.oid) AS bound_expr
        FROM pg_class c
        JOIN pg_inherits i ON i.inhrelid = c.oid
        WHERE i.inhparent = 'daily_asset_snapshots'::regclass
        ORDER BY c.relname
    LOOP
        -- Extract start date from partition bound expression
        -- Format: "FOR VALUES FROM ('2026-01-01') TO ('2026-02-01')"
        partition_start := substring(rec.bound_expr FROM '''(\d{4}-\d{2}-\d{2})''')::DATE;

        IF partition_start + INTERVAL '1 month' <= cutoff_date THEN
            EXECUTE format('DROP TABLE IF EXISTS %I', rec.partition_name);
            dropped_partition := rec.partition_name;
            RETURN NEXT;
        END IF;
    END LOOP;
END;
$$ LANGUAGE plpgsql;

COMMENT ON FUNCTION drop_old_snapshot_partitions(INT) IS 'Drops snapshot partitions older than N days. Schedule via pg_cron.';

COMMIT;
