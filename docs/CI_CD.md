# CI — Studentpe release pipeline (added, runner execution UNVERIFIED)

Stages: checkout → dependency check → analyze → tests (incl. agent eval,
adversarial, safety) → migration contiguity check → edge type check →
build → staging deploy (manual) → smoke → release approval (manual).

Production deploys require explicit approval; no auto-deploy from branches.
