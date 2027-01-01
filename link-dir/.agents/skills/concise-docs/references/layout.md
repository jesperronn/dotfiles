# Example project layout

A team that builds, tests and deploys a web application may need different
guides for each task. Link to them from the README using the reader's goal.

```text
README.md                 Overview, quick start, navigation
docs/
  frontend.md             UI architecture and conventions
  backend.md              Services and data access
  testing.md              Test strategy and execution
  deployment.md           Deployment and operations
  architecture.md         Cross-cutting decisions and rationale
```

For example, keep the shared test procedure in the testing guide. Link
to it from the frontend and backend guides where contributors need it.
Keep UI-specific setup with the frontend workflow.

A small project may need only a README. Keep steps together when readers
usually follow them in sequence. Split a section when it serves a distinct
task or audience and interrupts the main path. File length alone is a poor
reason to split. Skip unused categories and follow existing project names.
