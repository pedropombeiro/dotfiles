---
name: repo-docs-first-navigation
description: >
  Read local repo guidance before exploring or implementing. Use this when a
  repository likely already documents its conventions, workflows, or operational
  constraints and you want to avoid rediscovering them from scratch.

  TRIGGER THIS SKILL WHEN:
  - You start work in an unfamiliar repository
  - The task depends on local conventions, workflows, or infrastructure
  - A repo contains AGENTS.md, CLAUDE.md, or task-specific docs directories
  - You are about to search broadly for patterns that may already be documented

  SYMPTOMS THAT TRIGGER THIS SKILL:
  - Agent starts exploring code structure before reading local guidance
  - Agent re-derives conventions that are probably already written down
  - The repository has multiple docs entrypoints and it is unclear which to read first
  - Repeated fixes keep adding rules to docs after implementation mistakes
metadata:
  version: "1.0.0"
  audience: developers
  workflow: navigation
---

# Repo Docs First Navigation

**Core principle:** Before exploring code or inventing workflows, check whether
the repository already explains how work should be done.

## Goal

Minimize repeated rediscovery by reading the smallest set of local docs that answer:

1. What kind of repo is this?
2. Which conventions matter for this task?
3. Which docs or skills should guide the work?
4. What should not be done in this repo or environment?

## When to use

Use this skill when:

- entering a repo you have not worked in recently
- the task is operational, architectural, or convention-heavy
- local docs likely contain setup, workflow, deployment, or style rules
- a repo has `AGENTS.md`, `CLAUDE.md`, `.agents/docs/`, `.opencode/skills/`, or similar guidance

## Workflow

### Step 1: Find the local entrypoints

Check for these first:

- `AGENTS.md`
- `CLAUDE.md`
- repo-local docs directories such as `.agents/docs/`
- repo-local skills such as `.opencode/skills/`

If multiple entrypoints exist, start with the one that explains how to navigate the rest.

### Step 2: Classify the task

Decide which kind of work you are doing:

- code change
- infrastructure/config change
- operations/troubleshooting
- documentation change
- repo discovery / how-things-work question

### Step 3: Read only the docs that matter

Do not read every doc blindly. Use the task type to choose the minimal useful set.

Typical mapping:

- infrastructure/config -> compose, deployment, networking docs
- operations/troubleshooting -> deployment, commands, service-specific docs
- code conventions -> style, testing, local development docs
- repo discovery -> top-level repo guidance plus any task-index docs

### Step 4: Prefer local docs before broad exploration

Before doing open-ended code search, ask:

- Does a local doc already explain this workflow?
- Does a local skill already encode this task?
- Does the entrypoint doc explicitly tell me which guide to read next?

If yes, follow that guidance first.

### Step 5: Explore only the remaining unknowns

After reading the relevant docs, explore code or upstream references only for what is still unanswered.

## Decision Rules

- If the task is repo-specific, local docs outrank general prior knowledge
- If a local skill matches the task, load it instead of re-deriving the workflow
- If docs answer the convention question, use the docs; do not search the codebase to rediscover the same rule
- If docs are missing or contradictory, note the gap and continue with the best available evidence

## Common Entry Patterns

### Repos with task-index docs

Some repos use `CLAUDE.md` or `AGENTS.md` as an index into more specific guides.
In those repos:

1. Read the entrypoint file first
2. Follow its "read this when" or task-specific pointers
3. Only then inspect code or configuration files

### Repos with local skills

If `.opencode/skills/` exists, check whether a task-specific skill already covers
the work. Skills usually encode more actionable workflow than docs alone.

## Anti-Patterns

| Anti-pattern | Better approach |
| --- | --- |
| Starting with broad code search in an unfamiliar repo | Read the repo entrypoint docs first |
| Reconstructing local workflow from examples only | Check whether docs or skills already define it |
| Reading every doc in the repo | Read only the docs relevant to the task |
| Ignoring local skills that match the task | Load the skill and follow its workflow |

## Output Pattern

When using this skill, summarize the docs-first path briefly:

```text
Docs read first: <paths>
Why these docs: <task mapping>
Still unknown: <what must be explored in code or upstream docs>
```

Keep the repo-specific mapping concise and move to implementation once the right docs have been read.
