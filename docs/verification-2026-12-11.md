# Live verification — 11 Dec 2026 (~22:16 IST)

Target: https://crowdpulse-arena.serverpod.space (Serverpod Cloud project `crowdpulse-arena`)
Method: scripted HTTP calls from the build VM against the production deployment. No mocks.

| Step | HTTP | Latency | Evidence |
|---|---|---|---|
| GET / | 200 | 1.57s | title "CrowdPulse Arena" |
| create (the maintainer) | 200 | 1485ms | code `MPEF5`, status `lobby` |
| join (Chetan) | 200 | 1451ms | 2 participants |
| mood 🔥 (Chetan) | 200 | 1404ms | mood stored |
| launch (host) | 200 | 1317ms | status `live`, tally `[0,0,0,0]`, correct withheld (`-1`) |
| answer Mars (Chetan, correct) | 200 | 1322ms | score **950** (= 1000 − 50×1s), tally `[0,1,0,0]` |
| answer Venus (the maintainer) | 200 | 1417ms | score 0, tally `[1,1,0,0]` |
| duplicate answer (Chetan) | **400** | — | `already answered` |
| reveal (host) | 200 | 970ms | status `revealed`, correct index now exposed |
| launch attempt (non-host) | **403** | — | `host only` |

Notes / honest caveats:
- Latency is VM→Serverpod Cloud round-trip, not a user-experience benchmark.
- Rooms are in-memory; `MPEF5` will not survive a redeploy/restart.
- Earlier same-evening deploy verification (room `2XE92`) also passed create/join/launch/answer/reveal.
- `dart analyze` clean at build time; `dart test` could not run in the VM (embedded Postgres `initdb` refuses root) — environment limit, not a test failure.
