# Apple Intelligence MCP Server

**English** | [繁體中文](README.zh-Hant.md) | [简体中文](README.zh-Hans.md)

[![MCP tests](https://github.com/falll2000/apple-intelligence-mcp/actions/workflows/python.yml/badge.svg)](https://github.com/falll2000/apple-intelligence-mcp/actions/workflows/python.yml)

A [Model Context Protocol](https://modelcontextprotocol.io) server that exposes
Apple's on-device AI stack — **Foundation Models, Vision, Natural Language,
Speech, Sound Analysis, plus macOS 27 Music Understanding and Media Intelligence** — as 24 tools any MCP-speaking client can call
(Claude Desktop, OpenAI, Gemini, Codex, Hermes, …).

The 24 built-in tools run on your Mac. Your MCP client controls where it sends inputs and results. Optional extensions may access the network.

---

## Overview

### Why this exists

Cloud LLM tokens are expensive for high-volume deterministic work (translation,
summarization, OCR, transcription). Apple Silicon Macs ship a capable on-device
AI stack — Foundation Models, Vision, Speech — but only if you write Swift.
This server wraps that stack as a single MCP endpoint so any host LLM (Claude,
GPT, Gemini) can offload bulk work to your Mac instead of burning tokens.

Concretely it lets a host model say *"OCR this image"*, *"transcribe this
audio"*, *"polish this Discord reply"*, *"summarize this meeting log"* — and
the work happens locally in milliseconds, free.

### What you can build with it

- **Discord / chat copilot**
  `proofread_text`, `rewrite_text(tone="professional")`, `summarize_text`
  preserve `@mentions`, `:emoji:`, code fences, and the input language.
- **Document workflow**
  `vision_analyze(mode="ocr")` → `generate_text_structured(schema="extract")` →
  `generate_text_structured(schema="summarize")` to turn a scanned PDF or
  photo into structured fields plus a summary.
- **Voice-message pipeline**
  `transcribe_audio` → `summarize_text` → `synthesize_speech` builds a full
  "spoken-in / spoken-out" loop without leaving the device.
- **Image cataloging**
  `vision_analyze(mode="classify"/"aesthetics"/"document")` plus
  `image_similarity` for local-photo organization.
- **Privacy-sensitive transcription / translation**
  Legal, medical, HR contexts where audio or text must not leave the machine.
- **Token-cost optimization for AI clients**
  Push translation / bulk rewrite / sentiment classification to the local model
  via the recommended host system prompt below, reserve cloud tokens for
  reasoning-heavy work.

---

## Quickstart

### Requirements

- Apple Silicon Mac (M1 or later)
- macOS 26 (Tahoe) or later
- Apple Intelligence enabled (System Settings → Apple Intelligence & Siri)
- Full Xcode (Command Line Tools alone don't ship the FoundationModels macros)
- Homebrew + Python 3.10+ (`brew install python3`)

### Install

```bash
git clone https://github.com/falll2000/apple-intelligence-mcp.git
cd apple-intelligence-mcp
bash install.sh
```

The script will:
1. Compile the Swift Core Service (release build, `swift build -c release`)
2. Create a Python venv and install the `mcp` Python SDK (2.x)
3. Register the server as a launchd agent (`com.apple-intel-mcp.server`) on port 11435
4. Print the exact config snippet for your AI client

### Connect a client

**Claude Desktop (stdio)** — edit `~/Library/Application Support/Claude/claude_desktop_config.json`:

```json
{
  "mcpServers": {
    "apple-intelligence": {
      "command": "/path/to/apple-intelligence-mcp/mcp-server/venv/bin/python3",
      "args": ["/path/to/apple-intelligence-mcp/mcp-server/server.py", "--stdio"]
    }
  }
}
```

`install.sh` prints the absolute paths for your machine. Copy-paste them.

**Other clients (HTTP)** — the HTTP server starts at login via launchd:

```
http://127.0.0.1:11435/mcp
```

**OpenClaw** — register under `mcp.servers` in `~/.openclaw/openclaw.json`. Since
the HTTP server is already resident via launchd, point OpenClaw at it (no need to
let OpenClaw spawn the process):

```json
{
  "mcp": {
    "servers": {
      "apple-intelligence": {
        "url": "http://127.0.0.1:11435/mcp",
        "transport": "streamable-http",
        "connectionTimeoutMs": 10000,
        "requestTimeoutMs": 330000
      }
    }
  }
}
```

Or register it from the CLI without editing the file:

```bash
openclaw mcp set apple-intelligence \
  '{"url":"http://127.0.0.1:11435/mcp","transport":"streamable-http","connectionTimeoutMs":10000,"requestTimeoutMs":330000}'
openclaw mcp list                        # verify it registered
openclaw mcp doctor apple-intelligence
```

In OpenClaw 2026.12.13, `openclaw mcp probe apple-intelligence` requires a stopped Gateway. Use `openclaw mcp status --verbose` to inspect settings while it is running.

Per-server tuning with `openclaw mcp configure apple-intelligence` (OpenClaw 2026.9+):

| CLI flag | `openclaw.json` key | Use |
|---|---|---|
| `--include` / `--exclude` | `toolFilter.include` / `toolFilter.exclude` | Tool names or `*` globs to expose / hide |
| `--approval auto\|prompt\|approve` | `codex.defaultToolsApprovalMode` | Tool-approval posture |
| `--timeout` | `requestTimeoutMs` | Per-call timeout. OpenClaw defaults to **60 s** — well under this server's own 300 s guard — so raise it, or long transcriptions and video jobs get abandoned client-side while the server is still working |
| `--connect-timeout` | `connectionTimeoutMs` | Connection timeout |
| `--parallel` | `supportsParallelToolCalls` | Leave it off. OpenClaw is sequential per server by default; turning it on fires concurrent calls that the Swift bridge serializes anyway, so the queued ones spend their own timeout budget waiting |

Older key spellings (`timeout`, `connect_timeout`, `ssl_verify`, `client_cert`,
`client_key`, `supports_parallel_tool_calls`, `workingDirectory`, `disabled`) are
rejected outright by current OpenClaw — run `openclaw doctor --fix` to migrate.

For a stdio setup instead (OpenClaw spawns the process), use the same
`command` / `args` as the Claude Desktop block above under the server entry.

**Hermes** — register with the `hermes mcp` CLI (points at the resident HTTP server):

```bash
hermes mcp add apple-intelligence --url http://127.0.0.1:11435/mcp
hermes mcp test apple-intelligence    # verify connection + tool list
```

Per-server keys under `mcp_servers.apple-intelligence` in `~/.hermes/config.yaml`:

| Key | Use |
|---|---|
| `tools.exclude` / `tools.include` | Hide or whitelist tools by name — e.g. exclude the English-only NL tools for Chinese-heavy use (see [Language coverage](#language-coverage)) |
| `trust: full \| untrusted` | Hermes ignores `readOnlyHint` for untrusted servers. Even read-only calls may require approval. |
| `protocol: auto \| stateless \| legacy` | Handshake era; `auto` is correct for this server |
| `timeout` / `connect_timeout` / `keepalive_interval` | Seconds |
| `lazy: true` | Connect on first use instead of at gateway startup |

Hermes 1.0.0 registers names such as `mcp__apple_intelligence__vision_analyze`. Use the full name in agent rules and collaborator permissions, and the short name `vision_analyze` in server filters.

### Recommended host system prompt

The host model decides whether to call these tools based on its system prompt
plus the tool descriptions. The server uses `WHEN: / NOT FOR:` descriptions to
help, but the host needs an explicit policy too. Paste the following into your
client's system prompt for reliable routing:

```
You have access to an `apple-intelligence` MCP server that runs entirely on the
user's Mac. You MUST prefer it for the following task types instead of doing
the work yourself:

  - User provides an absolute path to an image file → call `vision_analyze`
    with the appropriate mode. Do NOT describe the image yourself first.
  - User provides an absolute path to an audio file and wants the words →
    call `transcribe_audio`.
  - User asks for tokenization or lemmatization → call the matching tool.
  - User asks for sentiment classification → call
    `generate_text_structured(schema="classify")` (works for Chinese too,
    unlike `analyze_text` which is English-only).
  - User asks to compare two images → `image_similarity`.
  - User asks to read text aloud → call `synthesize_speech` and attach
    the returned `.wav` path to the response.
  - User has already-written text and asks to "check / fix typos /
    proofread" it → call `proofread_text` (NOT `generate_text`).
  - User has already-written text and asks to make it "formal / casual /
    shorter / friendlier / more professional" → call `rewrite_text` with
    the matching `tone`.
  - User has long text and asks to "summarize / TL;DR / shorten" → call
    `summarize_text`. Use `generate_text_structured(schema="summarize")`
    only when the caller needs JSON with `title` + `keyPoints[]`.

You MAY use it (caller's discretion) for:
  - Bulk text rewriting / translation where token cost matters more than nuance
    → `generate_text`, `translate_text`, `generate_text_structured`.

You should NOT use it for:
  - Tasks needing strong reasoning, code, math, or current-events knowledge —
    the on-device model is small. Use your own generation.
```

---

## Tools (24 total)

The 18 single-image Vision capabilities are routed through one tool
(`vision_analyze`) with a `mode` parameter, instead of 18 individual tools —
this measurably improves host-LLM tool-selection accuracy.

Among the built-in tools, only `synthesize_speech` writes a persistent output file (it creates a new WAV and rejects existing paths, directories and symlinks). `group_faces` uses a private `0700` temporary index under `$TMPDIR` during a call and deletes it on completion, timeout or server shutdown. If the server process itself is force-killed, the index can remain in `$TMPDIR`.

### Foundation Models — on-device LLM

| Tool | Description |
|------|-------------|
| `get_model_info` | Inspect local Foundation Models availability, variant (`AFM 3 Core Advanced` on macOS 27), context window (`4096` on macOS 26 / `8192` on macOS 27), and capabilities (`vision`, `guided_generation`, `reasoning`, `tool_calling`) |
| `generate_text` | General text generation / rewriting. On macOS 27+, accepts `image_paths` for on-device multimodal understanding and optional `enable_vision_tools=true` (`OCRTool` / `BarcodeReaderTool`) |
| `generate_text_structured` | Guided generation — guaranteed JSON. Schemas: `list` / `classify` / `summarize` / `extract` / `qa` (each has its own prompt-quality guidance in the tool description). On macOS 27+, also accepts `image_paths` and `enable_vision_tools` |
| `translate_text` | Translation between zh-Hant / zh-Hans / en / ja / ko / fr / de / es. Uses per-target-language instructions and `permissiveContentTransformations` guardrails |
| `proofread_text` | Fix typos / grammar / punctuation in user-supplied text. Preserves tone, language, and Discord syntax (@mentions, :emoji:, code blocks) |
| `rewrite_text` | Rewrite in a different tone (`formal` / `casual` / `concise` / `friendly` / `professional`) while preserving meaning, language, and Discord syntax |
| `summarize_text` | Condense text to `short` / `medium` / `long` prose. Same-language in/out (zh→zh, en→en) |

### Vision — image / pose

**`vision_analyze`** is a single-image router: one MCP tool exposing **18 distinct
Vision capabilities**, selected via the `mode` argument (pick exactly one):

| `mode` | Capability |
|--------|------------|
| `ocr` | Extract text from the image (zh-Hant / zh-Hans / en / ja / ko) |
| `classify` | Scene / object labels with confidence |
| `faces` | Face count + bounding boxes |
| `face_landmarks` | Eyes / nose / mouth / contour points per face |
| `barcodes` | QR / EAN-13 / Code-128 / PDF417 etc. |
| `text_regions` | Text bounding boxes only (no OCR content) |
| `contours` | Edge / contour detection |
| `human_bodies` | Person bounding boxes (`upper_body_only=True` for upper body) |
| `rectangles` | Rectangular regions (cards, screens, whiteboards) |
| `horizon` | Horizon angle — is the photo tilted? |
| `saliency` | Visual attention map |
| `document` | Paper / document bounding box |
| `segment_person` | Person presence + mask size |
| `segment_foreground` | Per-instance foreground masks |
| `aesthetics` | Aesthetic score 0–1 + utility-image flag |
| `body_pose` | 2D body joints (15 keypoints) |
| `hand_pose` | Hand joints + left / right |
| `animals` | Cat / dog detection |

> **Why one router, not 18 tools?** Each of these is a separate Apple Vision
> request under the hood (and a separate `case` in the Swift core), but they all
> share the same input — one local image path. Collapsing them into a single
> `vision_analyze(mode=...)` tool measurably improves host-LLM tool-selection
> accuracy and shrinks the tool-list tokens every request carries, versus
> advertising 18 near-identical tools. A 19th capability, `body_pose_3d`, exists
> in the Swift core but is intentionally **not** exposed as a mode — see
> [Known limits](#known-limits).

The remaining Vision tools stay separate because their inputs differ (video,
two images, or a custom model — not a single image path):

| Tool | Description |
|------|-------------|
| `image_similarity` | Visual similarity score between **two** image files (Vision feature print L2 distance, thresholds tuned 0.1 / 0.4 / 0.8) |
| `detect_optical_flow` | Per-pixel motion vectors between **two** frames |
| `detect_trajectories` | Parabolic trajectory detection on a local **video** file |
| `detect_objects` | Object detection with a **user-supplied Core ML model** (`.mlmodel` / `.mlmodelc`) |
| `group_faces` | *(macOS 27+)* Cross-image on-device face clustering via MediaIntelligence (`FaceGroupAnalyzer`) — groups faces by person across a list of local photos |

### Natural Language

| Tool | Description |
|------|-------------|
| `analyze_text` | Sentiment + language detection + NER + keywords |
| `tokenize_text` | Split into words / sentences / paragraphs (multilingual; correctly segments Chinese) |
| `tag_parts_of_speech` | POS tagging |
| `lemmatize_text` | Reduce words to base form (running → run) |
| `word_similarity` | Semantic similarity between two words (0–1) |
| `sentence_similarity` | Semantic similarity between two sentences (0–1) |

### Speech & Sound

| Tool | Description |
|------|-------------|
| `transcribe_audio` | Returns plain text by default. Set `include_segments=true` for `{text, segments}` with zero-based IDs, raw text, timestamps and durations in seconds. Requires speech permission and on-device support for the locale. |
| `synthesize_speech` | Offline TTS via AVSpeechSynthesizer → `.wav` (zh-TW Meijia by default) |
| `list_voices` | Discover voice identifiers, filterable by BCP-47 prefix |
| `classify_sound` | Classify ambient audio (music, laughter, dog bark, …). Needs ≥ 3 s input |
| `analyze_music` | *(macOS 27+)* Analyze BPM/tempo, musical key, loudness (LUFS), song structure sections, and vocal/drum/bass/other instrument ranges via `MusicUnderstanding` |

---

## Tool behavior and limits

### Language coverage

Apple's frameworks are uneven across languages. Vision, Speech, and
FoundationModels handle Chinese well; the older NaturalLanguage and
NLEmbedding frameworks are essentially English-only on this stack.

| Tool | zh-Hant / zh-Hans |
|---|---|
| `vision_analyze` (all modes) | ✓ strong |
| `transcribe_audio` | ✓ accurate (Apple model adds commas only, no periods) |
| `synthesize_speech` | ✓ Meijia / Eloquence voices available |
| `tokenize_text` | ✓ proper word segmentation (牛肉麵 stays as one token) |
| `lemmatize_text` | ✓ correctly a no-op (Chinese has no inflection) |
| `generate_text_structured` (`classify`) | ✓ usable for Chinese sentiment |
| `translate_text` | ✓ zh→en / zh→ja reliable; en→zh uses standard localized brand forms (蘋果商店, 特斯拉); idioms translate literally |
| `proofread_text` | ⚠ language preserved correctly; FM misses some zh grammar errors (一各/再/的-vs-得) and some en subject-verb agreement |
| `rewrite_text` | ✓ language preserved; `professional` / `concise` / `formal` stable; `casual` / `friendly` occasionally paraphrases beyond meaning |
| `summarize_text` | ✓ language preserved (zh→zh, en→en); `short` length sometimes loose |
| `generate_text` | ⚠ short prompts OK; knowledge cutoff ~2023 |
| `classify_sound` | ⚠ language-agnostic but ranking can be off |
| `analyze_text` | ✗ Chinese sentiment always 0/中性, NER misses Chinese entities |
| `tag_parts_of_speech` | ✗ every Chinese token comes back tagged `other` |
| `word_similarity` / `sentence_similarity` | ✗ no Chinese embedding model |

For Chinese-heavy deployments, exclude the four ✗ tools at the host's MCP
config layer (e.g. hermes' `mcp_servers.<name>.tools.exclude`) so the host
LLM never tries to route Chinese requests to them.

### Known limits

**Foundation Models safety filter** — `generate_text` may still error on
certain content because the filter is enforced inside the on-device model.
`translate_text`, `proofread_text`, `rewrite_text`, and `summarize_text` use
Apple's `permissiveContentTransformations` guardrails to reduce false
positives (such as 「胖」 in brand names). For free-form generation that risks
tripping the filter, prefer `generate_text_structured`.

**`detect_objects`** requires a user-supplied Core ML model (`.mlmodel` or
`.mlmodelc`). All other tools work out of the box.

**`detect_trajectories`** needs a container AVFoundation can open — mp4 or mov.
WebM/VP9 fails with `Cannot Open`, so remux those to mp4 first. It looks for
objects following a parabolic path (sports, balls) against a stationary camera,
and reads at most 300 frames.

**`body_pose_3d` is removed from the public mode list.**
`VNDetectHumanBodyPose3DRequest` terminates the Swift Core process with an
uncaught Objective-C exception during `perform`, before Swift can catch it.
The Swift case still exists as a safety net (returns `unavailable` if a stale
client tries) but it's no longer advertised. Use `mode="body_pose"` for stable
2D pose detection.

**Apple Intelligence ceilings** — the following macOS 26 / 27 APIs *look* callable
in the SDK but are not actually usable from an unsigned daemon / CLI binary:

| API | Why blocked |
|---|---|
| Private Cloud Compute (`PrivateCloudComputeLanguageModel`) | *(macOS 27)* `respond()` fails with `ModelManagerError 1046` without Apple's managed entitlement (`com.apple.developer.private-cloud-compute`) and an approved provisioning profile |
| Writing Tools (`NSWritingToolsCoordinator`) | UI-bound (requires `NSView`) — we provide `proofread_text` / `rewrite_text` / `summarize_text` via Foundation Models instead |
| Image Playground (`ImageCreator`) | Returns `backgroundCreationForbidden` even from Terminal — Apple-only entitlement |
| Genmoji | Same path as `ImageCreator(style="emoji")`, same entitlement block |
| Visual Intelligence | Only `AppIntents` / `SemanticContentDescriptor` — schema-only, no standalone CLI API |
| Smart Reply | `CSSmartReply` is an internal symbol (only in `.tbd`, no public header) |

**Vision runtime tests** should run from an Xcode-built binary, Terminal, or
another unsandboxed local process. Sandboxed runners produce false
`CVPixelBuffer`, `ANECF`, or `request cancelled` errors.

---

## Operations

### Manage the service (HTTP mode)

`install.sh` registers a launchd agent that starts at login and auto-restarts
on crash. Manual control:

```bash
mcp-server/venv/bin/python mcp-server/doctor.py
bash start.sh                                           # bootstrap launchd agent
bash stop.sh                                            # bootout launchd agent
tail -f /tmp/apple-intel-mcp.log                        # logs
launchctl kickstart -k gui/$UID/com.apple-intel-mcp.server   # force restart
```

Environment variables (set them in the launchd plist, or when running `server.py`
directly):

| Variable | Default | Meaning |
|---|---|---|
| `APPLE_INTEL_PORT` | `11435` | HTTP port |
| `APPLE_INTEL_CALL_TIMEOUT` | `300` | Seconds one Swift Core call may take before the bridge kills and restarts it |
| `APPLE_INTEL_API_KEY` | `http.key` | Optional HTTP bearer token. The environment variable overrides the key file. |

The HTTP server accepts local callers without authentication if neither source is configured. To require a token under launchd, store a random token in `~/Library/Application Support/apple-intel-mcp/http.key` with permissions `0600` and restart the server. Set `APPLE_INTEL_MCP_TOKEN` to the same value in each client’s private environment. Configure the following header under Hermes `mcp_servers.apple-intelligence.headers` or OpenClaw `mcp.servers.apple-intelligence.headers`. stdio is unaffected.

```text
Authorization: Bearer ${APPLE_INTEL_MCP_TOKEN}
```

Allow 30 seconds beyond the Swift timeout for transport overhead. Use Hermes `timeout: 330` and OpenClaw `requestTimeoutMs: 330000` with the default 300-second Swift timeout.

### Agent lifecycle integration (optional)

If you run an agent gateway — [hermes](https://github.com/NousResearch/hermes-agent) (`ai.hermes.gateway`)
or [OpenClaw](https://openclaw.ai) (`ai.openclaw.gateway`) — and want its
start/stop to drive the MCP server too:

```bash
bash install-integration.sh    # install watchdog
bash uninstall-integration.sh  # remove watchdog (keeps mcp running)
```

This installs one launchd agent (`com.apple-intel-mcp.watchdog`) that polls
on a short interval and keeps the MCP server alive while any gateway is up. It is
**consumer-aware**: MCP stays up while **any** gateway is loaded and only stops
once **all** are gone.

| Gateway action | MCP reaction (one poll of lag) |
|---|---|
| any gateway starts | `bootstrap` MCP |
| all gateways stopped | `bootout` MCP |
| a gateway restarts | nothing — MCP stays up; the gateway reconnects to it |

The watchdog is **keep-alive only**: it never restarts MCP on a gateway restart.
MCP is a stable HTTP endpoint each gateway reconnects to on its own, so bouncing
it would needlessly drop other connected agents. If MCP itself crashes, its
launchd plist (`KeepAlive=true`) revives it.

Verify the integration:

```bash
launchctl print gui/$UID/com.apple-intel-mcp.watchdog
launchctl print gui/$UID/com.apple-intel-mcp.server
```

The watchdog is an interval job, so it normally appears as `spawn scheduled` or
`not running` between polls. Check `runs` and `last exit code = 0` to confirm it
is healthy.

The integration is purely additive — MCP runs fine on its own. To support
another agent, add its launchd label to `CONSUMER_LABELS` in
`bin/mcp-watchdog.sh`, then rerun `bash install-integration.sh` so the copy under
`~/Library/Application Support/apple-intel-mcp/` is refreshed. `install.sh`
prints a hint if it detects a gateway installed.

Manual lifecycle scripts still work:

```bash
bash stop.sh   # stops the watchdog first, then MCP
bash start.sh  # starts MCP, then the watchdog if the integration is installed
```

`start.sh` drops a marker at `/tmp/apple-intel-mcp.manual-start` so the watchdog
does not bootout the server you just asked for when no gateway happens to be
running. The first poll that sees a gateway removes the marker and hands MCP back
to the gateway-driven lifecycle; `stop.sh` and a reboot clear it too.

> The plist asks for `StartInterval` 3, but launchd throttles repeating jobs to a
> ten-second floor, so a poll actually lands about every 10 s. Sizing anything
> around the shorter figure will disappoint.

> Implementation note: the watchdog script is copied into
> `~/Library/Application Support/apple-intel-mcp/` at install time, because
> launchd refuses to execute shell scripts directly from `/Volumes/` on
> macOS 26 (TCC blocks it as "Operation not permitted"). The Python venv
> binary doesn't hit this restriction.

### Upgrade

```bash
bash upgrade.sh          # latest GitHub Release
bash upgrade.sh v1.2.3   # a specific GitHub Release tag
```

This resolves a GitHub Release tag, fetches tags, checks out that release in
detached HEAD mode, rebuilds the Swift core, updates the Python venv
dependencies, restarts or starts the installed launchd service, and refreshes
the agent lifecycle watchdog if it's installed (migrating any legacy per-agent
watchdog to the unified one). If tracked files have local changes, the script
stops before checkout so it does not overwrite your work. For non-standard
GitHub remotes, set `APPLE_INTEL_RELEASE_REPO=owner/repo`.

Both `install.sh` and `upgrade.sh` rebuild `mcp-server/venv` when it is broken
or was built with a different Python version than the one they find (for
example after a Homebrew Python upgrade). The old venv is restored if the
rebuild fails.

If the repo is on an external or `/Volumes` disk and the service does not
start after the venv was rebuilt (no log output, nothing listening on the
port), macOS is probably waiting for you to allow the new Python binary to
access that disk. Approve the prompt, or add the binary under System Settings
→ Privacy & Security → Files and Folders, then restart the service with
`launchctl kickstart -k gui/$(id -u)/com.apple-intel-mcp.server`.

### Uninstall

```bash
bash uninstall.sh   # removes mcp + watchdog (if installed)
```

---

## Development

### Architecture

```
┌────────────────────────────────────────────┐
│        AI Client (Claude / GPT / etc.)     │
└──────────────────┬─────────────────────────┘
                   │  MCP protocol
                   │  (stdio  OR  streamable-http :11435)
                   ▼
┌────────────────────────────────────────────┐
│   Python MCP server (mcp SDK 2.x)          │
│   mcp-server/server.py                     │
│   - 24 @mcp.tool definitions               │
│   - SwiftBridge: persistent subprocess +   │
│     async lock + JSON line protocol        │
└──────────────────┬─────────────────────────┘
                   │  stdin/stdout JSON lines
                   │  (IPCRequest / IPCResponse)
                   ▼
┌────────────────────────────────────────────┐
│   Swift Core Service (long-lived process)  │
│   swift-core/AppleIntelCore                │
│   - CoreService.swift   (request router)   │
│   - per-domain handlers (see modules)      │
│   - Apple frameworks loaded once on launch │
└──────────────────┬─────────────────────────┘
                   │
                   ▼
       FoundationModels  ←─ on-device LLM (~3B)
       Vision            ←─ 18 image / pose tasks
       NaturalLanguage   ←─ tokenize / NER / POS …
       Speech            ←─ offline STT
       AVFoundation      ←─ offline TTS
       SoundAnalysis     ←─ audio classification
```

**Why two processes?** The MCP Python SDK is Python-native; Apple AI frameworks are
Swift-only. The Swift binary stays resident so frameworks (which take seconds
to initialize) load once. The Python layer is thin — it handles MCP protocol,
schema/description, and serialization. Each `await bridge.call(...)` writes one
JSON line to stdin, reads one JSON line from stdout, under an `asyncio.Lock`
to keep the request/response stream serialized.

### Module structure

`swift-core/Sources/AppleIntelCore/` is split one handler per Apple-framework
concern. Adding a new tool follows a predictable pattern:

```
main.swift                 ← entry point (await CoreService.run())
Models.swift               ← IPCRequest / IPCResponse / JSONValue
HandlerError.swift         ← typed errors (invalidInput / unavailable / …)
CoreService.swift          ← request router — adds a `case "<tool>":` per tool
                             and forwards to the right handler
FoundationModelProvider.swift ← macOS 26/27 provider layer:
                             - #if canImport(...) + #available(macOS 27.0, *)
                             - multimodal image attachments, OCR/Barcode tools,
                               model info, permissiveContentTransformations
GenerateHandler.swift      ← FoundationModels:
                             - get_model_info / generate_text /
                               generate_text_structured (@Generable schemas)
TranslateHandler.swift     ← FM-prompt translation w/ per-target-language
                             instructions (avoids the "model thinks input is
                             already English" trap on zh→en)
WritingToolsHandler.swift  ← FM-prompt proofread / rewrite / summarize:
                             - NLLanguageRecognizer + CJK ratio routing
                             - per-language instructions (zh-Hant/zh-Hans/en/ja)
                             - Discord-aware (preserves @/:emoji:/```fences)
OCRHandler.swift           ← Vision text recognition (zh/en/ja/ko)
VisionExtHandler.swift     ← Vision: faces, barcodes, contours, text regions,
                             face landmarks, human bodies, horizon,
                             segment_foreground, aesthetics, optical_flow,
                             custom Core ML object detection, image similarity
VisionPoseHandler.swift    ← Vision: 2D body pose, hand pose, animals,
                             rectangles, saliency, document, person segment,
                             3D body pose (guarded — see Known limits)
AnalyzeHandler.swift       ← NL: sentiment, language detection, NER, keywords
NLAdvancedHandler.swift    ← NL: tokenize, lemmatize, POS tagging
NLEmbeddingHandler.swift   ← NL: word / sentence semantic similarity
TranscribeHandler.swift    ← Speech: offline STT (SFSpeechRecognizer)
SpeechSynthHandler.swift   ← AVFoundation TTS → .wav file + voice list
SoundHandler.swift         ← SoundAnalysis: ambient sound classification
MusicUnderstandingHandler.swift ← (macOS 27+) MusicUnderstanding: BPM, key, loudness, structure, instruments
MediaIntelligenceHandler.swift  ← (macOS 27+) MediaIntelligence: cross-image face grouping
```

**Adding a tool — checklist:**

1. Pick the matching handler (or create a new one if the framework is new).
2. Implement the Swift function — return a value, throw `HandlerError` on bad input.
3. In `CoreService.swift`, add a `case "<tool_name>":` that decodes params and calls the handler.
4. In `mcp-server/server.py`, add an `@mcp.tool()` function with WHEN/NOT-FOR docstring and an `await bridge.call("<tool_name>", {...})`.
5. Rebuild Swift (`swift build -c release`), restart MCP (`launchctl kickstart -k gui/$UID/com.apple-intel-mcp.server`).
6. Document in all three READMEs (`README.md`, `README.zh-Hant.md`, `README.zh-Hans.md`).

---

### Project structure

```
apple-intelligence-mcp/
├── install.sh / upgrade.sh / uninstall.sh
├── install-integration.sh / uninstall-integration.sh
├── start.sh / stop.sh
├── bin/
│   └── mcp-watchdog.sh            # polls hermes/openclaw gateways, syncs mcp state
├── mcp-server/
│   ├── server.py                  # MCPServer + SwiftBridge (~890 LOC)
│   ├── doctor.py                  # live HTTP + launchd health check
│   ├── requirements.txt           # mcp>=2,<3, httpx2>=2.5
│   └── tests/                     # Python unit & stdio smoke tests
├── swift-core/
│   ├── Package.swift              # macOS 26 deployment target, Swift 6 (Xcode 26 & 27)
│   ├── Info.plist                 # embedded speech recognition usage description
│   ├── Tests/AppleIntelCoreTests/ # Swift XCTest suite
│   └── Sources/AppleIntelCore/    # ~3,200 LOC, one handler per framework
│       ├── main.swift             # entry point
│       ├── CoreService.swift      # request router + stdout IPC isolation
│       ├── Models.swift           # IPC types
│       ├── HandlerError.swift     # typed errors
│       ├── FoundationModelProvider.swift  # 26/27 FM provider, multimodal, guardrails
│       ├── GenerateHandler.swift          # Foundation Models
│       ├── TranslateHandler.swift         # FM translation
│       ├── WritingToolsHandler.swift      # proofread/rewrite/summarize
│       ├── OCRHandler.swift               # Vision OCR
│       ├── VisionExtHandler.swift         # Vision detect tools
│       ├── VisionPoseHandler.swift        # Vision pose / motion
│       ├── AnalyzeHandler.swift           # NL sentiment/NER/keywords
│       ├── NLAdvancedHandler.swift        # NL tokenize/POS/lemma
│       ├── NLEmbeddingHandler.swift       # NL similarity
│       ├── TranscribeHandler.swift        # Speech STT
│       ├── SpeechSynthHandler.swift       # AVFoundation TTS
│       ├── SoundHandler.swift             # SoundAnalysis
│       ├── MusicUnderstandingHandler.swift # (macOS 27+) MusicUnderstanding
│       └── MediaIntelligenceHandler.swift  # (macOS 27+) MediaIntelligence face grouping
└── test-assets/                   # sample images for testing
```

---

## Disclaimer

This project is provided for educational and personal-productivity purposes
only, on an "as is" basis without warranty of any kind. You are solely
responsible for the content you process with it and for complying with all
applicable laws and the terms of service of any third-party website or service
you interact with. The authors accept no liability for any misuse.

---

## License

MIT
