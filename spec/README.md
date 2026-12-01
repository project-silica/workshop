# Silica Specifications

Current architectural law, open design spaces, and verification contracts. History and measurements live in commit messages and `os/bench/*.tsv`.

- [INVARIANTS.md](INVARIANTS.md) — Non-negotiable security invariants, hard size/bloat ceilings, deleted legacy, ABI contract, repo DAG, crate allowlist
- [DESIGN_SPACE.md](DESIGN_SPACE.md) — Open implementation spaces, decided defaults, and benchmark-driven selection rules
- [IDL.md](IDL.md) — Interface language grammar, wire format, evolution rules, transport contract, and generated Rust
- [VERIFICATION.md](VERIFICATION.md) — Testing tiers, oracles, benchmark/size gates, fuzz floors, CI, and release policy
- [MILESTONES.md](MILESTONES.md) — M0–M9 exit gates and device arrival schedule
- [OPEN_WORK.toml](OPEN_WORK.toml) — Machine-readable active work backlog
- [UNSAFE_MODULES.md](UNSAFE_MODULES.md) — Machine-parsed `unsafe` allowlist

Use kernel (`silica_abi`: `Cap`, `Rights`, `ObjectType`) and IDL names verbatim; do not invent synonyms.
