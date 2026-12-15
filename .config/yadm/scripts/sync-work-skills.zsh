#!/usr/bin/env zsh

set -eu

source "${0:A:h}/lib/yadm-git.sh"
class=$(yadm_local_config local.class || true)
work_dir="${HOME}/.agents/skills.work"
source "${0:A:h}/lib/work-skills.zsh"

mkdir -p "${work_dir}"

sync_work_skills() {
  local name base source target
  for name in "${work_skills[@]}"; do
    target="${work_dir}/${name}"
    for base in "${HOME}/.agents/skills" "${HOME}/.claude/skills" "${HOME}/.config/opencode/skills"; do
      source="${base}/${name}"
      [[ -e "${source}" || -L "${source}" ]] || continue
      if [[ -L "${source}" ]]; then
        if [[ ! -e "${target}" && ! -L "${target}" ]]; then
          ln -s "${source:A}" "${target}"
        fi
        command rm -f -- "${source}"
      elif [[ ! -e "${target}" && ! -L "${target}" ]]; then
        mv "${source}" "${target}"
      elif [[ -d "${target}" && ! -L "${target}" ]] &&
        jq -e --arg n "${name}" '.skills | has($n)' "${HOME}/.agents/.skill-lock.json" >/dev/null 2>&1; then
        # npx skills reinstalls managed snapshots into the shared directory.
        rsync -a --delete "${source}/" "${target}/"
        rm -r "${source}"
      else
        print -u2 "Conflicting skill directories: ${source} and ${target}"
        return 1
      fi
    done
  done
}

sync_work_skills

gitlab_skills_dir="${HOME}/Developer/gitlab.com/gitlab-org/ai/skills/skills"
link_skill() {
  local source=$1 target=$2
  if [[ -r "${source}/SKILL.md" && ! -e "${target}" && ! -L "${target}" ]]; then
    mkdir -p "${target:h}"
    ln -s "${source}" "${target}"
  fi
}

link_skill "${gitlab_skills_dir}/video-transcribe" "${HOME}/.agents/skills/video-transcribe"

# Remove legacy Work-only mr-guided-review symlinks now superseded by global guided-review.
legacy_guided_review="${work_dir}/mr-guided-review"
if [[ -L "${legacy_guided_review}" ]]; then
  legacy_target=$(readlink "${legacy_guided_review}")
  if [[ "${legacy_target}" == "${HOME}/.agents/skills.local/mr-guided-review" ||
    "${legacy_target}" == "${gitlab_skills_dir}/mr-guided-review" ||
    "${legacy_guided_review:A}" == "${gitlab_skills_dir}/mr-guided-review" ]]; then
    command rm -f -- "${legacy_guided_review}"
  fi
fi

if [[ "${class}" == Work ]]; then
  typeset -A sources=(
    caproni "${HOME}/.config/dotfiles/gitlab/.opencode/skills/caproni"
    devex-clickhouse "${HOME}/Developer/gitlab.com/gitlab-org/quality/analytics/team/.skills/clickhouse"
    fpf-report "${HOME}/Developer/gitlab.com/gitlab-org/ci-cd/fix-pipeline-flow-report/skill"
    orbit "${HOME}/Developer/gitlab.com/gitlab-org/orbit/knowledge-graph/skills/orbit"
    orbit-cli "${HOME}/Developer/gitlab.com/gitlab-org/orbit/knowledge-graph/skills/orbit-cli"
  )
  for name in gitlab-babysit-mr gitlab-ff-rollout-monitoring gitlab-pipeline-watch glab-glql; do
    sources[${name}]="${gitlab_skills_dir}/${name}"
  done
  for name source in "${(@kv)sources}"; do
    link_skill "${source}" "${work_dir}/${name}"
  done
fi

if [[ "${1:-}" == --update && -f "${HOME}/.agents/.skill-lock.json" ]] && (( $+commands[npx] )); then
  typeset -a skills_to_update=()
  skill_names=$(jq -r '.skills | keys[]' "${HOME}/.agents/.skill-lock.json")
  for name in ${(f)skill_names}; do
    if [[ "${class}" == Work || ${work_skills[(Ie)${name}]} == 0 ]]; then
      skills_to_update+=("${name}")
    fi
  done
  result=0
  if (( ${#skills_to_update} )); then
    # The updater treats skills outside its discovery paths as missing and
    # reinstalls them even when their hashes match. Expose work snapshots only
    # for the update, then remove links or move updated snapshots back on exit.
    trap 'sync_work_skills' EXIT
    for name in "${skills_to_update[@]}"; do
      target="${work_dir}/${name}"
      source="${HOME}/.agents/skills/${name}"
      if [[ ${work_skills[(Ie)${name}]} != 0 && -d "${target}" && ! -e "${source}" && ! -L "${source}" ]]; then
        mkdir -p "${source:h}"
        ln -s "${target}" "${source}"
      fi
    done
    npx --yes skills update --global --yes "${skills_to_update[@]}" || result=$?
  fi
  exit "${result}"
fi
