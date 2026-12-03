
#
# `renovate` is used to run renovate on all or a specific repo
#

local repo=$1
local -a docker_args=(-e LOG_LEVEL=info)
if [[ -n $repo ]]; then
  docker_args+=(-e "RENOVATE_REPOSITORIES=pedropombeiro/$repo" -e RENOVATE_AUTODISCOVER=false)
fi

# Hold the same in-container lock as scripts/cron.d/run-renovate.sh. Concurrent Renovate
# processes share /tmp/renovate/repos/<platform>/<repo>, so an unlocked manual run races
# the scheduled one: git fails with `index.lock ... File exists`, then `spawn git ENOENT`
# once the scheduled run deletes the shared clone. Exit 75 means the scheduled run is
# still active; cron starts one at :35 every 4 hours and holds the lock up to 60 minutes.
docker exec "${docker_args[@]}" renovate flock --nonblock --conflict-exit-code 75 \
  /tmp/renovate-run.lock renovate
case $? in
  75) print "Skipped: a Renovate run is already in flight (cron starts one at :35 every 4 hours); retry after it finishes." ;;
esac
