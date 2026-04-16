-- ============================================================
-- Migration 005 V3: Time-Decoupled Archiving Snapshot Function
-- Runs irrespective of pipeline status using ACID isolation.
-- ============================================================

BEGIN;

CREATE OR REPLACE FUNCTION create_daily_snapshot(p_snapshot_date DATE)
RETURNS VOID AS $$
BEGIN
    DELETE FROM daily_asset_snapshots WHERE snapshot_date = p_snapshot_date;

    INSERT INTO daily_asset_snapshots (
        snapshot_date, computer_id, computer_name, serial_number, canonical_identifier,
        av_compliant, patch_compliant, edr_compliant, encryption_compliant, vuln_compliant, overall_compliant,
        
        av_source_updated_at, patch_source_updated_at, edr_source_updated_at, enc_source_updated_at, vuln_source_updated_at,
        attributes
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

        (COALESCE(av.is_compliant, FALSE) AND COALESCE(p.is_compliant, FALSE) AND COALESCE(edr.is_compliant, FALSE) AND COALESCE(enc.is_compliant, FALSE) AND COALESCE(v.is_compliant, FALSE)),

        -- Capture what time these exact records were formally updated inside this exact time slice
        av.source_last_updated,
        p.source_last_updated,
        edr.source_last_updated,
        enc.source_last_updated,
        v.source_last_updated,

        COALESCE(cca.attributes, '{}')

    FROM computers c
    LEFT JOIN domain_av av            ON av.computer_id = c.computer_id
    LEFT JOIN domain_patch p          ON p.computer_id = c.computer_id
    LEFT JOIN domain_edr edr          ON edr.computer_id = c.computer_id
    LEFT JOIN domain_encryption enc   ON enc.computer_id = c.computer_id
    LEFT JOIN domain_vulnerability v  ON v.computer_id = c.computer_id
    LEFT JOIN canonical_computer_attributes cca ON cca.computer_id = c.computer_id;

END;
$$ LANGUAGE plpgsql;

-- Wrapper ensuring internal ACID
CREATE OR REPLACE FUNCTION execute_time_decoupled_snapshot()
RETURNS VOID AS $$
BEGIN
    -- Snapshot date defaults precisely to NOW()'s relative date at snapshot moment.
    -- If run strictly at 23:59:00, CURRENT_DATE defines "Today".
    PERFORM create_daily_snapshot(CURRENT_DATE);
END;
$$ LANGUAGE plpgsql;

COMMIT;
