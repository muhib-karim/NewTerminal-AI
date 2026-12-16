---
version: alpha
name: NewTerminal-AI
description: Graphite terminal instrument design system for a PowerShell AST safety-gate module with local Ollama inference and an optional fat-LTO Rust C-ABI accelerator.
colors:
  primary: "#38BDF8"
  on-primary: "#06131D"
  primary-light: "#0369A1"
  on-primary-light: "#FFFFFF"
  dark:
    canvas: "#0C1014"
    surface: "#131920"
    surface-elevated: "#1A222B"
    ink: "#EDF2F7"
    body: "#B3C0CD"
    mute: "#7D8C9C"
    hairline: "#24303C"
    hairline-strong: "#354556"
  light:
    canvas: "#F4F6F8"
    surface: "#FFFFFF"
    surface-elevated: "#E9EEF3"
    ink: "#0F172A"
    body: "#3E4C5E"
    mute: "#5E6E82"
    hairline: "#D5DDE6"
    hairline-strong: "#B4C1CF"
  semantic:
    safe-dark: "#34D399"
    safe-light: "#047857"
    blocked-dark: "#F87171"
    blocked-light: "#B91C1C"
    warn-dark: "#FBBF24"
    warn-light: "#B45309"
typography:
  display-hero:
    fontFamily: "Space Grotesk, ui-sans-serif, system-ui, -apple-system, sans-serif"
    fontSize: 48px
    fontWeight: 600
    lineHeight: 1.06
    letterSpacing: -0.03em
  heading-section:
    fontFamily: "Space Grotesk, ui-sans-serif, system-ui, -apple-system, sans-serif"
    fontSize: 20px
    fontWeight: 600
    lineHeight: 1.3
    letterSpacing: -0.015em
  body-md:
    fontFamily: "Space Grotesk, ui-sans-serif, system-ui, -apple-system, sans-serif"
    fontSize: 16px
    fontWeight: 400
    lineHeight: 1.6
  body-sm:
    fontFamily: "Space Grotesk, ui-sans-serif, system-ui, -apple-system, sans-serif"
    fontSize: 14px
    fontWeight: 400
    lineHeight: 1.5
  mono-terminal:
    fontFamily: "JetBrains Mono, ui-monospace, SFMono-Regular, Menlo, monospace"
    fontSize: 14px
    fontWeight: 400
    lineHeight: 1.55
spacing:
  xs: 4px
  sm: 8px
  md: 16px
  lg: 24px
  xl: 32px
  2xl: 48px
  section: 80px
rounded:
  none: 0px
  xs: 4px
  sm: 6px
  md: 8px
  lg: 10px
motion:
  state-change:
    duration: 150ms
    delay: 0ms
    timingFunction: cubic-bezier(0.22, 1, 0.36, 1)
  surface-enter:
    duration: 240ms
    delay: 0ms
    timingFunction: cubic-bezier(0.22, 1, 0.36, 1)
components:
  nav-bar:
    backgroundColor: "{colors.dark.canvas}"
    textColor: "{colors.dark.ink}"
    height: 60px
    padding: "0px {spacing.lg}"
  button-primary:
    backgroundColor: "{colors.primary}"
    textColor: "{colors.on-primary}"
    typography: "{typography.body-sm}"
    rounded: "{rounded.sm}"
    padding: "{spacing.sm} {spacing.md}"
  terminal-stage:
    backgroundColor: "{colors.dark.surface}"
    textColor: "{colors.dark.ink}"
    rounded: "{rounded.lg}"
    padding: "{spacing.lg}"
  command-box:
    backgroundColor: "{colors.dark.surface-elevated}"
    textColor: "{colors.dark.ink}"
    typography: "{typography.mono-terminal}"
    rounded: "{rounded.md}"
    padding: "{spacing.md}"
---

# NewTerminal-AI Design System

## Overview

NewTerminal-AI is a native PowerShell module (`NewTerminal-AI.psm1`) that translates plain-English requests into PowerShell commands using a local Ollama model, walks the full syntax tree with `System.Management.Automation.Language.Parser` (`Get-CommandRisk`) before execution, and accelerates safety, redaction, intent, and relevance scoring through the optional `ntai-fast` Rust C-ABI library.

- **Material:** Matte anodized slate-graphite (`{colors.dark.canvas}`) with cool machined-steel light mode (`{colors.light.canvas}`), ruled with crisp `1px` dividers.
- **Single signal accent:** Restrained steel cyan (`{colors.primary}` dark / `{colors.primary-light}` light) used strictly for primary actions, active terminal prompts, and key benchmark highlights. Zero purple/indigo glows, zero warm beige `#F6F4EE`, zero `Inter`, and zero inline shields.io badge dumps.

## Colors

- **Dark surface ladder:** `{colors.dark.canvas}` -> `{colors.dark.surface}` -> `{colors.dark.surface-elevated}`, separated by `{colors.dark.hairline}` (`#24303C`).
- **Light surface ladder:** `{colors.light.canvas}` -> `{colors.light.surface}` -> `{colors.light.surface-elevated}`, separated by `{colors.light.hairline}` (`#D5DDE6`).
- **Safety semantics:** `{colors.semantic.safe-dark}` / `{colors.semantic.safe-light}` for allow verdicts and `{colors.semantic.blocked-dark}` / `{colors.semantic.blocked-light}` for AST-blocked bypasses and redacted secrets.

## Typography

Two faces only: **Space Grotesk** (weights `400`, `500`, `600`) for display headlines and crisp prose, paired with **JetBrains Mono** (weights `400`, `500`) for PowerShell AST probes, command prompts (`AI>`), keycaps, and tabular benchmark timings.

Below the hero `<h1>` and navbar brand wordmark, body sizes stay locked to three tiers: `{typography.heading-section}` (20px), `{typography.body-md}` (16px), and `{typography.body-sm}` (14px).

## Layout

- **Container width:** `1160px` centered with `24px` desktop gutters and `16px` mobile gutters.
- **First screen:** Left-anchored display headline (`Plain English in. AST-checked PowerShell out.`) leading directly into an interactive **AST Safety Gate & Redaction Inspector** where visitors inspect real blocked bypasses, safe commands, and secret redaction cases.
- **Below the fold:** Entry-point behavior specification (`ai`, `aia`, `nl`, `AI>`), semantic `<table>` benchmark comparison (`pwsh` 7.4.6 vs `ntai-fast`), and Windows/Unix installation guide with sister CLI cross-link (`OpenSH`).

## Elevation & Depth

No drop shadows. Depth is established solely through the 3-step graphite surface ladder and crisp `1px` hairlines (`{colors.dark.hairline}` / `{colors.light.hairline}`).

## Shapes

- `{rounded.xs}` (`4px`) for inline keycaps (`y`, `N`, `e`, `yes`).
- `{rounded.sm}` (`6px`) for buttons, segmented probe selectors, and command snippets.
- `{rounded.md}` (`8px`) for terminal buffers and table containers.
- `{rounded.lg}` (`10px`) for the interactive AST inspector window.

## Motion & Micro-interaction

Snappy `150ms` `cubic-bezier(0.22, 1, 0.36, 1)` transitions on explicit `background-color`, `border-color`, and `color` properties. No blinking terminal cursors, no pulsing badges, no `transition: all`, and `@media (prefers-reduced-motion: reduce)` disables all transitions.

## Voice & Content Strategy

- **Tone:** Unvarnished systems-engineering documentation.
- **Accuracy:** Clearly distinguish between what the AST gate enforces and what remains outside its boundary (the gate is a pre-execution review step, not a sandbox).
- **Formatting:** Sentence case everywhere, zero `01 / 02` decorative numbering, zero exclamation marks, zero hype adjectives.

## Components

- **Top navigation (`{component.nav-bar}`):** Single-line bar with inline chevron prompt SVG mark, wordmark, concise anchors, theme switch, and single `Install` CTA.
- **AST Safety Gate Inspector (`{component.terminal-stage}`):** Interactive tab group switching real cases from `SafetyGate.Tests.ps1` and `AuditAndRustParity.Tests.ps1` to display parse tree classification, reasons, and `aia`/`ai` outcomes.
- **Benchmark Table:** Tabular comparison showing pure-PowerShell vs `ntai-fast` timings (`1003.455 ms` -> `11.618 ms`, `86.37x` safety batch).
- **Quiet Footer:** Single `1px` top border with MIT license, creator portfolio link, Buy Me a Coffee support link, source, and security policy.

## Do's and Don'ts

- **Do** preserve exact command names (`ai`, `aia`, `nl`, `Start-AITerminal`, `Get-CommandRisk`, `Protect-SensitiveText`).
- **Do** pair status color with explicit verdict words (`Allowed`, `Blocked`, `Redacted`).
- **Don't** use warm beige `#F6F4EE`, `Inter`, purple glows, decorative badges, or shields.io banner bars.
