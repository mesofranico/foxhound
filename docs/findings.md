# What was learned on the RX 7900 XTX (2026-11-23 to 2026-11-25)

One PC: i9-12900K (8 fast cores, 8 slow ones, 24 threads), 64 GB, Radeon RX 7900 XTX
24 GB, Windows 11, 1440p, Series X profile. Figures are of diagnostics builds with a
screenshot a second. Scenes are not the same from run to run, so read differences
under about 5 % as nothing. What a switch does is in the comment where it is read.

## Where a frame goes

Median of whole runs, same part of the prologue: 280 ms, then 124, 103, 75, now 46-65.
On the water (first boat mission) 46-53 ms.

The title needs 33 ms. Of a 55 ms frame on the water:

- **The thread that prepares submissions: 48 ms.** It is the wall. Steps of the lists
  18 (refreshes of host copies 10), steps done on the card 7, waiting for descriptor
  records 6, asking the write watch 5, copies in the card's memory 4, the title's bytes
  under shader writes 4.
- **The card: about 41 ms busy**, the next wall.
- **List calls: 36,000 a frame, 230 ms of work** spread over eight threads. In a street
  chase 67,000 calls and 430 ms.
- Descriptor records copied as plain bytes: 400,000 slots looked at, 40,000 mirrored a
  frame, most of them empty.
- Landing what shaders wrote: 16 MB a frame put as dwords, on a thread of its own.

## The one idea behind most of it

On the console the CPU and the graphics processor share memory. Here they do not, so
everything one writes and the other reads must be noticed and moved. Every large cost
is one of four: **noticing** writes of the title (write watch, guards), **noticing**
writes of shaders (hashes on the card, compares on the CPU), **moving** them, and
**waiting** until an order is safe. Gains came from making each of them narrower
(dwords, not pages), wider (threads, AVX2) or later (on the card, behind the frame),
in that order of size:

| What | Frame before | after |
|---|---|---|
| Descriptor records of draws' tables left to the draws | 280 ms | about 124 |
| Our hash passes over card copies, 64 threads a piece | card 79 ms | 66 |
| Preparing on a thread of its own, refreshes and records spread | 103 | 75 |
| List calls written down and translated by eight threads (`VICTORY_THIN`) | 75 | 68 |
| Submissions joined, card steps, textures sent ahead | 68 | about 63 |
| Title bytes under shader writes compared with AVX2 on six threads | 14 ms of it | 4-7 |
| Stores into guarded memory looked at first, fewer guards reset | 69 ms of threads' time | about 6 |

(Each figure is from the run in which it was measured; they overlap and do not add up.)

## Faults found, and what they were

- **Boats sank, the sea plane went under.** The ocean's height and displacement maps are
  textures that compute passes write and the title's physics sample on the CPU. They were
  never brought back to title memory. Fixed by Geckomacabre's read-back as merged in
  fxceless/victory-fork f5c03f3b; on by default here (`VICTORY_TEXTURE_BACK=0`: off).
  With it the boat stays up through a whole run; without it sank in every one.
- **A device loss about every 16 minutes**: a page fault inside a texture made in the same
  tenth of a second. A slot showed it before its upload had run.
  `VICTORY_SHOW_AFTER=1`; none in the sessions since (likely fixed, not proven).
- **A rare lost write** (6 of 200 runs of a stress test): a view was mapped between our
  look at its guards and our lock, and views were opened one after another. None in 603
  runs after.
- **Blocky patches**: indirect dispatches cut at 65,535 groups.
- **Square holes and dashed edges in shadows**: pixel shaders that read their quad's
  neighbours with wave reads; on AMD helper lanes take no part in them.
- **Cube reflections too blurred, wrong materials**: DXIL's `Log` is base 2, and
  normalized buffer codes were one step off.
- **Every ray missed**: the dispatch flag that says counts are threads, not groups.

## Measured and not worth it

- Unordered early pipelines for everything (AMD's compiler crashed).
- Series S profile, smaller textures, a second drawing queue, `ASYNC_SUBMIT` off.
- Mapping pages on sixteen threads: no more pages mapped, frames longer.
- Scalar buffer loads four dwords a call (`VICTORY_SHADER_OPT=127`): no gain on this card.
- Wave sizes, fused multiply-adds, fast reciprocals, raw picked buffers, leaving out
  barriers: nothing to 0.1 ms each. Exact RDNA float rules (`VICTORY_RDNA_FLOAT`): 0.8 ms.
- Running the console's shader code natively on the card: the Windows driver takes no raw
  code, the two generations differ, and a Vulkan host layer ends at the same compiler. What
  is left to gain from shader code was guessed at under 1 ms.
- An on-screen panel of numbers (`VICTORY_PANEL`): it helps finding where a frame goes but
  costs some, so it is off and F3 shows it.

## What is next

1. The preparing thread: split what one submission does over two threads in a row; ask
   for the next submission while this one is sent; view the card's own buffers where fills
   copy them now.
2. The card: small buffers' copies in its own memory (`VICTORY_CARD_BUFFERS_MIN_KB=64`,
   after fxceless c36971b2; not measured here yet), and the passes that run for nothing
   without rays.
3. Stalls: 270-660 s of a session were full of frames over 200 ms, almost all while new
   pipelines were made. `victory warm`, and a quarter of the workers for the slow ones.
4. Outdoor flicker: suspected to be one bad indirect record that uses up its list's
   budget, so that every later draw of it is empty. The log's frame line counts them;
   `VICTORY_INDIRECT_REST=0` is the experiment.
5. Memory, 40-46 GB private: lists' allocators 9 GB, windows 7, uploads 4
   (`VICTORY_MEMORY_MAP=1` lists it).

## The other repositories, compared

Read up to 2026-11-25: Marvisak/VIctory, fxceless/victory-fork, DexNom/VIctory,
Belobug/VIctory-Belobug-AMD, FQY55kai/ZJOU-VICTORY. What was taken is in the history,
each commit naming its source. In short:

- Marvisak's commits hardly apply any more; nearly all of what they fix is here, often
  another way. Taken: nearest normalized codes, d16 views, shader model flags.
- fxceless: the base. Newest taken: texture read-back, small buffers on the card, hashes
  over a buffer's own bytes.
- DexNom: thread counts of ray dispatches, cube gradients, joined sparse ranges.
- Belobug: pipeline workers for screen passes, the ambient stand-in's idea, pipeline and
  constant buffer bookkeeping (romainhedouin).
- ZJOU: render targets not set again; some shader corrections are being looked at.

# What was learned on the RTX 4070 SUPER (2026-11-28)

One PC: Ryzen 7 7800X3D, 32 GB, RTX 4070 SUPER 12 GB, Series X profile, 1440p, DLSS Quality. Short launches
from one save (80 s, measured in the opening's cutscenes), timelines of 60 frames 55 s and 70 s after the start,
a stack profile of 12 s in a heavy cutscene, and one played session of 20 minutes.

## Where a frame goes now

Gameplay standing still holds the title's 33.3 ms. What is over it:

- **A scene's first seconds**: frames of 40 to 100 ms. In their chains: the title's own threads, streaming
  requests (16 workers unpack what the console's hardware unpacks; below normal priority already), the title's
  page mapping calls, threads woken with no processor free, texture refreshes.
- **Heavy scenes** (6,000 to 10,000 draws): the submitting thread needs 32 to 37 ms a frame, 18 to 25 fps. Its
  profile has no single place left: the refreshes spread over helpers and the wait for them about 30 %, the
  guards' lock about 10 %, the write watch 8 %, the driver and the runtime about 25 %.
- **Long play**: the card stands at its budget (11.3 GB in use of 11.0), 1.1 to 1.9 GB of that free inside
  texture blocks, and textures go to the PC's memory (24,000 of them, 2.4 GB, in 20 minutes).

## Found and fixed

| What | Before | After |
|---|---|---|
| Retired objects released by the thread that tells the title the card is done | that stage 533 ms in 60 frames, 12 stalls of 10-27 ms | about 100 ms, none or one |
| Single-channel one-level textures uploaded by every list every frame | 21 % of the submitting thread, frames 48-69 ms | 2 %, 33-43 ms |
| Stores into guarded memory (`VICTORY_STORE_BESIDE`, `VICTORY_GUARD_HOT`) | guards waited for 8.7 ms a frame, protections 14.3 ms | 2.5 ms, 8.7 ms |

What the thread that releases retired objects does, counted: 1.0 to 1.5 million slot references a second at about
40 ns each, and at a scene's start some 4,700 objects whose last reference it is, 0.1 to several ms each (2.2 s
of 5 s). The count is cheap; the end of host objects is what costs.

## Measured and not worth it

- `VICTORY_PORT_CONSTANTS=1`: constant fills 4,693 to 68 a frame and the submitting thread 31.5 to 27.5 ms, but
  the frame 34.3 to 37.2 ms and the card 98 % busy (it reads the title's memory over the bus).
- `VICTORY_WC_BAR=1` (buffers in card memory the CPU maps): flicker, broken faces.
- `VICTORY_COPY_BESIDE=1`: textures waiting 3,800 to 13,000, slower frames.
- `VICTORY_GUARD_HOT` alone: nothing; with `VICTORY_STORE_BESIDE` a little.
- `VICTORY_DSTORAGE_WORKERS=8` in place of 16: each request three times shorter, no fewer long frames.
- mimalloc for the layer's own code, and the fills' destinations read in one walk: no change in frame time (the
  allocator's share of the submitting thread's samples, about a tenth in an older profile, is gone).
- List translation: its eight threads are about 90 % idle. It is not a limit.
- A pass of clippy's performance lints over the workspace: nothing in the paths a frame runs.

## The title's own settings

Its graphics settings object (the one that holds the frame rate) differs between the console profiles in some
38 fields: levels of 1 to 3 on Series X where Series S has 0 or 1, one scale of 1.0 against 0.8, the output size.
`VICTORY_SETTINGS_DUMP` writes them out; `VICTORY_SETTINGS_SET` sets single ones, for finding which of them a
lighter profile at the Series X output size could use.

# What was learned on the RX 6800 (2026-11-30)

One PC: Ryzen 9 7900 (12 cores), 64 GB, Radeon RX 6800 16 GB, Windows 11, 1440p, Series X
profile, DLSS off (AMD). Log `foxhound-20261130-202700.log`; triage helpers in
`scripts/triage-rx6800.ps1`.

## Where a frame goes

Quiet stretches hold the title's 33.3 ms (median ~33.3 across most one-second windows). Of 52
frame-time windows: average median 38.8 ms, 122 frames over 50 ms, 13 over 100 ms, one boot/load
longest of 3600 ms. Heaviest fps sample: **202.9 ms, submit wall** (preparing 99.6 ms, GPU 10.2).
A later heavy sample flipped to the **card** (64.2 ms: preparing 21.5, GPU 33.5).

## VRAM and residency

Video memory after a mid-session change: **card own 10736 / 13907 MB**, shared with the PC
**8014 MB**. Headroom on 16 GB is thinner than the 7900 XTX notes; closer to the 4070 SUPER spill
pattern. Keep foxhound texture defaults; do not turn on `VICTORY_COPY_BESIDE` or
`VICTORY_PORT_CONSTANTS`.

## Known WARNs (not failures)

- Device methods `0x1c8` / `0x218`: 29 log lines at boot only; **no** "called again after a pause"
  mid-scene. Title falls back to the written create path (`device.rs`).
- Texture "changed after upload → uploaded again": 18 times; re-upload path, not device loss.
- No device-removed lines in this session.

## Triage actions on this PC

1. `.\scripts\triage-rx6800.ps1 -Action Warm` after scenes are visited (`VICTORY_PIPELINE_BOOK=1`
   already on). Fingerprint changes invalidate `warm-done.txt`; warm again after a foxhound update.
2. `.\scripts\triage-rx6800.ps1 -Action WatchVram` during a 15–20 minute outdoor stretch.
3. F3 / `PANEL=1` in a heavy cutscene, then `-Action AnalyzeLog` to classify submit vs card vs
   pipeline wait.
4. Named visual defects only: `-Action Symptom -Name flicker|shadows|water|leaveout|unkpipe`.

## Done on 2026-11-30 (fingerprint `7af26037bd9b47fc`)

- `victory warm --used`: 1912 pipelines in 19 s (median 23 ms).
- Full `victory warm`: 81675 more in 320 s (5 refused, 0 crashes; median 0.8 ms — most already
  in the driver’s cache after `--used`).
- Wall from fps lines: heaviest **submit** (202.9 ms); one heavy stretch **card** (64.2 ms).
- 15 min `WatchVram` (overlapped warm children, not outdoor play): dedicated peak 2100 MB,
  commit peak 41687 MB. Use the play-log VRAM peak (10736 MB own) for residency judgment.
- No named visual defect this run; symptom presets written under
  `%LOCALAPPDATA%\foxhound\triage\symptom-*.txt`.

## Device removed ~frame 1340–1407 (both 20:27 and 20:55 runs)

Reproducible `DXGI_ERROR_DEVICE_HUNG` as the world loads, card ~97–99% busy, many mesh first-binds.
Breadcrumbs unsupported on this AMD host (`0x887A0004`). Same family as Marvisak/VIctory#59 /
flamingo#106.

### Fix applied here

1. `State::forget_host_bind()` after `indirect::bound` / `open_batch` (`draw.rs`): clear pipeline,
   both roots, and heaps. Kind-10 mesh was keeping graphics heaps/roots from before the clamp
   (AMD page-faults on a heap-slot offset with no base).
2. `VICTORY_D3D12_DRED=faults` works in release builds (not only diagnostics), so the next loss
   should print `page fault at …` / `inside freed …` without needing breadcrumbs.
3. Experiment: `VICTORY_BURY_LAG=256` (default 64 here) to hold retired GPU objects longer — AMD
   reports elsewhere often end as use-after-free of textures after the heap fix.

### What still fails without further work

`forget_host_bind` alone (dist rebuild) still removed the device ~frame 1355. `VICTORY_MESH_TEST=skip`
still removed it ~frame 1555 with card ~96% busy — so the remaining hang is not mesh-only.
Upstream AMD threads also show a second family (`inside freed` textures / low-address readers).
Need a DRED page-fault line from an in-world crash on this box to pick the next patch.

### 2026-11-30 21:17–21:28 (forget_host_bind + DRED=faults + BURY_LAG=256)

~11 min in menus (VRAM ~340 MB), then world entry at 21:28:04: burst of first-binds including
flamingo’s six hung computes (`2dc602192abf6288`, `82849f7a614208eb`, `9afd549c4f530901`,
`9ef9a9d818b27236`, `4fcf26015f70eecf`, `ba4e20a2fd348338`). Device removed ~3 s later; DRED
page-fault empty on this AMD (`device-removed data; none`). Expanded `VICTORY_LEAVE_OUT` with
those six hashes.

### 2026-11-30 21:30–21:31 (LEAVE_OUT expanded)

Still `DEVICE_HUNG` ~45 s / frame 1170 at world entry; flamingo hashes first-bound but draws
dropped; DRED still empty. Leave-out alone is not enough.

### 2026-11-30 21:34 — RELAY off (Frutiger2 / RX 6800)

Same crash signature as Frutiger2 (`submissions sent ahead (VICTORY_RELAY=1)`). That branch
reports **240–300 s in-world, zero removals** with only `VICTORY_RELAY=0` + `VICTORY_RELAY_COPY=0`.
Defaults and this run switched to that. **Confirmed stable** through world entry on this box.

### Perf on RX 6800 after RELAY=0 (Series X native 1440p)

World samples ~6–12 fps (83–150 ms/frame). Wall is the **card** (~50–100 ms GPU), not submit.
Preparing ~25–37 ms; copy-back ~4–9 ms. Indirect merge was off (~900–3800 ExecuteIndirects/frame,
0 joined). Frutiger2 on the same GPU at 1080p also reports 4–10 fps / ~198 ms mean — throughput is
the open problem upstream; 30 fps Series X 1440p is not available on this translation yet.

### 2026-11-30 21:38 — first FPS pass

Keep Series X profile + `RELAY=0`. Apply:
1. `VICTORY_RENDER_1080P=1` (scene 1920×1080, output 2560×1440 — ~44% fewer scene pixels)
2. `VICTORY_INDIRECT_MERGE=1` (join adjacent ExecuteIndirects)

Result: still ~8–11 fps in world. GPU ~49–81 ms; preparing ~31 ms. `INDIRECT_MERGE` on but
**0 joined** (title rebinds every draw). Pixel cut alone does not unlock 30 fps on RX 6800.

### 2026-11-30 21:40 — Series S

Switched to `--console series-s` (1080p class, title's lightest settings), `AMBIENT_SPECULAR=0`,
keep `RELAY=0`. Still ~7–8 fps; user rejected quality cuts.

### 2026-11-30 21:44 — quality restored, system + mapping throughput

Back to **Series X native 2560×1440**. No resolution/profile downgrade.
System: power plan **Desempenho Máximo** (was Equilibrado). HAGS needs admin to enable.
Runtime (visual-neutral): `VICTORY_MAP_RUNS=1` (one view per consecutive page run),
`VICTORY_SOFT_VIEWS=1` (pool+copies).

### 2026-11-30 21:53 — safe CPU/GPU overlap (`VICTORY_RELAY_AHEAD`)

Root issue: default relay send-ahead allows up to 256 host lists in flight; on RX 6800 that
DEVICE_HUNGs at world entry. `RELAY=0` is stable but serializes prepare behind the card.

Change in `host.rs`: `VICTORY_RELAY_AHEAD=<n>` caps **flights** in the air (alongside
`LATE_WAIT_LISTS`). Also `ASYNC_SUBMIT=0` overrides `THIN` (`behind.rs`).

A/B on this box (Series X 1440p):
- `RELAY=1 AHEAD=2` + `THIN=1` (async on): DEVICE_HUNG in **menus** ~10 s
- `RELAY=1 AHEAD=2` + `THIN=0 ASYNC=0`: menus OK ~40 s @ 30 fps; DEVICE_HUNG at **world
  entry** (`2 submissions sent ahead … of 22 lists`)
- `RELAY_AHEAD=1`: settle every flight (no multi-flight overlap)

### 2026-11-30 22:00 — `relay_drain_hard` (Phase 1 from RDNA2 investigation)

Root race: next prepare’s heap sync / `make_waiting` / card `ExecuteCommandLists`
under an in-air flight. Fix in `host.rs`: for `RELAY=1` (`!relay_exact`), wait until
`LINE` is empty before that hard half; skip early `heap_sync_first` on that path.
Soft prepare may still overlap prior GPU. Retest: `RELAY=1 AHEAD=2 THIN=0 ASYNC=0`.

### 2026-11-30 22:00 — drain after `card_steps` still hung

World entry ~47 s: DEVICE_HUNG; “preparing … nothing of ours was running on the card”;
`started 5020 finished 5019`. `card_steps` (GPU Execute) still ran under the prior flight.
Moved `relay_drain_hard` to **before** `card_steps`.

### 2026-11-30 22:03 — drain-before still DEVICE_HUNG

World entry ~44 s with drain-before-`card_steps` + `AHEAD=2`: same signature —
“preparing … nothing of ours was running”; `started 4814 finished 4813`;
`1 submissions sent ahead … of 20 lists`. Hard drain stops heap/`card_steps`
under a prior flight; the hang is the **in-air flight itself** (GPU dies on that
work / title mutates under it). Back to **`RELAY=0`** (known stable through world).

### 2026-11-30 22:07 — RELAY=0 world FPS baseline

`6.4 fps, 157 ms/frame` (prepare 40 ms, **GPU 103 ms**, copy-back 9 ms). Card ~68% busy;
~40–50 ms idle while submit prepares. Perfect CPU/GPU overlap would reclaim that idle →
~8–9 fps ceiling; **GPU alone caps ~10 fps** at Series X 1440p on RX 6800.

### 2026-11-30 22:12 — RELAY=2 AHEAD=1 also DEVICE_HUNG

Exact stage (`RELAY=2`, `exact=true`) + `AHEAD=1` + `CARD_BUFFERS_MIN_MB=1`: menus OK;
world entry ~45 s same hang (`1 submissions sent ahead … of 20 lists`). Any send-ahead
is unsafe on this box. Stay on `RELAY=0`.

### 2026-11-30 22:20 — real cause: 2 GB aperture segment (not mutation)

Upstream (kyokyotosh/VIctory-6700XT, PastiiJay/klbf-lab #127): DEVICE_HUNG at world
entry with relay is **VidMm aperture exhaustion**, not a GPU hang. `land()` held
finished lists for `bury_lag` flights; each list’s command buffer (~1 MB) lives in
the 2 GB aperture segment. Ported: `recycle_landed` (pool lists at once, `retire`
held objects), `segments::tight` + settle/trim while ≥80%, prelude pool trim.
Frutiger2: `THIN`/`ASYNC` are fine with relay once aperture is fixed. Target with
`RELAY=2`: ~12–18 fps class on RDNA2 vs ~6–8 with `RELAY=0`.

### 2026-11-30 22:26 — copy-back pass (Frutiger2 / 6700XT knobs)

World wall after aperture fix was **~45 ms fetch wait** on the draw queue
(`RELAY_COPY=0`) plus `CARD_BUFFERS_MIN_KB=64` overriding the 1 MiB floor.

Applied (no code): `RELAY_COPY=1`, `WIDE_MERGE=1`, drop `MIN_KB` (keep `MIN_MB=1` /
`MB=1024`). Stable through world. Sample busy frames: **~15 fps** (was ~12);
copy-back **6 ms / 1 MB** (was ~50 ms / 6 MB); fetch wait **2.4 ms** (was ~45);
prepare **13–20 ms** (was ~75). Peaks ~26 fps in lighter scenes.
