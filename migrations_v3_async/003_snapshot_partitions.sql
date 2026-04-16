-- ============================================================
-- Migration 003 V3: Historical Snapshot Partitions
-- Identical partition mechanics mapping isolated history paths
-- ============================================================

BEGIN;

CREATE TABLE IF NOT EXISTS daily_asset_snapshots (
    snapshot_date           DATE NOT NULL,
    computer_id             UUID NOT NULL,

    -- Denormalized identity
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

    -- Domain detail summaries
    av_summary              JSONB DEFAULT '{}',
    patch_summary           JSONB DEFAULT '{}',
    edr_summary             JSONB DEFAULT '{}',
    encryption_summary      JSONB DEFAULT '{}',
    vuln_summary            JSONB DEFAULT '{}',
    attributes              JSONB DEFAULT '{}',

    -- Async Ingestion timing metadata at snapshot moment
    av_source_updated_at    TIMESTAMPTZ,
    patch_source_updated_at TIMESTAMPTZ,
    edr_source_updated_at   TIMESTAMPTZ,
    enc_source_updated_at   TIMESTAMPTZ,
    vuln_source_updated_at  TIMESTAMPTZ,

    snapshot_created_at     TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    PRIMARY KEY (snapshot_date, computer_id)
) PARTITION BY RANGE (snapshot_date);


-- ============================================================
-- AUTO-PARTITION LOGIC & RETENTION (30 DAYS)
-- ============================================================
CREATE OR REPLACE FUNCTION create_snapshot_partition(p_year INT, p_month INT) RETURNS TEXT AS $$
DECLARE
    partition_name TEXT;
    start_date DATE;
    end_date DATE;
BEGIN
    partition_name := format('daily_asset_snapshots_%s_%s', p_year, LPAD(p_month::TEXT, 2, '0'));
    start_date := make_date(p_year, p_month, 1);
    end_date := start_date + INTERVAL '1 month';

    IF EXISTS (SELECT 1 FROM pg_class WHERE relname = partition_name) THEN RETURN 'Exists'; END IF;

    EXECUTE format('CREATE TABLE %I PARTITION OF daily_asset_snapshots FOR VALUES FROM (%L) TO (%L)', partition_name, start_date, end_date);
    EXECUTE format('CREATE INDEX %I ON %I (overall_compliant)', 'idx_' || partition_name || '_overall', partition_name);
    EXECUTE format('CREATE INDEX %I ON %I USING GIN (attributes jsonb_path_ops)', 'idx_' || partition_name || '_attrs', partition_name);
    RETURN 'Created';
END;
$$ LANGUAGE plpgsql;

-- Pre-generate 12 months
DO $$
DECLARE cur_date DATE := date_trunc('month', CURRENT_DATE)::DATE; i INT;
BEGIN
    FOR i IN 0..11 LOOP
        PERFORM create_snapshot_partition(
            EXTRACT(YEAR FROM cur_date + (i || ' months')::INTERVAL)::INT,
            EXTRACT(MONTH FROM cur_date + (i || ' months')::INTERVAL)::INT
        );
    END LOOP;
END;
$$;

-- Native 30-day drop
CREATE OR REPLACE FUNCTION drop_old_snapshot_partitions(retention_days INT DEFAULT 30) RETURNS VOID AS $$
DECLARE
    cutoff_date DATE := CURRENT_DATE - retention_days;
    rec RECORD; partition_start DATE;
BEGIN
    FOR rec IN SELECT c.relname AS p_name, pg_get_expr(c.relpartbound, c.oid) AS b_expr FROM pg_class c JOIN pg_inherits i ON i.inhrelid = c.oid WHERE i.inhparent = 'daily_asset_snapshots'::regclass
    LOOP
        partition_start := substring(rec.b_expr FROM '''(\d{4}-\d{2}-\d{2})''')::DATE;
        IF partition_start + INTERVAL '1 month' <= cutoff_date THEN
            EXECUTE format('DROP TABLE IF EXISTS %I', rec.p_name);
        END IF;
    END LOOP;
END;
$$ LANGUAGE plpgsql;

COMMIT;
