---
name: agent-docs-continuous-learning
description: >
  Capture user corrections and repeated learnings in the right long-term home.
  Use this when the user corrects how tools, workflows, or environments should
  be used, or when repeated friction suggests a doc or skill is missing.

  TRIGGER THIS SKILL WHEN:
  - The user corrects how a tool, command, or workflow should be used
  - The user explains a repo- or environment-specific rule the agent missed
  - A repeated failure pattern suggests docs are missing or a skill should exist
  - You notice the same lesson being rediscovered across sessions or tasks

  SYMPTOMS THAT TRIGGER THIS SKILL:
  - A correction would be easy to forget in a future session
  - The same caveat appears in multiple docs or repeated follow-up fixes
  - You are unsure whether a learning belongs in global config, repo docs, or a skill
metadata:
  version: "1.0.0"
  audience: developers
  workflow: documentation
---

# Agent Docs Continuous Learning

**Core principle:** When the user teaches you something durable, do not leave it as
conversation-only knowledge. Propose the smallest durable home that will prevent
the same mistake from recurring.

## Goal

Turn corrections and repeated friction into one of these outcomes:

1. Update an existing doc
2. Update an existing skill
3. Create a new doc
4. Create a new skill
5. Decide that no persistence is needed because the learning is too narrow or temporary

## Decision Framework

### 1. First classify the learning

Ask yourself what kind of knowledge this is:

- **One-off fact** - a specific value, path, identifier, or current state
- **Stable rule** - a durable convention or invariant
- **Workflow** - a repeated sequence of decisions or checks
- **Cross-cutting tool behavior** - applies across many repos or sessions
- **Repo-local operational knowledge** - specific to one codebase or environment

### 2. Choose the right scope

Use these rules:

- **Global config/skill** when the learning applies across repos, tools, or sessions
- **Repo doc/skill** when the learning is specific to a repository, infrastructure, or local conventions
- **Existing doc** when the learning is mostly factual reference material
- **Existing skill** when the learning changes how the agent should execute a recurring workflow

### 3. Prefer the smallest durable home

- Single factual rule -> doc
- Multi-step repeated workflow -> skill
- Cross-repo tool usage rule -> global docs or global skill
- Repo-specific compose, deployment, or operations rule -> repo docs or repo skill

## Heuristics

### Use a doc when

- The learning is reference material
- The agent needs to know a fact before acting, but there is no meaningful workflow to encode
- The information is best browsed by humans and agents together

### Use a skill when

- The same task keeps requiring the same checklist or decision tree
- The learning changes what should happen first, next, and last
- Missing the learning leads to repeated implementation or investigation mistakes

### Use global scope when

- The learning is about agent behavior, tool usage, shell behavior, temp-file policy, or documentation discipline
- The same rule should apply regardless of which repo is open

### Use repo-local scope when

- The learning depends on local infrastructure, services, naming, file layout, deployment constraints, or internal conventions
- Another repo would likely need a different answer

## Workflow

### Step 1: Detect the correction or repeated lesson

Common triggers:

- The user says a previous approach was wrong
- The user clarifies where a rule belongs
- A task uncovers a recurring gotcha already seen elsewhere
- Commit history or docs show the same lesson being added after the fact multiple times

### Step 2: Identify the best target

Check, in order:

1. Does an existing doc already cover this topic?
2. Does an existing skill already own this workflow?
3. Is the issue cross-repo or repo-specific?
4. Is the learning a reference fact or a repeatable workflow?

### Step 3: Propose the update explicitly

When reporting back, name:

- the lesson
- the recommended destination
- why that destination is better than the alternatives

Good example:

```text
This is a global agent-behavior rule, so it should live in
~/.config/opencode/skills/agent-docs-continuous-learning rather than a
repo-local skill. The repo can still keep concrete local examples.
```

### Step 4: Preserve the abstraction boundary

Keep global and local content separate:

- Put the **principle** in the global location
- Put the **local implementation detail or example** in the repo location

Example:

- Global: "Always capture durable user corrections in docs or skills"
- Local: "On this NAS, temporary scripts should use $TMPDIR rather than assuming /tmp"

### Step 5: Keep it lean

Do not write transcripts of conversations into docs or skills.
Capture only:

- the rule
- when it applies
- what to do differently next time

## Anti-Patterns

| Anti-pattern | Better approach |
| --- | --- |
| Leaving a durable correction only in chat | Update docs or skills |
| Creating a new skill for a single factual note | Add the fact to docs |
| Putting repo-local knowledge in a global skill | Keep it in repo docs/skills |
| Putting cross-repo tool behavior into one repo | Move it to global config/skills |
| Recording the whole conversation | Capture the principle only |

## Output Pattern

When this skill is triggered, end with a short recommendation of the form:

```text
Recommended home: <path or skill>
Why: <global vs local, doc vs skill rationale>
What to capture: <principle or workflow>
```

If you make the update yourself, say what changed and keep the explanation brief.
