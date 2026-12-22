# frozen_string_literal: true

require "fileutils"
require "json"
require "minitest/autorun"
require "open3"
require "tmpdir"

class GitPruneTest < Minitest::Test
  FUNCTIONS = File.expand_path("../..", __dir__)

  def setup
    @root = File.realpath(Dir.mktmpdir("git-prune-"))
    @repo = File.join(@root, "gitlab")
    @env = {
      "GDK_ROOT" => @root, "GIT_CONFIG_GLOBAL" => File::NULL, "GIT_CONFIG_NOSYSTEM" => "1",
      "GIT_AUTHOR_NAME" => "Test", "GIT_AUTHOR_EMAIL" => "test@example.com",
      "GIT_COMMITTER_NAME" => "Test", "GIT_COMMITTER_EMAIL" => "test@example.com",
      "OPEN_PATH" => @repo, "MR_JSON" => "[]"
    }
    Dir.mkdir(@repo)
    git("init", "-q", "-b", "main")
    git("commit", "--allow-empty", "-qm", "Base")
    git("remote", "add", "origin", "https://gitlab.com/gitlab-org/gitlab.git")
    git("update-ref", "refs/remotes/origin/main", "HEAD")
    @base = git("rev-parse", "HEAD")
  end

  def teardown
    FileUtils.remove_entry(@root) if @root && File.directory?(@root)
  end

  def test_previews_and_removes_landed_detached_worktree
    path = worktree("gitlab-landed with spaces")
    assert_includes prune("-n"), "on origin default branch (detached worktree)"
    assert_path_exists path
    assert_includes prune, "on origin default branch (detached worktree)"
    refute_path_exists path
  end

  def test_removes_landed_detached_sesh_worktrees
    issue_path = worktree("644721")
    mr_path = worktree("mr-12345")
    output = prune
    assert_includes output, "#{issue_path}: on origin default branch (detached worktree)"
    assert_includes output, "#{mr_path}: on origin default branch (detached worktree)"
    refute_path_exists issue_path
    refute_path_exists mr_path
  end

  def test_preserves_dirty_locked_current_busy_and_out_of_scope_worktrees
    dirty = worktree("gitlab-dirty")
    File.write(File.join(dirty, "untracked"), "keep")
    locked = worktree("gitlab-locked")
    git("worktree", "lock", locked)
    in_progress = worktree("gitlab-merging")
    git_dir = run_command("git", "rev-parse", "--absolute-git-dir", cwd: in_progress)
    File.write(File.join(git_dir, "MERGE_HEAD"), "#{@base}\n")
    current = worktree("gitlab-current")
    busy = worktree("gitlab-busy")
    outside = worktree("unrelated")
    @env["OPEN_PATH"] = File.join(busy, "subdir")
    output = prune("--force", cwd: current)
    assert_includes output, "#{dirty}: dirty worktree"
    assert_includes output, "#{locked}: current or locked worktree"
    assert_includes output, "#{in_progress}: Git operation in progress"
    assert_includes output, "#{current}: current or locked worktree"
    assert_includes output, "#{busy}: worktree in use"
    [dirty, locked, in_progress, current, busy, outside].each { |path| assert_path_exists path }
  end

  def test_requires_exact_mr_tip_and_reachable_landing_commit
    tree = git("rev-parse", "HEAD^{tree}")
    tip = git("commit-tree", tree, "-p", @base, "-m", "Source tip")
    path = worktree("gitlab-squashed", tip)
    mr = {state: "merged", target_branch: "main", sha: tip, squash_commit_sha: @base}
    [mr.merge(sha: @base), mr.merge(squash_commit_sha: tip), mr.merge(state: "opened")].each do |unverified|
      @env["MR_JSON"] = [unverified].to_json
      assert_includes prune, "could not verify detached HEAD landed"
      assert_path_exists path
    end
    @env["MR_JSON"] = [mr].to_json
    assert_includes prune, "matches merged MR tip"
    refute_path_exists path
  end

  def test_preserves_worktree_when_process_check_fails
    path = worktree("gitlab-landed")
    @env.delete("OPEN_PATH")
    assert_includes prune, "cannot inspect open files"
    assert_path_exists path
  end

  def test_prunes_only_published_ancestor_revisions_of_merged_mr
    tree = git("rev-parse", "HEAD^{tree}")
    revision = git("commit-tree", tree, "-p", @base, "-m", "Earlier source tip")
    tip = git("commit-tree", tree, "-p", revision, "-m", "Final source tip")
    rewritten = git("commit-tree", tree, "-p", @base, "-m", "Rewritten source tip")
    path = worktree("gitlab-older-revision", revision)
    mr = {iid: 42, state: "merged", target_branch: "main", sha: tip, squash_commit_sha: @base, merge_commit_sha: tip}

    @env["MR_JSON"] = [mr].to_json
    assert_includes prune, "could not verify detached HEAD landed"
    assert_path_exists path

    @env["MR_VERSIONS_JSON"] = [{head_commit_sha: revision}].to_json
    @env["MR_JSON"] = [mr.merge(sha: rewritten)].to_json
    assert_includes prune, "could not verify detached HEAD landed"
    assert_path_exists path

    @env["MR_JSON"] = [mr].to_json
    assert_includes prune, "matches published revision of merged MR"
    refute_path_exists path
  end

  def test_handles_glab_api_error_json_without_jq_errors
    tree = git("rev-parse", "HEAD^{tree}")
    tip = git("commit-tree", tree, "-p", @base, "-m", "Unpushed tip")
    path = worktree("gitlab-unpushed", tip)
    @env["MR_JSON"] = '{"message":"404 Commit Not Found"}'

    ["1", "0"].each do |exit_code|
      @env["MR_STATUS"] = exit_code
      output, error = prune_with_stderr
      assert_empty error
      assert_includes output, "could not verify detached HEAD landed"
      assert_path_exists path
    end
  end

  def test_still_prunes_merged_local_branch_and_its_worktree
    path = File.join(@root, "gitlab-branched")
    git("worktree", "add", "-q", "-b", "landed", path, @base)
    assert_includes prune, "landed: merged-local"
    refute_path_exists path
    assert_empty git("branch", "--list", "landed")
  end

  private

  def worktree(name, ref = @base)
    path = File.join(@root, name)
    git("worktree", "add", "-q", "--detach", path, ref)
    path
  end

  def git(*args)
    run_command("git", *args, cwd: @repo)
  end

  def prune(*args, cwd: @repo)
    output, _error = prune_with_stderr(*args, cwd: cwd)
    output
  end

  def prune_with_stderr(*args, cwd: @repo)
    run_command_with_stderr("zsh", "-f", "-c", <<~'ZSH', "git-prune-test", FUNCTIONS, *args, cwd: cwd)
      fpath=($1 $fpath)
      shift
      autoload -Uz git_prune
      git_main_branch() { print main }
      git() {
        if [[ $1 == fetch ]]; then return 0; fi
        command git "$@"
      }
      glab() {
        case $argv[-1] in
          */versions)
            printf '%s' "${MR_VERSIONS_JSON:-[]}"
            return "${MR_VERSIONS_STATUS:-0}"
            ;;
          *)
            printf '%s' "$MR_JSON"
            return "${MR_STATUS:-0}"
            ;;
        esac
      }
      lsof() {
        [[ -n $OPEN_PATH ]] || return 1
        printf 'p1\0\nfcwd\0n%s\0\n' "$OPEN_PATH"
      }
      git_prune "$@"
    ZSH
  end

  def run_command(*args, cwd:)
    output, _error = run_command_with_stderr(*args, cwd: cwd)
    output
  end

  def run_command_with_stderr(*args, cwd:)
    output, error, status = Open3.capture3(@env, *args, chdir: cwd)
    assert status.success?, "#{args.first} failed (#{status.exitstatus}): #{output}\n#{error}"
    [output.strip, error.strip]
  end
end
