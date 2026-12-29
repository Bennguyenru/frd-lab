# FRD Lab Hub design system

White pages, thin rules and one navy band, in the University of Greenwich palette (brand guidelines, March 2026). The university appears as text only; the mark in the header is the lab's own (`icons/icon.svg`). All styles live in the `<style>` block of `index.html`; every value below is a CSS custom property there. Light and dark themes come from `light-dark()`, so a token always has both values.

## Layout

| Width | Navigation |
|---|---|
| Up to 820px | App bar on top (logo, bell, account), five tabs at the bottom: Home, Projects, Progress, Library, More |
| 821 to 1279px | The same five sections in the top bar |
| 1280px and up | Every section in the top bar; the account circle opens More |

The navy `.band` appears only on Home and More. Every other page opens with a plain title.

## Tokens

### Colour

| Token | Light | Dark | Use |
|---|---|---|---|
| `--brand` (`--g`) | #005eb8 | #3abff0 | Primary buttons, current tab underline, links |
| `--brand-soft` (`--gT`) | #e6eff8 | brand at 31% | Quiet highlight |
| `--info` (`--b`) | #1d6a87 | #3abff0 | Informational badges |
| `--success` (`--y`) | #1a6d60 | #3addc2 | Done, present |
| `--danger` (`--bad`) | #b3261e | #ff8a80 | Late, errors, destructive confirmation |
| `--ink` | #00033d | #eef2fb | Headings and strong text |
| `--text` | #26295a | #d9deef | Body text |
| `--mute` | #595b81 | #a5aece | Secondary text |
| `--field` | #7d7f9c | #6a74ad | Borders of inputs and plain buttons (3:1) |
| `--bg`, `--card`, `--soft`, `--soft2`, `--line`, `--line2` | | | Page, surfaces, quiet fills and rules |
| `--navy`, `--blue`, `--sky`, `--turq` | | | Raw Greenwich colours: navy band, today marks, counts. Text on turquoise or sky is navy, never white |

No gradients.

### Type

Public Sans, 15px body (`--fs-base`), line height 1.55, sentence case, left aligned. Scale: `--fs-xs` 12, `--fs-sm` 13, `--fs-md` 14, `--fs-base` 15, `--fs-lg` 18; page titles `clamp(28px, 3.2vw, 36px)`. Weights: 400 body, 500 to 600 labels, 700 headings and buttons. Cooper Hewitt, the university's heading face, has no Vietnamese letters, so it is not used.

### Shape and depth

One radius, `--r` 4px; circles (`--r-round`) only for people and the bell. Surfaces are separated by 1px rules, not shadows. `--sh-2` is for dragged cards, `--sh-3` for dialogs.

## Components

| Component | Class | Notes |
|---|---|---|
| Button | `.btn` | `.pri` (one per view), `.dark`, `.ghost`, `.sm`. Min height 42px (36px for `.sm`) |
| Text link | `.link` | `.sm` |
| Text tabs | `.f` | Views and filters: underlined, `aria-pressed=true` or `aria-current` on the chosen one. No pills |
| Badge | `.badge` | `.ok`, `.ac`, `.bad`. Status only, never a button |
| Band | `.band` | Home and More only |
| Ruler | `.rul` | Home timeline, drawn to scale: axis, week ticks, today, milestones |
| Strip | `.strip` | One-line prompt with one action: weekly report, add to home screen, notifications |
| Task row | `.trow` | The whole row is a button |
| Publication row | `.pub` | Led by its next date |
| Link row | `.lrow` | Rows in More |
| Notification | `.nt` | `.new` until read |
| Progress | `.bar > i` | Width is the percentage |
| Dialog | `.ov > .dlg` | Built by `modal()`: `role=dialog`, focus stays inside, Escape closes, focus returns. Slides up from the bottom on phones |
| Toast | `#toast` | `role=status`, one short sentence |
| Kanban | `.kb > .kcol > .kcards > .kc` | `.hi`, `.done`; Enter opens a card, which can also be moved with its List field |
| Timeline | `.gwrap > .gt > .grw` | `.gb.done`, `.gb.late`, `.gb.proj`; today line `.gtoday` |

## Rules of thumb

1. One primary (`.pri`) action per screen; everything else is a plain `.btn`.
2. Use the semantic colour names in new code (`--success`, not `--y`). The short names stay as aliases.
3. No new hex values outside `:root`. Add a token instead.
4. Empty states are one sentence that says what to do next, without an icon.
5. Every interactive element needs a visible focus ring (`:focus-visible` already provides one) and a 36px or larger target.
