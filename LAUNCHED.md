# Launched: Agent Island Pro 1.0.0

Released December 9, 2026.

## The release

- **GitHub release:** https://github.com/mrb0908-arch/agent-island-pro/releases/tag/v1.0.0 (private repo, see "Still to do")
- **Download:** https://github.com/mrb0908-arch/agent-island-pro/releases/download/v1.0.0/AgentIslandPro-1.0.0.dmg
- **File:** `AgentIslandPro-1.0.0.dmg`, 2,693,481 bytes, universal (Apple silicon and Intel), macOS 14 or later
- **SHA-256:** `9a2a637f944b0401ae19b3a202343afcc367c925abd0688ae52d7758cf5ab89d` (the uploaded copy was downloaded again and matches)
- **Source:** commit `79a73f4`, tag `v1.0.0`, branch `main`
- **Signing:** signed with Developer ID Application: Michael Brown (DQCG6D4Q9N), hardened runtime, secure timestamp. `codesign --verify --deep --strict` passes on the app and the DMG.
- **Notarization:** not done; Gatekeeper reports "Unnotarized Developer ID". The missing credential and the fix are in `LAUNCH_BLOCKED.md`.

## Launch gate

| Check | Result |
| --- | --- |
| Release build | succeeded, 0 errors, 0 compiler warnings (one Xcode note that App Intents metadata was skipped; the app has no App Intents) |
| Core tests (`AgentIslandKit`) | 96 of 96 passed |
| App tests (`AgentIslandProTests`) | 22 of 22 passed, including the golden path |
| Golden path on the exported, signed Release app | passed, 9 of 9 steps, exactly 2 notifications |
| Golden-path UI test (`AgentIslandProUITests`) | built, not run: needs macOS Automation Mode, which asks for an admin password (`BLOCKED.md`) |
| README.md and screenshots | `README.md`, 4 screenshots in `screenshots/` |
| TODO or FIXME in shipped code | none |

## The landing page

- `docs/index.html` with `docs/styles.css`, self-hosted font and app-rendered images in `docs/assets/`. It makes no outside requests.
- Sections: the island under the nav with the download, a before and after, the screens (menu bar, history, costs), what it needs, the $29 price, three questions, and the download beside the overview window.
- To look at it locally: `cd docs && python3 -m http.server 8000`, then open http://localhost:8000 (opening the file directly works too, with a fallback font).
- It is not online yet. GitHub Pages needs the repo public (or a paid plan for a private repo).

## Still to do (Mike)

1. **Decide whether the repo goes public.** Until it does, the download link and release page return "not found" for everyone but you. To publish: `gh repo edit mrb0908-arch/agent-island-pro --visibility public --accept-visibility-change-consequences`, then turn on Pages from `main` and `/docs`: `gh api repos/mrb0908-arch/agent-island-pro/pages -X POST -f "source[branch]=main" -f "source[path]=/docs"`. The page would then be at https://mrb0908-arch.github.io/agent-island-pro/. (Or keep the code private and put the DMG and page somewhere else; the links in `docs/index.html` would need updating.)
2. **Notarize** (about five minutes): follow `LAUNCH_BLOCKED.md`, then upload the new DMG to the same release.
3. **Add the checkout link.** In `docs/index.html`, point the hero's "Buy Pro, $29" button at the checkout page instead of `#pro`, and replace the dashed "opens soon" text in the price section with the link.
4. **Post the thread** in `X_POST.md`, after step 1.
5. Optional: run the UI test (`BLOCKED.md`).
