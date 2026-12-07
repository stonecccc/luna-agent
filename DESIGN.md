# Design System: Luna Agent (iOS & watchOS)

> **Version**: 2.1 Apple Pro Edition ("Apple Pro Titanium")  
> **Scope**: iPhone (iOS 17+ SwiftUI) & Apple Watch (watchOS 10+ SwiftUI)  
> **Stitch Project ID**: `10991795300508390235` (`Luna Agent Master Redesign`)  
> **Privacy Policy**: Zero personal data, zero real domains, zero secrets. All examples use sanitized synthetic placeholders.

---

## 1. Visual Theme & Atmosphere

**Apple Pro Titanium** — Inspired directly by Apple.com's Pro product pages (iPhone Pro, MacBook Pro, Apple Intelligence). Extreme industrial restraint, photographic clarity, and timeless readability. Zero cyberpunk neon, zero glowing cyan borders, zero AI purple gradients. Every surface feels like precision-anodized dark titanium floating over true OLED black (`#000000`), accented exclusively by Apple's signature restrained blue (`#2997FF` dark / `#0071E3` light) and whisper-thin hairline borders.

- **Density**: `6 / 10` — Calm, high-contrast Apple editorial clarity. Generous breathing room lets key metrics and typography lead without clutter.
- **Variance**: `7 / 10` — Asymmetric Bento grids and clean editorial chat flows; strictly no repetitive equal-width 3-column card rows.
- **Motion**: `6 / 10` — Native iOS fluid spring physics (`response: 0.34, dampingFraction: 0.86`). Subtle, restrained micro-states without distracting neon pulses.
- **Light / Dark Strategy**: Dual-mode parity modeled on Apple.com — **Dark Pro Mode** (Primary showcase: True Black `#000000` + Titanium Dark `#161617`/`#1D1D1F`) and **Light Ceramic Mode** (Apple.com Standard: Pure White `#FFFFFF` + Ceramic Light `#F5F5F7`).

---

## 2. Color Palette & Roles

Strictly **one primary brand accent** — **Apple Blue** (`#2997FF` in Dark Mode, `#0071E3` in Light Mode) — paired with Apple's neutral titanium grayscale. Cyberpunk cyan (`#4CC9F0`), neon glows, and purple/magenta AI gradients are strictly banned.

### Dark Mode (Primary Showcase — Apple Pro Website)

| Token Name | Hex / Value | SwiftUI Mapping | Functional Role |
| :--- | :--- | :--- | :--- |
| **True OLED Black** | `#000000` | `LunaColors.background` | Primary app canvas (seamless OLED black, matches Apple Pro pages) |
| **Titanium Surface** | `#161617` | `LunaColors.surfacePrimary` | Primary elevated Bento cards, hero telemetry blocks |
| **Space Gray Card** | `#1D1D1F` | `LunaColors.surfaceSecondary` | Secondary container fill, user message capsule, grouped sections |
| **Elevated Overlay** | `#2C2C2E` | `LunaColors.surfaceElevated` | Floating pills, active chips, secondary buttons, popovers |
| **Frosted Dark Glass** | `rgba(29, 29, 31, 0.78)` | `LunaColors.glassSurface` | Floating composer pill, 3-tab bottom bar, compact top HUD (`blur: 24pt`) |
| **Recessed Console** | `#111113` | `LunaColors.surfaceRecessed` | Code blocks, reasoning trace wells, inactive segmented tracks |
| **Titanium White** | `#F5F5F7` | `LunaColors.textPrimary` | Primary headlines, body prose, key metric values |
| **Apple Neutral Gray** | `#86868B` | `LunaColors.textSecondary` | Metadata, timestamps, secondary descriptions, subtitles |
| **Muted Graphite** | `#6E6E73` | `LunaColors.textTertiary` | Placeholders, inactive tab icons, subtle axis labels |
| **Micro Rim Border** | `rgba(255, 255, 255, 0.10)` | `LunaColors.rimTop` | 0.5pt subtle edge highlight on titanium cards & glass bars (`0.08–0.12`) |
| **Hairline Divider** | `rgba(255, 255, 255, 0.08)` | `LunaColors.separator` | 0.5pt structural horizontal rules and list dividers |
| **Apple Blue (Primary Accent)** | `#2997FF` | `LunaColors.accent` | Single primary accent: links, active tab tint, primary CTA, subtle guide rail |
| **Apple Blue Tint** | `rgba(41, 151, 255, 0.14)` | `LunaColors.accentSoft` | Active pill wash, subtle chart fill (no outer neon glow) |

### Light Mode (Apple.com Standard White — Complete Mapping)

| Token Name | Hex / Value | SwiftUI Mapping | Functional Role |
| :--- | :--- | :--- | :--- |
| **Pure White Canvas** | `#FFFFFF` | `LunaColors.background` | Primary app background |
| **Ceramic Surface** | `#F5F5F7` | `LunaColors.surfacePrimary` | Primary Bento cards, hero telemetry blocks |
| **Soft Stone Surface** | `#E8E8ED` | `LunaColors.surfaceElevated` | Secondary buttons, user message capsule, inactive tracks |
| **Frosted Light Glass** | `rgba(255, 255, 255, 0.82)` | `LunaColors.glassSurface` | Floating composer & 3-tab bottom bar (`blur: 24pt`) |
| **Recessed Light Well** | `#F0F0F5` | `LunaColors.surfaceRecessed` | Code blocks, reasoning trace panels |
| **Apple Ink Black** | `#1D1D1F` | `LunaColors.textPrimary` | Primary headlines, body prose, metric values |
| **Apple Secondary Gray** | `#6E6E73` | `LunaColors.textSecondary` | Metadata, timestamps, secondary labels |
| **Light Tertiary Gray** | `#86868B` | `LunaColors.textTertiary` | Placeholders, inactive icons |
| **Light Hairline Border** | `rgba(0, 0, 0, 0.08)` | `LunaColors.separator` | 0.5pt card outline and list dividers |
| **Apple Blue Light (Primary Accent)** | `#0071E3` | `LunaColors.accent` | Single primary accent in Light Mode (WCAG AA+ contrast on `#FFFFFF` & `#F5F5F7`) |
| **Apple Blue Light Tint** | `rgba(0, 113, 227, 0.10)` | `LunaColors.accentSoft` | Active chip wash, focus fill |

### Semantic Status Colors (Apple HIG System Palette — State Only, Never Decoration)

| State | Dark Hex | Light Hex | Usage |
| :--- | :--- | :--- | :--- |
| **Online / Nominal / Recovery** | `#30D158` | `#248A3D` | Connected dot, healthy recovery arc, verified badge, completed task |
| **Caution / Elevated Load** | `#FF9F0A` | `#B25000` | Quota threshold warning, elevated strain, pending sync |
| **Recording / Critical / Error** | `#FF453A` | `#D70015` | Watch active recording core, failed task, critical alert |

---

## 3. Typography Rules

Modeled on Apple's SF Pro & SF Mono typographic hierarchy: tight display tracking, crisp tabular numerals for live telemetry, and effortless reading rhythm.

| Role | Stitch / Web Font | iOS / watchOS SwiftUI | Size / Weight / Tracking | Usage |
| :--- | :--- | :--- | :--- | :--- |
| **Hero Metric** | `Geist` / `JetBrains Mono` | `.system(size: 36, weight: .semibold, design: .rounded)` + `.monospacedDigit()` | `36pt`, tracking `-0.03em` | Token quota readout, Recovery score, Watch active timer |
| **Display Title** | `Geist` | `.system(size: 24, weight: .semibold, design: .default)` | `24pt`, tracking `-0.025em` | Screen headers, Bento hero titles |
| **Section Header** | `Geist` | `.system(size: 16, weight: .semibold)` | `16pt`, tracking `-0.015em` | Card titles, Timeline stage headers (`01 Plan`) |
| **Body Prose** | `Geist` | `.system(size: 15, weight: .regular)` | `15pt`, line-height `1.52` | AI Markdown replies, user messages, daily tasks |
| **Micro Telemetry / Pill** | `JetBrains Mono` | `.system(size: 11, weight: .medium, design: .monospaced)` | `11pt`, tracking `+0.02em` | Model tag, Context %, Git branch, Session ID |

---

## 4. Component Stylings & Elevation

### Surface & Glass Hierarchy
- **Level 0 (Canvas)**: Pure `#000000` (Dark) / `#FFFFFF` (Light). Clean, flat, zero ambient colored fog or neon radial glow.
- **Level 1 (Titanium Card)**: `#161617` or `#1D1D1F` (Dark) / `#F5F5F7` (Light), `22pt` continuous corner radius (`RoundedRectangle(cornerRadius: 22, style: .continuous)`), `0.5pt` crisp border `rgba(255, 255, 255, 0.10)` (Dark) / `rgba(0, 0, 0, 0.06)` (Light).
- **Level 2 (Floating Frosted Glass HUD)**: `.ultraThinMaterial` tinted with `rgba(29, 29, 31, 0.78)` (Dark) / `rgba(255, 255, 255, 0.82)` (Light), `28pt` pill radius, `0.5pt` hairline stroke, soft natural shadow (`rgba(0,0,0,0.35)`, `y: 8, blur: 20`).

### Core Components
- **Buttons**: Tactile compression on press (`scaleEffect(0.97)`, `opacity(0.92)`). Primary CTA uses solid `#2997FF` (Dark) / `#0071E3` (Light) with crisp `#FFFFFF` label — zero outer glow. Secondary buttons use `#2C2C2E` (Dark) / `#E8E8ED` (Light) with `#F5F5F7` / `#1D1D1F` text. Minimum touch target `44x44pt`.
- **Telemetry Pills**: Compact `24pt` height capsules (`padding: 0 10pt`) with `#2C2C2E` fill, `0.5pt` `rgba(255,255,255,0.08)` border, `11pt` monospace text in `#F5F5F7` / `#86868B`, and a `6pt` status dot.
- **Editorial Chat Messages (Zero Bubble Clutter)**:
  - **AI Reply**: Full-width clean prose on `#000000` canvas anchored by a restrained `2pt` vertical `#2997FF` guide line on the left margin (no heavy box around text). Embedded Markdown tables and code blocks render as `#161617` recessed cards with `0.5pt` hairline border.
  - **User Message**: Compact right-aligned `#1D1D1F` titanium capsule (`18pt` corner radius, `0.5pt` `rgba(255,255,255,0.10)` border), max width `82%`, `#F5F5F7` text.
- **Floating Composer Capsule**: Detached `#1D1D1F` / frosted glass pill floating `10pt` above the bottom tab bar, housing attachment button (left), auto-expanding input field (center), and solid `#2997FF` circular send / voice trigger (right).
- **Full-Width 3-Tab Frosted Bottom Bar**: Edge-to-edge translucent glass bar with 3 crisp slots (**Chat**, **Board**, **Workbench**). Active tab uses `#2997FF` icon + label; inactive tabs use `#86868B`. No neon light-blade glow.

---

## 5. Layout Principles & Spacing

- **Base Grid**: `4pt` spatial unit. Standard horizontal screen margin `16pt`; Bento inter-card gutter `12pt`; internal card padding `16pt` (Hero cards `20pt`).
- **No Card-in-Card Nesting**: Inside a Bento card or Assistant section, separate sub-items with `0.5pt` hairline dividers (`rgba(255, 255, 255, 0.08)`) and generous vertical padding (`12pt`), never nested boxes.
- **Safe Area & Reachability**: Primary actions live in the natural thumb zone. Top HUD stays compact (`<= 44pt` height) to maximize reading area.

---

## 6. Motion & Interaction Choreography

- **Global Spring**: `Animation.spring(response: 0.34, dampingFraction: 0.86)` — poised, weighted, Apple-native deceleration.
- **Snappy Tactile**: `Animation.spring(response: 0.22, dampingFraction: 0.90)` — tab switching, pill toggles, button presses.
- **Restrained Live States**:
  - Connection dot: gentle 2.6s opacity breath (`0.6 → 1.0`) in `#30D158`.
  - Active task progress rail: crisp `2pt` `#2997FF` linear fill without harsh neon bloom.
  - Apple Watch recording core: clean concentric `#FF453A` ring expansion (`scale 1.0 → 1.32`, `opacity 0.45 → 0.0`).

---

## 7. Anti-Patterns (Strictly Banned)

1. **No Cyberpunk Cyan (`#4CC9F0`) or Neon Glows** — Never add blurred neon shadows, glowing borders, or sci-fi HUD scanlines.
2. **No AI Purple/Rainbow Gradients** — Keep the entire UI anchored in neutral titanium grays and Apple Blue `#2997FF` / `#0071E3`.
3. **No Heavy Bubble-Wrapped AI Text** — AI replies read like an Apple editorial brief directly on the canvas.
4. **No Repetitive Equal-Card Lists** — Workbench and Assistant maintain intentional Bento hierarchy.
5. **No Emojis in UI Chrome** — Use crisp SF Symbols (`weight: .medium`).
6. **No Real Personal Data** — All mockups strictly use sanitized synthetic placeholders.

---

## 8. Five Core Screens — SwiftUI Blueprint (Apple Pro Titanium)

### Screen 1: Main Chat (`MausBotChatView.swift` + `ChatComposerBar.swift`)
1. **Compact Floating Top HUD**: Single-row `#161617` / frosted glass bar (`44pt`) with `#30D158` connection dot, concise session title in `#F5F5F7`, and `#2C2C2E` monospace pills (`Pro Model` + mini circular context arc `38%` in `#2997FF`).
2. **In-Flight Task Strip**: Slim `36pt` `#161617` strip directly under HUD when running — `#2997FF` status dot, stage label, `#86868B` monospace timer, and crisp `2pt` `#2997FF` progress rail.
3. **Editorial Chat Stream**: Right-aligned `#1D1D1F` user capsules; full-width AI prose on `#000000` with a `2pt` left `#2997FF` accent rail, `#161617` embedded code/table cards, and subtle `#2C2C2E` inline action pills.
4. **Floating Capsule Composer + 3-Tab Frosted Bar**: Detached composer pill with solid `#2997FF` send button, floating above the edge-to-edge 3-tab bar (`Chat`, `Board`, `Workbench`).

### Screen 2: Workbench Cockpit (`LunaWorkbenchView.swift` + `LunaTokenUsageSummaryCard.swift`)
1. **Hero Telemetry Card (Full Width, `#161617`)**: "Token & Quota Telemetry" — bold `36pt` `#F5F5F7` tabular readout, crisp segmented bar (`#2997FF` primary + `#FF9F0A` threshold marker on `#2C2C2E` track), and 2-column hairline breakdown (Today Used / Official Remaining).
2. **Asymmetric 2-Column Bento Row (60% / 40%)**:
   - **Left (60%, `#161617`) — Personal Assistant Live Tile**: Clean `#30D158` recovery ring (`86`), location subtitle in `#86868B`, and next focus preview.
   - **Right (40%, `#1D1D1F`) — Vaultwarden Connect Tile**: Minimalist shield lock glyph, status pill (`Ready`), and solid `#2997FF` / `#2C2C2E` action button.
3. **Devices Matrix (`#161617`)**: Horizontal device status pills (Mac, Server, Watch) on `#2C2C2E` capsules with `#30D158` / `#FF9F0A` dots and `#86868B` latency (`12ms`).

### Screen 3: Personal Assistant Home (`PersonalAssistantView`)
1. **Dual-Core Health Hero (`#161617`)**: Side-by-side telemetry — Left: **Recovery Score** (`240°` arc in `#30D158` on `#2C2C2E` track, `36pt` `#F5F5F7` score); Right: **Training Load** (7-bar vertical histogram in `#2997FF` & `#86868B`).
2. **Location & Footprint Capsule (`#1D1D1F`)**: Full-width `40pt` capsule with city, weather temp, and compact footprint summary (`3 stops · 6.4 km`).
3. **Today's Top 3 Focus**: Clean editorial numbered list (`01`, `02`, `03` in `#2997FF` tabular mono) on `#000000` separated by `0.5pt` `rgba(255,255,255,0.08)` hairlines, with completion circles and `#86868B` time tags.
4. **One-Tap Follow-Up Dock**: Horizontal `#1D1D1F` prompt chips (`"Analyze sleep recovery"`, `"Adjust today's plan"`, `"Log quick note"`).

### Screen 4: Board & Sub-Session Detail (`LunaBoardView.swift` + `BoardDetailView.swift`)
1. **Metadata Capsule Strip**: Horizontal `#1D1D1F` monospace pills: `[Model: Pro]` `[Ctx: 42%]` `[git: main]` `[#a8f2c]`.
2. **Active Task Card (`#161617`)**: Clean top status card with `2pt` `#2997FF` left accent edge, current stage, and `#86868B` elapsed timer.
3. **Three-Stage Structured Timeline**:
   - **`01 PLAN`**: Numbered checklist with `#30D158` completed checks and `#2997FF` active step.
   - **`02 REASONING & TRACE`**: Collapsible `#111113` recessed console block with crisp monospace tool trace.
   - **`03 DELIVERABLES`**: High-contrast `#161617` outcome card with file rows and `#30D158` `Verified` pill.

### Screen 5: Apple Watch Companion (`WatchRecorderHomeView.swift`)
1. **Edge-to-Edge True Black OLED Canvas (`#000000`)**: Seamlessly merges into the Apple Watch bezel. Zero colored fog or neon halo.
2. **Compact Top Telemetry Bar**: Left `#30D158` / `#FF453A` dot + phase label (`Recording`), right `#F5F5F7` tabular timer (`00:42`).
3. **Central Acoustic Core**: Oversized `88pt` tactile circular core in Apple System Red (`#FF453A`) when recording (or `#2997FF` / `#1D1D1F` when standby) with crisp white waveform bars and subtle thin concentric ring — authentic Apple Watch Voice Memos / Action precision.
4. **Bottom Sync Capsule (`#1D1D1F`)**: Clean `24pt` pill (`Synced · 0 pending`) in `#86868B`.

---

## 9. Stitch High-Fidelity Visual Assets Index (1:1 SwiftUI Reference)

- **Stitch Project**: `Luna Agent Master Redesign` (`projects/10991795300508390235`)
- **Stitch Design System**: `Apple Pro Titanium` (`assets/15777760679874978272`)
- **Local Metadata**: `.stitch/metadata.json`

| Screen | Stitch Screen ID | Local PNG Preview | Local HTML Spec |
| :--- | :--- | :--- | :--- |
| **01 Main Chat** | `f625543444df4b989007c05110298af1` | `.stitch/designs/01-main-chat.png` | `.stitch/designs/01-main-chat.html` |
| **02 Workbench Cockpit** | `af6d840f3f1346429636c0d4bf5ba18b` | `.stitch/designs/02-workbench-cockpit.png` | `.stitch/designs/02-workbench-cockpit.html` |
| **03 Personal Assistant** | `606b9ca0bc9d4905852f64a5275bcbf2` | `.stitch/designs/03-personal-assistant.png` | `.stitch/designs/03-personal-assistant.html` |
| **04 Board & Sub-Session Detail** | `fb0308649a4145f1a7a0d56fe803efcb` | `.stitch/designs/04-board-subsession-detail.png` | `.stitch/designs/04-board-subsession-detail.html` |
| **05 Apple Watch Companion** | `479c69011fd64c448ac1adfc9e045195` | `.stitch/designs/05-apple-watch-companion.png` | `.stitch/designs/05-apple-watch-companion.html` |
