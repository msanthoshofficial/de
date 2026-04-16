# CASM Data Aggregation Architecture V3: Asynchronous Event-Driven

This document details the **Asynchronous / Independent Source Pipeline Architecture** for the CASM engine. 
Unlike the batch-driven V1 approach, this architecture completely decouples data ingestion from state archiving, allowing individual data sources to update the system at their own speeds without blocking one another.

## 1. System Architecture & Conceptual Data Flow

```mermaid
graph TD
    %% Independent Processing Pipelines
    subgraph "Independent Asynchronous Ingestion Pipelines"
        PipeAV[AV Pipeline \n Reads from Queue/API]
        PipePatch[Patch Pipeline \n Reads from Queue/API]
        PipeVuln[Vuln Pipeline \n Reads from Queue/API]
    end

    %% Live State
    subgraph "Live State Layer"
        TableAV[(domain_av)]
        TablePatch[(domain_patch)]
        TableVuln[(domain_vulnerability)]
        
        PipeAV -->|Upserts constantly| TableAV
        PipePatch -->|Upserts constantly| TablePatch
        PipeVuln -->|Upserts constantly| TableVuln
        
        ViewLive[vw_live_compliance_summary \n Standard Real-Time SQL View]
        
        TableAV -.->|Real-time Join| ViewLive
        TablePatch -.->|Real-time Join| ViewLive
        TableVuln -.->|Real-time Join| ViewLive
    end

    %% Time-Decoupled Snapshot Layer
    subgraph "Time-Decoupled Archiving Layer"
        CronJob((Wall-Clock Job \n pg_cron @ 23:59:00))
        SnapTable[(daily_asset_snapshots \n Partitioned Table)]
        
        CronJob -->|REPEATABLE READ \n Grabs exact time slice| SnapTable
        ViewLive -.->|Reads state| CronJob
    end

    %% UI Output
    subgraph "Dashboard UI"
        DashLive[Live API]
        DashHist[History API]
        
        DashLive -->|Queries current state \n & shows individual speeds| ViewLive
        DashHist -->|Partition pruned queries| SnapTable
    end
```

## 2. Core Differences from Batch Architecture

### A. Independent Source Tracking
Instead of a master `ingestion_batches` table that tracks a heavy 1-hour cycle, **every domain table** has `source_last_updated` and `source_status` columns.
* **UI Benefit:** The dashboard can show "Antivirus data updated 2 mins ago" alongside "Vulnerability data updated 45 mins ago". 
* **Scalability Benefit:** A slow vulnerability scanner does not lock or delay the EDR and AV pipelines.

### B. Standard Views for Real-Time Execution
Because upserts happen asynchronously and continuously, we eliminate the monolithic `MATERIALIZED VIEW`. We rely on heavily indexed base tables queried via a standard `VIEW`. This means zero background refresh locking; as soon as a pipeline writes a byte, the UI sees it instantly.

### C. Time-Decoupled Snapshots (Readable Archives)
Storing readable archives requires freezing moving data. We decouple ingestion entirely. 
* A strict cron job runs at exactly `23:59:00 UTC`.
* It opens a `REPEATABLE READ` transaction.
* Regardless of whether the AV pipeline is currently pushing 1000 rows into the DB, PostgreSQL guarantees the Snapshot job only copies exactly what was committed to the disk as of `23:59:00 UTC`.

## 3. Storage and Scaling Metrics

Scalability is extremely high for ingestion because there are no table-level lock limits across domains.
Storage metrics remain identical to the V1 architecture (approx `2.25 GB` footprint per 30k assets on a 30-day retention cycle) because the shape of the historical snapshot has not changed.

## 4. Policy Engine Execution Latencies

With independent pipeline ingestion, the computation of complex cross-domain policies (e.g. assessing `RulesJSON` logic) is decoupled into an asynchronous Go worker loop (The Delta-Batch or Event-Listener pattern).

Constraints based on conventional `pgBouncer` pooling algorithms (Pool Size: ~50 concurrent connections):
* **Indexed View Read:** Pulling current cross-domain state per asset from `vw_live_compliance_summary`: `~2ms`
* **Go Memory Evaluation:** Application unmarshalling JSON & evaluating rule logic per policy: `~0.5ms`
* **Result UPSERT Write:** Storing results to `ComplianceResult`: `~2ms`

**Execution Time per Asset = 4ms + (`N` * 0.5ms)** (where `N` is the number of distinct policies applied).

For evaluating **`N = 10` policies**: Total compute time is roughly **`~10ms` per asset**. 

Assuming a maximum sustained throughput of 5,000 asset evaluations per second (utilizing 50 concurrent SQL connections), the latency scaling limits are heavily mitigated by decoupled async structures:

| Trigger Scope | 30,000 Asset Enterprise | 100,000 Asset Enterprise |
| :--- | :--- | :--- |
| **1 Component Updates (Delta Trigger)** | **~10ms - 15ms** | **~10ms - 15ms** |
| **Global Trigger (Running 1 Policy)** | **~1.5 Seconds** | **~5 Seconds** |
| **Global Trigger (Running 10 Policies)** | **~6 Seconds** | **~20 Seconds** |

*Note: The vast majority of operations deal strictly with "Delta Triggers" (e.g., AV finishes one asset, it takes 10ms to recompute all policies against that asset). "Global" sweep recalcs only happen if rules manually change.*

## 5. Maintenance Notes
With real-time standard views, Auto-Vacuum configuration is vital. PostgreSQL's autovacuum daemon must be tuned to vacuum `domain_*` tables aggressively to prevent dead-tuple bloat caused by constant rolling upserts.
