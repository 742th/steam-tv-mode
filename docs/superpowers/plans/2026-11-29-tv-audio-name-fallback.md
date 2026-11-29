# TV Audio Name Fallback Implementation Plan

> **For agentic workers:** Use superpowers:executing-plans to implement this plan. Steps use checkbox syntax for tracking.

**Goal:** Let setup store an audio name such as Samsung when the TV output is missing from the current device list, then resolve that unique output after TV display activation.

**Architecture:** Keep the current ID-based choices and config fields for compatibility. Add an optional TV audio name selector in setup, resolve it against SoundVolumeView Name and Device Name after the TV display is active, wait up to 15 seconds for enumeration, and fail with candidate details for ambiguous matches.

**Tech Stack:** Windows PowerShell 5.1, SoundVolumeView, mocked PowerShell regression scripts, Windows CI.

---

## Chunk 1: Installer choice and runtime resolution

### Task 1: Persist a custom TV audio name

**Files:**
- Modify install-task.ps1
- Modify tests/installer.ps1

- [ ] Add named installer regressions for choosing the custom TV audio option and persisting TvAudioName, plus the existing TvAudioId command-line setup.
- [ ] Run pwsh -NoProfile -File tests/installer.ps1 on Windows and verify the new custom-name test fails before implementation because TvAudioName is unsupported.
- [ ] Add the final custom-name option to the TV audio list. Read a non-empty name such as Samsung, while PC audio remains selected by Item ID.
- [ ] Persist exactly one TV selector in settings, either TvAudioName or TvAudioId.
- [ ] Run pwsh -NoProfile -File tests/installer.ps1 and verify the portable checks pass. Windows CI must exercise task registration and interactive selection.

### Task 2: Resolve the configured name after activating the TV

**Files:**
- Modify tv-mode.ps1
- Modify mode-common.ps1
- Modify tests/run.ps1
- Modify tests/windows-mocks.ps1

- [ ] Add runtime regressions for a name match appearing after a delay, an absent match timing out, multiple matches, and legacy exact-ID settings.
- [ ] Run pwsh -NoProfile -File tests/run.ps1 and verify the new runtime cases fail before implementation. Run again after the implementation and verify they pass.
- [ ] Prefer TvAudioName when present and retain TvAudioId as the fallback for existing settings.
- [ ] Resolve the selector against SoundVolumeView Name and Device Name, case-insensitively. Treat an exact Item ID as an exact match.
- [ ] Retry missing or not-yet-applied TV audio selection for 15 seconds. Fail clearly on multiple name matches and list their names and IDs.
- [ ] Log the resolved Item ID after all three Windows default audio roles match it.

### Task 3: Document setup

**Files:**
- Modify README.txt

- [ ] Explain the custom TV audio name option and that matching occurs after the TV display activates.
- [ ] Document -TvAudioName for non-interactive setup and retain the existing -TvAudioId parameter.
- [ ] Run both PowerShell test scripts and check git diff --check
