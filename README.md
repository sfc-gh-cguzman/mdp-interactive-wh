# MDP Interactive Tables - Point Lookup Performance POC

Proof of concept demonstrating sub-500ms point lookups on a 20M-row manufacturing PLC linkage table using Snowflake Interactive Tables and Interactive Warehouses.

## Results

| Clients | Requests | p50 (ms) | p99 (ms) | Throughput |
|---------|----------|----------|----------|-----------|
| 10 | 10 | 159 | 172 | 55.7 req/s |
| 20 | 50 | 147 | 210 | 95.1 req/s |
| 50 | 100 | 169 | 286 | 228.7 req/s |
| 100 | 500 | 185 | 474 | 364.9 req/s |
| 100 | 5000 | 186 | 412 | 486.4 req/s |
| 100 | 10000 | 215 | 752 | 422.6 req/s |

Server-side execution: p50 = 67ms, p99 = 341ms.

Full analysis in [docs/benchmark_results.md](docs/benchmark_results.md).

## Architecture

- **Source table**: `ISRG_D3_DB.CURATED.MDP_PLC_ST` (20M rows, 0.71 GB)
- **Interactive table (cluster only)**: `MDP_PLC_ST_IT` - `CLUSTER BY (CONSENSUS_UNIQUE_IDENTIFIER)`
- **Interactive table (cluster + SOS)**: `MDP_PLC_ST_IT_SOS` - clustering + search optimization on same column
- **Interactive warehouse**: `MDP_PLC_IWH` (XSMALL, always-on)

## Project structure

```
mdp-interactive/
├── data/
│   └── Manage PLC Tables_2026-06-18-1353.csv   # 10-row seed CSV
├── docs/
│   ├── interactive-table-design.md             # Design decisions and analysis
│   ├── benchmark_results.md                    # Full benchmark with methodology
│   └── customer_testing.png                    # Customer reference test
├── sql/
│   ├── setup.sql                               # CSV ingestion + 20M synthetic data gen
│   └── interactive_setup.sql                   # Interactive table + warehouse DDL
├── tests/
│   ├── stress_test.py                          # SELECT * point lookup test
│   ├── stress_test_exists.py                   # SELECT column only test
│   └── stress_test_sos.py                      # CLUSTER BY + SOS table test
└── README.md
```

## Setup

### Prerequisites

- Snowflake account in `us-west-2` (interactive tables region requirement)
- Named connection `spark-connect` in `~/.snowflake/connections.toml` with PAT auth
- Access to `ISRG_D3_DB.CURATED` schema

### 1. Ingest seed data and generate synthetic table

```sql
-- Run sql/setup.sql
-- Creates mdp_plc (10 rows from CSV) then mdp_plc_st (20M synthetic rows)
```

### 2. Create interactive tables and warehouse

```sql
-- Run sql/interactive_setup.sql
-- Creates interactive tables (cluster only + cluster+SOS) and XSMALL warehouse
```

### 3. Run stress tests

```bash
# One-time: create conda environment
conda create -n mdp_interactive python=3.11 snowflake-connector-python pandas numpy -c conda-forge -y

# Run tests
conda run -n mdp_interactive python tests/stress_test.py
conda run -n mdp_interactive python tests/stress_test_exists.py
conda run -n mdp_interactive python tests/stress_test_sos.py
```

## Cost

Interactive warehouses don't auto-suspend (minimum 24hr auto-suspend). XSMALL = 1 credit/hour while running.

Suspend when not in use:
```sql
ALTER WAREHOUSE MDP_PLC_IWH SUSPEND;
```
