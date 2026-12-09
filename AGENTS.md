- One task at a time; never commit unless asked.
- Do not modify the host system.
- Use Conventional Commits, sized reasonably.
- Keep docs minimal, simple, ASCII, and complete.
- Tests must be E2E against the built binary (no small unit tests).
- Use `scripts/` for build/test/dev commands (add reusable ones there instead of guessing).
- Store all agent-generated files (plans, reports, walkthroughs) in `.agent/` (gitignored).
- Append all sessions (decisions, learnings, changes) to `docs/sessions.log` in UTC ISO 8601:
  ```
  YYYY-MM-DDTHH:MM:SSZ
  Title

  Body
  ```
