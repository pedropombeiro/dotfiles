#!/usr/bin/env zsh

emulate -LR zsh
setopt err_return pipefail

script=${0:A:h:h:h:h:h}/.shellrc/zshrc.d/functions/scripts/bundle-preflight
source "${0:A:h}/lib/test-helpers.zsh"
trap test_cleanup EXIT
test_sandbox
unset LEFTHOOK

git init -q
touch Gemfile.lock
print -r -- 'run: bundle exec rubocop' > lefthook.yml

test_stub mise <<'STUB'
#!/usr/bin/env bash
case "$*" in
  'exec -- bundle check')
    if [[ -n $BUNDLE_ERROR ]]; then
      printf '%s\n' "$BUNDLE_ERROR" >&2
      exit 1
    fi
    echo 'The Gemfile dependencies are satisfied'
    ;;
  'exec -- ruby --version') echo "ruby $TEST_RUBY_VERSION" ;;
  *) exit 2 ;;
esac
STUB

export TEST_RUBY_VERSION=2.6.10
export BUNDLE_ERROR=$'Could not find bundler 4.0.19\nTo update the lockfile, run bundle update --bundler'
test_expect_status 'mise config disabled' 1 env MISE_NO_CONFIG=true "$script"
test_assert_equal 'disabled mise config diagnostic' \
  $'bundle-preflight: bundle check failed (resolved ruby 2.6.10).\nMISE_NO_CONFIG disables project runtime selection. Unset it and retry the push.\nCould not find bundler 4.0.19' \
  "$(cat "$TEST_SANDBOX/output")"

export TEST_RUBY_VERSION=3.4.13
export BUNDLE_ERROR=$'The following gems are missing\n * first (1.0)\n * second (2.0)\n * third (3.0)'
test_expect_status 'missing gems with config enabled' 1 env MISE_NO_CONFIG=false "$script"
output=$(cat "$TEST_SANDBOX/output")
[[ $output == *'resolved ruby 3.4.13'* && $output == *'mise exec -- bundle install'* &&
  $output == *' * second (2.0)' && $output != *' * third (3.0)' ]] || test_fail "$output"

export BUNDLE_ERROR='Your Ruby version is 3.4.13, but your Gemfile specified 3.3.0'
test_expect_status 'Bundler Ruby mismatch' 1 "$script"
output=$(cat "$TEST_SANDBOX/output")
[[ $output == *"Select the project's Ruby version"* && $output != *'bundle install'* ]] || test_fail "$output"

export BUNDLE_ERROR='Bundler cannot use the lockfile in frozen mode'
test_expect_status 'unknown Bundler failure' 1 "$script"
output=$(cat "$TEST_SANDBOX/output")
[[ $output == *"$BUNDLE_ERROR"* && $output != *'bundle install'* ]] || test_fail "$output"

test_expect_status 'explicit hook bypass' 0 "$script" --no-verify
test_assert_equal 'hook bypass output' '' "$(cat "$TEST_SANDBOX/output")"

unset BUNDLE_ERROR
test_expect_status 'satisfied bundle' 0 "$script"
test_assert_equal 'success output' '' "$(cat "$TEST_SANDBOX/output")"

print -r -- 'PASS: bundle preflight diagnostics'
