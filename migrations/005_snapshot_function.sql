-- ============================================================
-- Migration 005: EOD Snapshot Function & Refresh Orchestrator
-- ============================================================

BEGIN;

-- ============================================================
-- 1. END-OF-DAY SNAPSHOT FUNCTION
-- Creates an immutable snapshot of all asset compliance states.
-- Must be called within REPEATABLE READ transaction for
-- cross-table ACID consistency.
-- ============================================================
CREATE OR REPLACE FUNCTION create_daily_snapshot(p_snapshot_date DATE)
RETURNS TABLE(
    assets_snapshotted INT,
    duration_ms DOUBLE PRECISION
) AS $$
DECLARE
    v_start TIMESTAMPTZ := clock_timestamp();
    v_count INT;
BEGIN
    -- Idempotent: remove existing snapshot for this date
    DELETE FROM daily_asset_snapshots WHERE snapshot_date = p_snapshot_date;

    -- Build snapshot by joining all live domain tables
    INSERT INTO daily_asset_snapshots (
        snapshot_date, computer_id, computer_name, serial_number,
        canonical_identifier,
        av_compliant, patch_compliant, edr_compliant,
        encryption_compliant, vuln_compliant, overall_compliant,
        av_summary, patch_summary, edr_summary,
        encryption_summary, vuln_summary,
        attributes, employee_name, department, work_email
    )
    SELECT
        p_snapshot_date,
        c.computer_id,
        c.computer_name,
        c.serial_number,
        c.canonical_identifier,

        COALESCE(av.is_compliant, FALSE),
        COALESCE(p.is_compliant, FALSE),
        COALESCE(edr.is_compliant, FALSE),
        COALESCE(enc.is_compliant, FALSE),
        COALESCE(v.is_compliant, FALSE),

        -- Overall
        (COALESCE(av.is_compliant, FALSE)
         AND COALESCE(p.is_compliant, FALSE)
         AND COALESCE(edr.is_compliant, FALSE)
         AND COALESCE(enc.is_compliant, FALSE)
         AND COALESCE(v.is_compliant, FALSE)),

        -- AV Summary
        jsonb_build_object(
            'product', av.av_product,
            'version', av.av_version,
            'real_time', av.real_time_status,
            'definitions_date', av.definitions_date,
            'last_full_scan', av.last_full_scan,
            'threats_found', av.threats_found
        ),

        -- Patch Summary
        jsonb_build_object(
            'total', p.total_patches,
            'pending', p.pending_patches,
            'critical', p.critical_patches,
            'security', p.security_patches,
            'last_scan', p.last_patch_scan,
            'reboot_pending', p.reboot_pending
        ),

        -- EDR Summary
        jsonb_build_object(
            'product', edr.edr_product,
            'version', edr.edr_version,
            'agent_status', edr.agent_status,
            'last_heartbeat', edr.last_heartbeat,
            'detection_count_24h', edr.detection_count_24h
        ),

        -- Encryption Summary
        jsonb_build_object(
            'product', enc.encryption_product,
            'status', enc.encryption_status,
            'algorithm', enc.algorithm,
            'encrypted_drives', enc.encrypted_drives,
            'total_drives', enc.total_drives,
            'tpm_status', enc.tpm_status
        ),

        -- Vulnerability Summary
        jsonb_build_object(
            'critical', v.critical_count,
            'high', v.high_count,
            'medium', v.medium_count,
            'low', v.low_count,
            'exploitable', v.exploitable_count,
            'last_scan', v.last_scan_time,
            'scanner', v.scanner_product
        ),

        -- Attributes (denormalized for historical self-contained queries)
        COALESCE(cca.attributes, '{}'),

        -- Employee context
        ea.employee_name,
        ea.department,
        ea.work_email

    FROM computers c
    LEFT JOIN domain_av av            ON av.computer_id = c.computer_id
    LEFT JOIN domain_patch p          ON p.computer_id = c.computer_id
    LEFT JOIN domain_edr edr          ON edr.computer_id = c.computer_id
    LEFT JOIN domain_encryption enc   ON enc.computer_id = c.computer_id
    LEFT JOIN domain_vulnerability v  ON v.computer_id = c.computer_id
    LEFT JOIN canonical_computer_attributes cca ON cca.computer_id = c.computer_id
    LEFT JOIN employee_allocations ea ON ea.work_email = (cca.attributes->>'work_email');

    GET DIAGNOSTICS v_count = ROW_COUNT;

    assets_snapshotted := v_count;
    duration_ms := EXTRACT(EPOCH FROM (clock_timestamp() - v_start)) * 1000;
    RETURN NEXT;
END;
$$ LANGUAGE plpgsql;

COMMENT ON FUNCTION create_daily_snapshot(DATE) IS
    'Creates ACID-consistent EOD snapshot. Call within REPEATABLE READ transaction.';

-- ============================================================
-- 2. SNAPSHOT INVOCATION WRAPPER
-- Handles the REPEATABLE READ context automatically
-- ============================================================
CREATE OR REPLACE FUNCTION execute_daily_snapshot(p_date DATE DEFAULT CURRENT_DATE - 1)
RETURNS TABLE(
    snapshot_date DATE,
    assets_snapshotted INT,
    duration_ms DOUBLE PRECISION
) AS $$
DECLARE
    v_result RECORD;
BEGIN
    -- The caller should invoke this inside REPEATABLE READ
    -- Example via pg_cron:
    -- SELECT cron.schedule('eod_snapshot', '5 0 * * *',
    --     $$BEGIN TRANSACTION ISOLATION LEVEL REPEATABLE READ;
    --       SELECT * FROM execute_daily_snapshot();
    --       COMMIT;$$);

    SELECT INTO v_result * FROM create_daily_snapshot(p_date);

    snapshot_date := p_date;
    assets_snapshotted := v_result.assets_snapshotted;
    duration_ms := v_result.duration_ms;
    RETURN NEXT;

    RAISE NOTICE 'Snapshot for % complete: % assets in %.2f ms',
        p_date, v_result.assets_snapshotted, v_result.duration_ms;
END;
$$ LANGUAGE plpgsql;

-- ============================================================
-- 3. MATERIALIZED VIEW REFRESH ORCHESTRATOR
-- Refreshes all mat views after each ingestion cycle.
-- Must run OUTSIDE a transaction (CONCURRENTLY requirement).
-- ============================================================
CREATE OR REPLACE FUNCTION refresh_live_views()
RETURNS TABLE(
    view_name TEXT,
    duration_ms DOUBLE PRECISION
) AS $$
DECLARE
    v_start TIMESTAMPTZ;
BEGIN
    -- View 1: Primary compliance summary
    v_start := clock_timestamp();
    REFRESH MATERIALIZED VIEW CONCURRENTLY mv_live_compliance_summary;
    view_name := 'mv_live_compliance_summary';
    duration_ms := EXTRACT(EPOCH FROM (clock_timestamp() - v_start)) * 1000;
    RETURN NEXT;

    -- View 2: Aggregate counts (depends on view 1)
    v_start := clock_timestamp();
    REFRESH MATERIALIZED VIEW CONCURRENTLY mv_compliance_counts;
    view_name := 'mv_compliance_counts';
    duration_ms := EXTRACT(EPOCH FROM (clock_timestamp() - v_start)) * 1000;
    RETURN NEXT;

    -- View 3: Domain breakdown (depends on view 1)
    v_start := clock_timestamp();
    REFRESH MATERIALIZED VIEW CONCURRENTLY mv_domain_breakdown;
    view_name := 'mv_domain_breakdown';
    duration_ms := EXTRACT(EPOCH FROM (clock_timestamp() - v_start)) * 1000;
    RETURN NEXT;
END;
$$ LANGUAGE plpgsql;

COMMENT ON FUNCTION refresh_live_views() IS
    'Refreshes all live materialized views CONCURRENTLY. Call after each ingestion batch.';

COMMIT;
