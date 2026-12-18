# ⚡ CrowdPulse Arena

**Live rooms for people who are already together.** A host creates a room, shares a 5-letter code, and everyone joins from any device — no install, no sign-up. The host launches quiz/pulse questions, answers stream into a live tally, a mood meter shows the room's energy, and a speed-scored leaderboard reorders in real time.

Built for **LightHouse Hackathon Challenge 01 — "Here, Together"**.

- **Live:** https://crowdpulse-arena.serverpod.space
- **Serverpod Cloud project:** `crowdpulse-arena`
- **Demo video (63s, slide demo with verified live numbers):** [`docs/crowdpulse-demo.mp4`](docs/crowdpulse-demo.mp4)

## Try it in 60 seconds

1. Open the live link, enter your name, **Create room** — you get a code like `MPEF5`.
2. On a second phone/tab, enter a different name + the code, **Join**.
3. Host fills a question + 4 options, picks the correct one, **Launch**.
4. Everyone taps an answer; watch tally bars, mood pulse and leaderboard move.
5. Host hits **Reveal** or lets the timer expire — correct answer is marked.
6. Use **📺 Projector view** on a second screen; finish with **End game** and
   download JSON or CSV results.

## Features

- **Room codes** — 5 characters from an unambiguous alphabet (no `0/O/1/I/L`), collision-checked.
- **Host-only controls** — only the room creator can launch/reveal (server-enforced, `403 host only` otherwise).
- **Answer-once** — second answer from the same participant is rejected server-side (`400 already answered`).
- **Speed scoring** — correct answer: `max(100, 1000 − 50 × seconds)`. Fast and right beats slow and right.
- **Live tally bars + answered count** per option, updated every second.
- **Mood pulse** — 🔥 😀 🤔 😴 per participant, shown next to their name on the leaderboard.
- **Leaderboard** sorted by score, re-rendered on every state change.
- **Timed questions** — host can choose no timer or 10/20/30 seconds; the
  server reveals on expiry and rejects late answers.
- **Reaction bursts** — 🔥 👏 😮 ❤️ 🎉 reactions are counted per room and
  briefly animate on player and projector screens.
- **Projector view** — `?display=1&code=XXXXX` shows the room code, QR,
  question, tally, leaderboard, and reactions without player or host controls.
- **End-game podium and export** — host can end the room to show the top three
  and download current room results as JSON or CSV.
- **Room cleanup** — idle rooms expire after 2 hours; ended rooms expire after
  30 minutes, swept when a room is created or fetched.
- **XSS-safe rendering** — all user text is escaped before insertion.

## Verified live (11 Dec 2026)

Real run against the deployed app (not a mock):

| Step | Result |
|---|---|
| `GET /` | 200, ~1.6s |
| create room `MPEF5` | 200 |
| join + mood 🔥 | 200 |
| host launch "Red Planet?" | 200, status `live` |
| Chetan answers Mars (correct) | 200, **950 pts** |
| the maintainer answers Venus | 200, 0 pts, tally `[1,1,0,0]` |
| duplicate answer | **400** `already answered` |
| reveal | 200, status `revealed`, correct index exposed only now |
| non-host launch attempt | **403** `host only` |

Full log: [`docs/verification-2026-12-11.md`](docs/verification-2026-12-11.md)

## How it works

- **Backend:** Dart + [Serverpod](https://serverpod.dev), deployed on **Serverpod Cloud** (`scloud launch --project crowdpulse-arena`).
- **API:** one route, `POST /api/arena` with `{action: create|join|mood|launch|answer|reveal|react|end, …}` and `GET /api/arena?code=XXXXX` for state. Every response returns the full room state; the correct answer index is withheld (`-1`) until reveal or end game.
- **Frontend:** a single self-contained page served by the Serverpod web route — no build step, works on any phone browser.
- **Live updates:** 1-second polling of room state.

## Honest limits

- Rooms are **in-memory** on the server — a restart/redeploy clears active rooms. Fine for a live session, not a persistent record.
- Host check is **name-based** (no accounts/auth yet) — anyone who knows the host's exact name could impersonate host controls. Acceptable for a friendly room, not for high-stakes quizzes.
- Live updates are **polling (1s)**, not WebSocket streams — a deliberate simplicity trade-off; measured API latency from our VM was ~1.0–1.5s per call.
- The client is **web-only**; there is no Flutter app yet. The generated Serverpod client package is in the repo for a future Flutter build.
- Result downloads reflect the room's current in-memory state and are generated in the browser; there is no persisted results service.

## Run / deploy

```bash
# local (needs Dart + Serverpod CLI; Flutter for the full CLI)
serverpod start

# deploy to Serverpod Cloud (no Flutter needed with the standalone cloud CLI)
dart install serverpod_cloud_cli
scloud launch --project crowdpulse-arena
```

## Team

Tech Bro — the maintainer + Chetan Vilas Sawale (LightHouse, team of 2).
