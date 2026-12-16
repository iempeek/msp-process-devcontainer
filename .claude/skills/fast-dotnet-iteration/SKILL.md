---
name: fast-dotnet-iteration
description: Build and test the MSPProcess backend fast while iterating. Use before every `dotnet build` / `dotnet test` in MSPProcess, when a build or test run is slow, and when switching between staging- and develop-based branches. Replaces full-solution rebuilds after each edit with incremental per-project builds and narrow test filters; no full build locally, PR CI does it.
---

# Fast .NET iteration (MSPProcess)

Tests in `Tests/MspProcess.Tests` run in 20-60 s. The time goes into
building: the test project references almost all ~100 projects, so a plain
`dotnet build Tests/MspProcess.Tests` after touching a shared project
(`Core/AlertManager.Services`, an integration) rebuilds half the solution,
5-6 min per edit. A day of that cost 40+ minutes per review round.

## Inner loop (every edit)

1. Build only the projects you changed, in dependency order, each with
   `--no-dependencies` (it builds that project and reuses the existing
   outputs of its references):
   ```bash
   dotnet build Core/AlertManager.Services --no-dependencies -p:RunAnalyzers=false
   dotnet build Web/AlertManager.Api --no-dependencies -p:RunAnalyzers=false   # if a controller changed
   dotnet build Tests/MspProcess.Tests --no-dependencies -p:RunAnalyzers=false
   ```
   A project that changed but is not listed stays stale; list every one.
   If a build reports a missing type or member from a reference, that
   reference changed too - add it to the list.
2. Run only the test classes you touched, without rebuilding:
   ```bash
   dotnet test Tests/MspProcess.Tests --no-build \
     --filter "FullyQualifiedName~EuvSendGuardTests|FullyQualifiedName~VerificationsControllerSendGateTests"
   ```
3. Compile the tests before starting any reviewer subagent or long run, so
   a compile error is not found after a 5-minute build.

Never use broad filters (`~Verification`, `~Autotask`, `~ConnectWise`) in
the inner loop: they pull in 1800+ tests.

Measured on 2026-11-27 (8 cores, warm compiler server):
| Step | Time |
|---|---|
| one integration project, `--no-dependencies` | 5-7 s |
| `Core/AlertManager.Services`, analyzers on / off | 24 s / 19 s |
| `Tests/MspProcess.Tests` when a test file changed (analyzers off) | ~85 s |
| `Tests/MspProcess.Tests` when only prod code changed | seconds (ref assemblies unchanged, no recompile) |
| `dotnet test --no-build` with a 700-test filter | ~45 s |

So: in the inner loop add `-p:RunAnalyzers=false` (StyleCop is enforced by
CI/SonarQube and by the gate build). Batch test-file edits into one
compile of the test project - it is the most expensive step. A change to a
public signature in a referenced project forces the test project to
recompile; private/body changes do not.

## Before commit: no local gate build

Full builds, the full test suite and full frontend typechecks are the PR
pipelines' job, not ours. Each one costs many minutes and a lot of tokens
(2026-12-08: a gate build of the test project plus a full `tsc --noEmit`
of AlertManager.Web after a staging merge, both stopped by the user).

- Code changed: build only the touched projects with `--no-dependencies`
  (inner loop above) and run `dotnet test --no-build --filter` on the test
  classes for the touched code and its direct callers. That is the whole
  local check.
- Merge, rebase or conflict resolution with no new logic: no build and no
  tests. Check `git grep` for references to removed types/members, commit,
  and let PR CI build.
- Frontend: never `tsc --noEmit` over a whole app (15-25 min). At most
  lint/typecheck the changed files, or run `vitest run <file>` for a
  touched test.
- Never run the whole `Tests/MspProcess.Tests` project (~21,000 tests,
  15+ min, can hang on network calls). This overrides the "full build/test
  once at the end" line in `MSPProcess/CLAUDE.md`.
- Don't start builds in the background "just in case" and don't poll long
  jobs. In the report say what ran and that the rest is left to CI.

Never rebuild the test project while a test run is in progress - the run
then mixes old and new assemblies and its result means nothing.

## Branches

staging- and develop-based branches differ a lot; one checkout between them
invalidates almost every project and costs a near-full rebuild, twice.
For the second branch use a separate worktree outside the repo and build
there:
```bash
git -C MSPProcess worktree add /tmp/mspp-develop <branch>
```
Cherry-pick and test in the worktree; the main checkout keeps its
incremental state. Remove it when done (`git worktree remove`).

## Machine hygiene

The devcontainer has 8 cores and ~15 GB RAM, shared with the user's running
apps. Keep the user's backend (`AlertManager.Api` on :5000) and frontend
(Vite on :3000) running - never stop them without asking.
- MSBuild nodes started with `/nodeReuse:true` outlive their build (parent
  PID 1) and are picked up by the next build. Never kill them while any
  build or test run is in progress - that fails it with MSB4166 "child node
  exited prematurely". To free them and a bloated `VBCSCompiler`, run
  `dotnet build-server shutdown` only when no build is running.
- Do not start a second build or test run while one is running; wait for
  the first to finish.
- Do not build or test while a multi-agent review is running: 25 agents
  grepping five worktrees made builds 5-10x slower.
- Search with `git grep -n X -- '<path glob>'`, never `grep -r` from a repo
  root: a `grep -r` over `mspprocess-ui` (node_modules) ran 27 minutes and
  slowed every build. Check `ps -eo pid,etime,pcpu,args --sort=-pcpu` when
  builds are slow and kill orphaned greps left by stopped agents.

## Report

When you report test results, state what was built (`--no-dependencies`
list or full), the filter, and the counts, and say that the full suite is
left to CI. Do not claim a full run when only the inner loop ran.
