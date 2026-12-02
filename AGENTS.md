# AI Craftsman Superpowers - Project Instructions

The project instructions live in one file: [CLAUDE.md](CLAUDE.md). Read it
before changing anything in this repository. It holds the development rules,
the testing commands, the version checklist and the release order, and it
applies to every agent working here, Codex included.

This file stays a pointer on purpose. It used to be a Codex-flavoured copy of
CLAUDE.md, and the copy drifted: it still named version 4.10.3 and missed the
hook-position, factory and end-of-turn rules when 4.23.0 shipped
(`tests/core/test-doc-claims.sh` keeps it a pointer).
