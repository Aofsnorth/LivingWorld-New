## Summary

<!-- Describe what this PR changes and why. -->

## Target Protocol / Subsystem

- [ ] Java Edition `26.3` (protocol `777`)
- [ ] Bedrock Edition `26.66` (protocol `2225`)
- [ ] Crossplay / Shared Core / World / Entity / Gameplay
- [ ] Native C99 Shim (`src/native/`)
- [ ] Docs / Tooling / CI

## Verification

<!-- Paste exact commands run and observed results (never fabricate checks). -->

- [ ] `goose format --check`
- [ ] `python tools/cli/check_deps.py` (`0` violations, `0` cycles)
- [ ] `python tools/cli/check_governance.py` (`0` violations)
- [ ] `python tools/cli/run_ci.py` (`PASS/FAIL` counts)
- [ ] Zero new compiler warnings in `goose build`
- [ ] All modified source files remain `<= 2,000` lines (excluding `src/native/data/`)
