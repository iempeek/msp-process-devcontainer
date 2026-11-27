---
name: fast-dotnet-iteration
description: Build and test the MSPProcess backend fast while iterating. Use before every `dotnet build` / `dotnet test` in MSPProcess, when a build or test run is slow, and when switching between staging- and develop-based branches. Replaces full-solution rebuilds after each edit with incremental per-project builds and narrow test filters; one full build only before commit.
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
   dotnet build Core/AlertManager.Services --no-dependencies
   dotnet build Web/AlertManager.Api --no-dependencies        # if a controller changed
   dotnet build Tests/MspProcess.Tests --no-dependencies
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

## Gate (once, before asking to commit)

- One normal build of the test project (`dotnet build Tests/MspProcess.Tests`),
  which also rebuilds every dependent of what you changed.
- One wider test run over the areas the change touches.
- Run both in the background (`run_in_background`), not with a foreground
  timeout - a timed-out foreground build is killed and leaves orphaned
  MSBuild nodes behind.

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

## Report

When you report test results, state what was built (`--no-dependencies`
list or full), the filter, and the counts. Do not claim a full run when
only the inner loop ran.
