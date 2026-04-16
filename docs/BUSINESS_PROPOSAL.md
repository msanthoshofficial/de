# Executive Proposal: CASM Data Processing Architecture

This document provides a high-level, business-focused comparison between the two primary data architecture strategies for the Continuous Attack Surface Management (CASM) platform. 

The goal of both architectures is to ingest millions of security records (Antivirus, Patch, EDR, Vulnerabilities) every hour, render them immediately on a "Live" dashboard, and store them efficiently for a 30-day "Historical" compliance view.

---

## Architecture 1: The "Batch" Model (Synchronous)

In the Batch Model, data ingestion is treated as a single, coordinated cycle. Think of this like a **freight train**—all the cargo (data from different security tools) must be loaded onto the train before it can depart and update the dashboard.

```mermaid
graph LR
    %% Arch 1 Diagram
    subgraph "The 1-Hour Batch Cycle"
        direction LR
        AV[AV Data] --> Wait{Wait for All<br/>to Complete}
        Patch[Patch Data] --> Wait
        Vuln[Vuln Data] --> Wait
        
        Wait --> Update[Refresh Dashboard<br/>All at Once]
        Update --> Snapshot[Save Daily<br/>Archive File]
    end
    
    style Wait fill:#f9d0c4,stroke:#333,stroke-width:2px,color:black
    style Update fill:#d4edda,stroke:#333,stroke-width:2px,color:black
```

### Business Implications of the Batch Model
* **The "Slowest Link" Problem:** If the Vulnerability scanner is running slow and takes 45 minutes, the Antivirus data (which finished in 2 minutes) is hidden from the dashboard until everything is done.
* **All-or-Nothing Updates:** The user hits refresh and the whole dashboard updates at once, precisely once an hour.
* **Simpler Archiving:** Because the system pauses to update the dashboard as a block, taking the daily historical snapshot is very straightforward.

---

## Architecture 2: The "Continuous" Model (Asynchronous)

In the Continuous Model, we decouple every security tool. Think of this as a **multi-lane highway**—fast vehicles (AV data) can speed ahead, while slower heavy trucks (Vulnerability data) take their time. They don't block each other.

```mermaid
graph LR
    %% Arch 2 Diagram
    subgraph "Independent Data Streams"
        direction LR
        AV[AV Data Stream] -->|Updates Instantly| Dashboard((Live Dashboard))
        Patch[Patch Data Stream] -->|Updates Instantly| Dashboard
        Vuln[Vuln Data Stream] -->|Updates Instantly| Dashboard
    end
    
    subgraph "Time-Locked Archiving"
        Clock((Midnight<br/>Clock Strike)) -->|Takes Instant Photo| Archive[(Historical<br/>30-Day Archive)]
        Dashboard -.->|Reads state| Archive
    end
    
    style Dashboard fill:#cce5ff,stroke:#333,stroke-width:2px,color:black
    style Clock fill:#fff3cd,stroke:#333,stroke-width:2px,color:black
```

### Business Implications of the Continuous Model
* **Real-Time Responsiveness:** As soon as a single system finish processing, it appears on the dashboard immediately. 
* **Transparency:** The dashboard can show granular health metrics (e.g., *"Antivirus data is 2 minutes old; Vulnerability data is 40 minutes old"*), increasing trust in the platform.
* **Fail-Safe Isolation:** If the EDR scanner goes offline and stops sending data, the rest of the dashboard continues updating normally.
* **Decoupled Archiving:** Instead of waiting for a batch to end, a robotic process takes a "photograph" of the database exactly at 11:59 PM every night to create the compliance archive, regardless of what's currently flowing in.

---

## Side-by-Side Comparison

| Feature | Architecture 1: "Batch" | Architecture 2: "Continuous" |
| :--- | :--- | :--- |
| **Data Freshness** | Delayed (Waiting on the slowest tool limit). | **Instant** (Updates as soon as it arrives). |
| **Bottleneck Risk** | High. Slow source slows the whole system. | **None**. Pipelines are 100% independent. |
| **Transparency (UI)**| Shows single "Last Updated" timestamp for the whole system. | Shows **per-tool** timestamps (e.g., AV updated 1 min ago). |
| **Scalability** | Medium. Requires massive compute to process batches concurrently. | **Very High**. Load is naturally spread out continuously. |
| **Failure Blast Radius**| Broad. A crash in one pipeline can stop the entire 1-hour batch update. | **Isolated**. If the Patch feed fails, AV and EDR keep updating. |
| **Engineering Complexity**| Medium. SQL relies heavily on Materialized View locking mechanisms. | **High**. Requires strict ACID database transaction rules for the midnight snapshots. |

---

## Executive Recommendation

We recommend proceeding with **Architecture 2 (Continuous)**. 

While the database engineering required to safely take a snapshot of a moving data stream at 11:59 PM is highly technical, it prevents the severe business risk of creating artificial "traffic jams" in the data processing pipelines. 

In the security sector, giving users instant visibility the moment a threat feed completes—rather than making them wait for an arbitrary 1-hour batch boundary—provides a significantly superior user experience and builds deeper trust in the CASM platform.

*For engineering schematics, please refer to the technical `ARCHITECTURE_V3_ASYNC.md` file.*
