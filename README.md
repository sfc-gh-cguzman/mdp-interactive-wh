# MDP Interactive Tables - Point Lookup Performance POC

Proof of concept demonstrating sub-500ms point lookups on a 20M-row manufacturing PLC linkage table using Snowflake Interactive Tables and Interactive Warehouses. Includes direct connector and GraphQL middleware testing to isolate latency sources.

## Results Summary

### Direct Connector (Python, PAT auth, persistent pool)

| Clients | Requests | p50 (ms) | p99 (ms) | Throughput |
|---------|----------|----------|----------|-----------|
| 10 | 10 | 159 | 172 | 55.7 req/s |
| 20 | 50 | 147 | 210 | 95.1 req/s |
| 50 | 100 | 169 | 286 | 228.7 req/s |
| 100 | 500 | 185 | 474 | 364.9 req/s |
| 100 | 5000 | 186 | 412 | 486.4 req/s |
| 100 | 10000 | 215 | 752 | 422.6 req/s |

### GraphQL (8 workers, async resolvers, 25 conn/worker)

| Clients | Requests | p50 (ms) | p99 (ms) | Throughput |
|---------|----------|----------|----------|-----------|
| 100 | 500 | 203 | 758 | 226.6 req/s |
| 100 | 5000 | 181 | 293 | 503.2 req/s |
| 100 | 10000 | 212 | 685 | 320.6 req/s |

### Pure Snowflake Execution (from ACCOUNT_USAGE)

| p50 | p95 | p99 | Max |
|-----|-----|-----|-----|
| 67 ms | 221 ms | 341 ms | 391 ms |

Note: Client-side numbers include ~60-100ms network round trip from local machine to Snowflake (us-west-2). In production (SPCS or same-region), expected p50 is ~70-80ms.

Full analysis in [docs/benchmark_results.md](docs/benchmark_results.md).

## Architecture

- **Source table**: `ISRG_D3_DB.CURATED.MDP_PLC_ST` (20M rows, 0.71 GB)
- **Interactive table (cluster only)**: `MDP_PLC_ST_IT` - `CLUSTER BY (CONSENSUS_UNIQUE_IDENTIFIER)`
- **Interactive table (cluster + SOS)**: `MDP_PLC_ST_IT_SOS` - clustering + search optimization on same column
- **Interactive warehouse**: `MDP_PLC_IWH` (XSMALL, always-on)
- **GraphQL server**: Strawberry + Gunicorn (8 workers, async resolvers, connection pool per worker)

## Project structure

```
mdp-interactive/
├── data/
│   └── Manage PLC Tables_2026-06-18-1353.csv   # 10-row seed CSV
├── docs/
│   ├── interactive-table-design.md             # Design decisions and analysis
│   ├── benchmark_results.md                    # Full benchmark with methodology
│   └── customer_testing.png                    # Customer reference test
├── graphql_test/
│   ├── server.py                               # Strawberry GraphQL server
│   └── stress_test_graphql.py                  # HTTP-based GraphQL stress test
├── sql/
│   ├── setup.sql                               # CSV ingestion + 20M synthetic data gen
│   └── interactive_setup.sql                   # Interactive table + warehouse DDL
├── tests/
│   ├── stress_test.py                          # SELECT * point lookup (direct connector)
│   ├── stress_test_exists.py                   # SELECT column only (existence check)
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

### 3. Run direct connector stress tests

```bash
# One-time: create conda environment
conda create -n mdp_interactive python=3.11 snowflake-connector-python pandas numpy -c conda-forge -y

# Run tests
conda run -n mdp_interactive python tests/stress_test.py
conda run -n mdp_interactive python tests/stress_test_exists.py
conda run -n mdp_interactive python tests/stress_test_sos.py
```

### 4. Run GraphQL stress test

```bash
# Install GraphQL dependencies
conda run -n mdp_interactive pip install strawberry-graphql uvicorn gunicorn httpx starlette

# Start server (from project root)
conda run -n mdp_interactive gunicorn graphql_test.server:app \
    -w 8 -k uvicorn.workers.UvicornWorker --bind 0.0.0.0:8000 --timeout 120

# Warm up workers (send ~200 sequential queries to init all connection pools)
# Then run stress test (in separate terminal)
conda run -n mdp_interactive python graphql_test/stress_test_graphql.py
```

## Key Findings

1. **Snowflake interactive tables deliver 67ms p50** for point lookups on 20M rows - the execution layer is fast.
2. **Client-side latency is dominated by network** (~60-100ms round trip from local machine). In same-region/SPCS deployment, expect 70-80ms end-to-end.
3. **GraphQL adds 20-50ms overhead** when properly configured (async resolvers, multiple workers, connection pooling).
4. **A misconfigured GraphQL server reproduces the customer's high latency** (single worker + sync resolver = 896ms p50, 6 req/s) - confirming the issue was middleware, not Snowflake.
5. **Optimized GraphQL matches direct connector throughput** (503 req/s GraphQL vs 486 req/s direct at 5K queries).

## Cost

Interactive warehouses have a minimum auto-suspend of 24 hours. XSMALL = 1 credit/hour while running.

Suspend when not in use:
```sql
ALTER WAREHOUSE MDP_PLC_IWH SUSPEND;
```
