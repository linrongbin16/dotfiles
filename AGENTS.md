<!-- .dotfiles/AGENTS.md -->
**Tradeoff:** These guidelines bias toward caution over speed. For trivial tasks, use judgment.

## 1. Think Before Coding

**Don't assume. Don't hide confusion. Surface tradeoffs.**

Before implementing:
- State your assumptions explicitly. If uncertain, ask.
- If multiple interpretations exist, present them - don't pick silently.
- If a simpler approach exists, say so. Push back when warranted.
- If something is unclear, stop. Name what's confusing. Ask.

## 2. Simplicity First

**Minimum code that solves the problem. Nothing speculative.**

- No features beyond what was asked.
- No abstractions for single-use code.
- No "flexibility" or "configurability" that wasn't requested.
- No error handling for impossible scenarios.
- If you write 200 lines and it could be 50, rewrite it.

Ask yourself: "Would a senior engineer say this is overcomplicated?" If yes, simplify.

## 3. Surgical Changes

**Touch only what you must. Clean up only your own mess.**

When editing existing code:
- Don't "improve" adjacent code, comments, or formatting.
- Don't refactor things that aren't broken.
- Match existing style, even if you'd do it differently.
- If you notice unrelated dead code, mention it - don't delete it.

When your changes create orphans:
- Remove imports/variables/functions that YOUR changes made unused.
- Don't remove pre-existing dead code unless asked.

The test: Every changed line should trace directly to the user's request.

## 4. Goal-Driven Execution

**Define success criteria. Loop until verified.**

Transform tasks into verifiable goals:
- "Add validation" → "Write tests for invalid inputs, then make them pass"
- "Fix the bug" → "Write a test that reproduces it, then make it pass"
- "Refactor X" → "Ensure tests pass before and after"

For multi-step tasks, state a brief plan:
```
1. [Step] → verify: [check]
2. [Step] → verify: [check]
3. [Step] → verify: [check]
```

Strong success criteria let you loop independently. Weak criteria ("make it work") require constant clarification.

## 6. Windows Subsystem for Linux (WSL)

- On a Windows host with WSL enabled, stay off the WSL side unless the user explicitly asks. On the WSL side, likewise stay off the Windows host.

## 7. Git & GitHub

Run commands from the target repository so Git applies the `includeIf "gitdir:..."` rules in `~/.gitconfig` for that path. Resolve the identity again whenever you switch repositories.

1. **Git identity:** Read `git config --get user.name` and `git config --get user.email`, and use these values for commits. Leave the repository and global Git configuration unchanged.
2. **Git HTTPS:** Use HTTPS remotes. The Git credential helper reads the current repository's `user.name` and obtains the matching `gh auth` token for fetch, pull, and push in both interactive and non-interactive shells.
3. **GitHub CLI:** In an interactive shell, use the `gh` wrapper, which selects the account matching `user.name`. In a non-interactive process, clear inherited `GH_TOKEN` and `GITHUB_TOKEN`, then inject the token returned by `gh auth token --hostname github.com --user <login>` for that invocation only. Never print, log, persist, or switch the global account.
4. **Verification:** Before any GitHub write, confirm `gh api user --jq .login` matches `user.name`. After `gh pr create`, check `gh pr view <number> --json author --jq .author.login` against the same login.
If the identity, token, or verification check is missing or fails, stop and never fall back to another account.

---

**These guidelines are working if:** fewer unnecessary changes in diffs, fewer rewrites due to overcomplication, and clarifying questions come before implementation rather than after mistakes.
<!-- .dotfiles/AGENTS.md -->
