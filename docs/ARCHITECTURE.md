# CASM Data Aggregation & Analytics Engine Architecture

This document provides a comprehensive overview of the CASM (Cyber Asset Attack Surface Management) Data Engine, focusing on the high-performance PostgreSQL architecture.

## 1. System Architecture & Data Flow

The system employs a dual-read-path architecture to cleanly separate the complex operational "Live Status" from immutable "Historical Snapshots". 

```mermaid
graph TD
    %% Ingestion Flow
    subgraph "Ingestion Pipeline"
        IngestAPI[Hourly Ingestion API / Batch Process]
        IngestAPI -->|Upserts via ON CONFLICT| LiveTables
    end

    %% Live State
    subgraph "Live State Layer"
        LiveTables[Domain Tables: \n domain_av, domain_patch, \n domain_edr, ...]
        MatViews[Materialized Views: \n mv_live_compliance_summary, \n mv_compliance_counts]
        
        LiveTables -.->|REFRESH CONCURRENTLY \n trigger post-ingest| MatViews
    end

    %% Snapshot Layer
    subgraph "Historical Persistence Layer"
        CronJob((pg_cron Job \n run at 00:05 UTC))
        SnapTable[(daily_asset_snapshots \n BASE TABLE)]
        
        Part1[\daily_asset_snapshots_2026_04\]
        Part2[\daily_asset_snapshots_2026_05\]
        Part3[\daily_asset_snapshots_2026_06\]
        
        SnapTable --- Part1
        SnapTable --- Part2
        SnapTable --- Part3
        
        CronJob -->|REPEATABLE READ \n SNAPSHOT JOB| SnapTable
        LiveTables -.->|Reads state for snapshot| CronJob
    end

    %% Query API
    subgraph "Query & Dashboard API"
        DashLive[Live API \n Dynamic GIN Filters]
        DashHist[History API \n Partition Pruning + Filters]
        
        DashLive -->|Live Queries| MatViews
        DashHist -->|Historical Queries| SnapTable
    end
```

## 2. Partitioning Strategy

Historical snapshots represent millions of rows per month. To query these efficiently without full table scans, we use **Range Partitioning**.

```mermaid
classDiagram
    class daily_asset_snapshots {
        <<Partitioned Table>>
        +DATE snapshot_date (PK)
        +UUID computer_id (PK)
        +JSONB attributes
        ... compliance fields
    }
    
    class daily_asset_snapshots_2026_04 {
        <<Partition>>
        FOR VALUES FROM ('2026-04-01')
        TO ('2026-05-01')
    }
    class daily_asset_snapshots_2026_05 {
        <<Partition>>
        FOR VALUES FROM ('2026-05-01')
        TO ('2026-06-01')
    }
    
    daily_asset_snapshots <|-- daily_asset_snapshots_2026_04
    daily_asset_snapshots <|-- daily_asset_snapshots_2026_05
```

When querying `WHERE snapshot_date = '2026-04-15'`, the PostgreSQL query planner implicitly skips (prunes) all partitions besides the `_2026_04` table. This keeps historical query times constant regardless of how many months of data are retained.

---

## 3. Storage Estimates and Scalability

With raw payloads mapped to `JSONB`, we can estimate baseline operational storage. We assume average sizes:
- Live Domain Rows: ~2 KB total across all domains per asset (including `JSONB` overflow payloads)
- Canonical Attributes: ~3 KB per asset
- Snapshot Row: ~2.5 KB per asset/day (flattened attributes + domain summary JSONs)

*Note: GIN indexes add ~1.5x up to 2x overhead on top of raw table data due to the inverted mappings.*

### Scenario A: 30,000 Assets
- **Live State Tables (Domain + Canonical):** ~150 MB 
- **Materialized Views:** ~100 MB
- **Daily Snapshot Generation:** ~75 MB per day
- **Monthly Snapshot Storage:** 75 MB * 30 = 2.25 GB
- **30-Day Retention Limit:** ~2.25 GB
- **Estimated Database Size (including GIN/B-Tree Indexes):** ~20 GB to 25 GB

### Scenario B: 100,000 Assets
- **Live State Tables (Domain + Canonical):** ~500 MB
- **Materialized Views:** ~350 MB
- **Daily Snapshot Generation:** ~250 MB per day
- **Monthly Snapshot Storage:** 250 MB * 30 = 7.5 GB
- **30-Day Retention Limit:** ~7.5 GB
- **Estimated Database Size (including GIN/B-Tree Indexes):** ~60 GB to 80 GB

### Scalability Considerations
At **100K+ assets**, the current model is highly scalable because:
1. Operations on live data use `ON CONFLICT` constraints against heavily indexed UUIDs.
2. The Live UI searches against an already-materialized, flattened snapshot.
3. Historical queries will exclusively hit **one monthly partition**, scanning at most 3M rows bounded by an efficient GIN `jsonb_path_ops` index.

---

## 4. Required Tech Stack, Tools & Plugins

### Database Layer
- **PostgreSQL 14+** (v15 or v16 highly recommended for advanced partition routing).
- **pg_cron Plugin**: Must be installed on the Postgres host to allow native SQL job scheduling without external worker processes. Required for zero-downtime daily snapshotting.
- **pgBouncer**: Critical. Deployed in `transaction` pooling mode to restrict the actual DB max connections to <100, preventing application-level connection exhaustion.

### Go Application Layer
- **GORM Plugins:** Standard Postgres driver. No soft-deletes (`gorm.DeletedAt`), to prevent index bloating on domain tables.
- **Driver settings:** Prepared statements (`PrepareStmt: false`) MUST be disabled to work alongside pgBouncer in transaction mode.

---

## 5. Deployment Infrastructure (Podman/Docker Local Example)

To locally test this layout including `pg_cron` without a managed provider, use the `Containerfile` and `docker-compose.yml` specs below.
