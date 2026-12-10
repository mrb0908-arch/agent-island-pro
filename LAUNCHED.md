# Launched: Agent Island Pro 1.0.0

Released December 9, 2026. The DMG on the release is the notarized build, uploaded the same night.

## The release

- **GitHub release:** https://github.com/mrb0908-arch/agent-island-pro/releases/tag/v1.0.0 (private repo, see "Still to do")
- **Download:** https://github.com/mrb0908-arch/agent-island-pro/releases/download/v1.0.0/AgentIslandPro-1.0.0.dmg
- **File:** `AgentIslandPro-1.0.0.dmg`, 2,697,523 bytes, universal (Apple silicon and Intel), macOS 14 or later
- **SHA-256:** `b0c2e2403d994c735819765294249b4ca467483ea2c65d27f67424580ddab1cc`. The uploaded copy was downloaded again and matches.
- **Source:** tag `v1.0.0` (commit `79a73f4`), branch `main`. The app's source has not changed since the tag. Only `scripts/release.sh` and these notes changed after it.
- **Signing:** Developer ID Application: Michael Brown (DQCG6D4Q9N), with the hardened runtime and a secure timestamp. `codesign --verify --deep --strict` passes on the app and the DMG.
- **Notarization:** done. Apple accepted the app and the DMG on the first try, and both tickets are stapled. Gatekeeper reports "Notarized Developer ID" for both, including on a copy downloaded back from the release. `LAUNCH_BLOCKED.md` explains how, and what the first run missed.

## Launch gate

| Check | Result |
| --- | --- |
| Release build | succeeded, 0 errors, 0 compiler warnings (one Xcode note that App Intents metadata was skipped; the app has no App Intents) |
| Core tests (`AgentIslandKit`) | 96 of 96 passed |
| App tests (`AgentIslandProTests`) | 22 of 22 passed, including the golden path |
| Golden path on the exported, signed Release app | passed, 9 of 9 steps, exactly 2 notifications |
| Notarization | app and DMG accepted by Apple and stapled; Gatekeeper: "Notarized Developer ID" |
| The shipped DMG, mounted read-only | the app inside passes `codesign --verify --deep --strict`, `stapler validate`, Gatekeeper and the golden path (9 of 9) |
| Copy downloaded back from the release | same SHA-256; `stapler validate` and Gatekeeper pass |
| Golden-path UI test (`AgentIslandProUITests`) | built, not run: needs macOS Automation Mode, which asks for an admin password (`BLOCKED.md`) |
| README.md and screenshots | `README.md` and 4 screenshots in `screenshots/`. Rendered again from the notarized app, 7 of the 9 page and README images came out byte for byte the same. The 2 history images differ only on an animated status dot, by at most 2 of 255 in a colour channel, so the committed images were kept. |
| TODO or FIXME in shipped code | none |

## The landing page

- `docs/index.html` with `docs/styles.css`, a self-hosted font and app-rendered images in `docs/assets/`. It makes no outside requests.
- Sections: the island under the nav with the download, a before and after, the screens (menu bar, history, costs), what it needs, the $29 price, three questions, and the download beside the overview window, with the SHA-256.
- To look at it locally: `cd docs && python3 -m http.server 8000`, then open http://localhost:8000. Opening the file directly also works (checked in Chrome).
- It is not online yet. GitHub Pages needs the repo public (or a paid plan for a private repo).

## Still to do (Mike)

1. **Decide whether the repo goes public.** Until it does, the download link and release page return "not found" for everyone but you. To publish: `gh repo edit mrb0908-arch/agent-island-pro --visibility public --accept-visibility-change-consequences`, then turn on Pages from `main` and `/docs`: `gh api repos/mrb0908-arch/agent-island-pro/pages -X POST -f "source[branch]=main" -f "source[path]=/docs"`. The page would then be at https://mrb0908-arch.github.io/agent-island-pro/. (Or keep the code private and put the DMG and page somewhere else; the links in `docs/index.html` would need updating.)
2. **Add the checkout link.** In `docs/index.html`, point the hero's "Buy Pro, $29" button at the checkout page instead of `#pro`, and replace the dashed "opens soon" text in the price section with the link.
3. **Post the thread** in `X_POST.md`, after step 1.
4. Optional: run the UI test (`BLOCKED.md`).
