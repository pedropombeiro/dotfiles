# frozen_string_literal: true

require "minitest/autorun"
require "tmpdir"
require "rbconfig"
require_relative "../gitlab-helpers"

class GpsupTest < Minitest::Test
  BRANCH = "feature/topic"
  SOURCE = "me/fork"
  TARGET = "team/upstream"
  URL = "https://gitlab.com/#{TARGET}/-/merge_requests/9"

  PROJECTS = {
    "data" => {
      "source" => {"id" => "gid://gitlab/Project/1", "defaultMergeRequestTarget" => {"id" => "gid://gitlab/Project/2"}},
      "target" => {"id" => "gid://gitlab/Project/3"},
      "currentUser" => {"id" => "gid://gitlab/User/4"},
      "users" => {"nodes" => [{"id" => "gid://gitlab/User/5"}]}
    }
  }.freeze

  OPEN_MR = {
    "iid" => 9, "source_project_id" => 1, "target_project_id" => 2, "source_branch" => BRANCH,
    "target_branch" => "main", "state" => "opened", "web_url" => URL
  }.freeze

  DIRECT_MR = {
    "webUrl" => URL, "state" => "opened", "sourceBranch" => BRANCH, "targetBranch" => "main",
    "sourceProject" => {"fullPath" => SOURCE}, "milestone" => {"title" => "19.7"},
    "labels" => {"nodes" => [{"title" => "custom"}, {"title" => "type::maintenance"}], "pageInfo" => {"hasNextPage" => false}}
  }.freeze

  def setup
    @list = ""
    @created = OPEN_MR.to_json
    @writes = []
    @lookups = []
  end

  def test_already_pushed_fork_creates_mr_in_default_target
    wrong_fork = OPEN_MR.merge("source_project_id" => 99)
    wrong_target = OPEN_MR.merge("target_branch" => "stable")
    @list = [wrong_fork.to_json, wrong_target.to_json].join("\n")
    assert_output("#{URL}\n") { verify }

    assert_equal "projects/2/merge_requests", @lookups.first.first
    assert_includes @lookups.first, "source_project_id=1"
    assert_equal [["projects/1/merge_requests", {
      source_branch: BRANCH, target_branch: "main", target_project_id: 2, title: "Draft: My title",
      description: "line 1\nline 2", labels: ["type::maintenance", "custom"], milestone: "19.7",
      assignee_ids: [4, 5, 42], squash: true, remove_source_branch: true
    }]], @writes
  end

  def test_uses_push_url_instead_of_fetch_url_and_rejects_multiple_destinations
    Dir.mktmpdir do |dir|
      Dir.chdir(dir) do
        assert system("git", "init", "--quiet")
        assert system("git", "remote", "add", "origin", "https://gitlab.com/team/upstream.git")
        assert system("git", "remote", "set-url", "--push", "origin", "git@gitlab.com:me/fork.git")
        assert_equal SOURCE, gpsup_source_path("origin")

        assert system("git", "remote", "set-url", "--add", "--push", "origin", "https://gitlab.com/other/fork.git")
        assert_nil gpsup_source_path("origin")
      end
    end
  end

  def test_explicit_target_overrides_gitlab_default
    @created = OPEN_MR.merge("target_project_id" => 3, "target_branch" => "stable").to_json
    assert_output("#{URL}\n") { verify("merge_request.target_project=#{TARGET}", "mr.target=stable") }
    assert_equal "projects/3/merge_requests", @lookups.first.first
    assert_equal({source: SOURCE, target: TARGET, useDefault: false, usernames: ["someone"]}, @variables)
    assert_equal 3, @writes.first.last.fetch(:target_project_id)
  end

  def test_reuses_existing_mr_after_either_kind_of_push
    @list = OPEN_MR.to_json
    [true, false].each do |up_to_date|
      assert_output("#{URL}\n") { verify(up_to_date: up_to_date) }
    end
    assert_empty @writes
  end

  def test_updated_branch_without_mr_fails_without_api_write
    assert_output("", /did not report a matching open merge request/) do
      assert_raises(SystemExit) { verify(up_to_date: false) }
    end
    assert_empty @writes
  end

  def test_project_lookup_failure_reports_successful_push_and_read_only_recovery
    @project_lookup_failed = true
    _, error = capture_io do
      assert_equal 1, assert_raises(SystemExit) { verify(up_to_date: false) }.status
    end
    assert_includes error, "Push succeeded"
    assert_includes error, "Merge request creation is unverified"
    assert_includes error, "check for an existing merge request from #{SOURCE} before pushing again"
    assert_includes error, "--method GET"
    assert_includes error, "source_branch\\=#{BRANCH}"
    assert_empty @lookups
    assert_empty @writes
  end

  def test_push_captures_remote_url_and_preserves_stderr
    remote_output = "remote: View merge request for #{BRANCH}:\nremote:   #{URL}        \n"
    assert_output("", remote_output) do
      output, status, url = gpsup_push([RbConfig.ruby, "-e", "warn ARGV[0].chomp; puts 'Done'", remote_output], BRANCH)
      assert_equal "Done\n", output
      assert status.success?
      assert_equal URL, url
    end
  end

  def test_remote_url_requires_unambiguous_gitlab_mr_banner_for_this_branch
    banner = "remote: View merge request for #{BRANCH}:\n"
    assert_nil gpsup_remote_mr_url("remote: #{URL}\n", BRANCH)
    assert_nil gpsup_remote_mr_url("#{banner}remote: #{URL}\n", "another/branch")
    assert_nil gpsup_remote_mr_url("#{banner}remote: #{URL.sub("gitlab.com", "gitlab.com.example.com")}\n", BRANCH)
    assert_nil gpsup_remote_mr_url("#{banner}remote: #{URL}\n#{banner}remote: #{URL.succ}\n", BRANCH)
  end

  def test_remote_url_retries_direct_read_after_authorization_failure
    @direct_responses = [nil, direct_response]
    assert_output("#{URL}\n", "") { verify(up_to_date: false, remote_url: URL) }
    assert_equal [{target: TARGET, iid: "9"}] * 2, @direct_lookups
    assert_nil @variables
    assert_empty @lookups
    assert_empty @writes
  end

  def test_unverified_remote_url_never_creates_an_mr_even_on_up_to_date_push
    @direct_responses = ["[]", direct_response(DIRECT_MR.merge("sourceProject" => {"fullPath" => "other/fork"}))]
    assert_output("", /Push succeeded.*#{Regexp.escape(URL)}.*unverified/o) do
      assert_equal 1, assert_raises(SystemExit) { verify(remote_url: URL) }.status
    end
    assert_equal 2, @direct_lookups.size
    assert_empty @lookups
    assert_empty @writes
  end

  def test_verified_mr_reports_requested_metadata_that_gitlab_did_not_apply
    @direct_responses = [direct_response(DIRECT_MR.merge("milestone" => nil, "labels" => {
      "nodes" => [{"title" => "custom"}], "pageInfo" => {"hasNextPage" => false}
    }))]
    assert_output("#{URL}\n", "gpsup: requested milestone not applied: 19.7\ngpsup: requested labels not applied: type::maintenance\n") do
      verify(up_to_date: false, remote_url: URL)
    end
    assert_empty @writes
  end

  def test_unavailable_defaults_are_distinct_from_an_empty_successful_lookup
    assert_nil gpsup_mr_defaults(SOURCE, "64")
    @defaults = {"data" => {"project" => {"milestones" => {"nodes" => []}, "issue" => nil}}}.to_json
    assert_equal [nil, []], gpsup_mr_defaults(SOURCE, nil)
  end

  def test_skip_issue_labels_keeps_the_milestone_and_omits_the_issue_lookup
    @defaults = {"data" => {"project" => {"milestones" => {"nodes" => [{"title" => "19.8"}]}}}}.to_json
    previous = ENV["GPSUP_SKIP_ISSUE_LABELS"]
    ENV["GPSUP_SKIP_ISSUE_LABELS"] = "1"

    assert_equal ["19.8", []], gpsup_mr_defaults(SOURCE, "90")
    assert_equal false, @default_variables.fetch(:hasIssue)
    assert_equal "", @default_variables.fetch(:iid)
  ensure
    ENV["GPSUP_SKIP_ISSUE_LABELS"] = previous
  end

  def test_push_with_failed_defaults_warns_and_verifies_without_pushing_again
    @direct_responses = [direct_response]
    pushes = []
    define_singleton_method(:gpsup_source_path) { |_remote| SOURCE }
    define_singleton_method(:compute_parent_branch) { |_branch| "main" }
    define_singleton_method(:gpsup_push) do |cmd, branch|
      pushes << cmd
      assert_equal BRANCH, branch
      ["Done\n", Struct.new(:success?).new(true), URL]
    end

    Dir.mktmpdir do |dir|
      Dir.chdir(dir) do
        assert system("git", "init", "--quiet")
        assert system("git", "symbolic-ref", "HEAD", "refs/heads/#{BRANCH}")
        assert system("git", "-c", "core.hooksPath=/dev/null", "-c", "user.name=Test", "-c", "user.email=test@example.com",
          "commit", "--allow-empty", "--no-gpg-sign", "--quiet", "-m", "Fixture")
        assert_output(/Done\n#{Regexp.escape(URL)}\n\z/o, /omitted active milestone and labels from issue #64/) do
          gpsup("origin", "64")
        end
      end
    end

    assert_equal 1, pushes.size
    refute pushes.first.any? { |arg| arg.start_with?("merge_request.milestone=") }
    assert_equal [{target: TARGET, iid: "9"}], @direct_lookups
    assert_empty @writes
  end

  def test_failed_or_malformed_lookup_never_falls_back_to_creation
    [nil, "invalid JSON", "{}", "[]"].each do |response|
      @list = response
      assert_output("", /gpsup:/) { assert_raises(SystemExit) { verify } }
    end
    assert_empty @writes
  end

  def test_does_not_silently_discard_unsupported_merge_request_options
    assert_output("", /does not support these push arguments/) do
      assert_raises(SystemExit) { verify("mr.auto_merge") }
    end
    assert_empty @writes
  end

  def test_failed_create_rechecks_for_a_concurrent_creation
    @created = nil
    @after_create = OPEN_MR.to_json
    assert_output("#{URL}\n") { verify }
    assert_equal 1, @writes.size
    assert_equal 2, @lookups.size
  end

  def test_failed_creation_without_a_matching_mr_exits_nonzero
    @created = nil
    assert_output("", /could not confirm merge request creation/) do
      assert_equal 1, assert_raises(SystemExit) { verify }.status
    end
    assert_equal 1, @writes.size
    assert_equal 2, @lookups.size
  end

  private

  def direct_response(mr = DIRECT_MR)
    {"data" => {"project" => {"mergeRequest" => mr}}}.to_json
  end

  def verify(*overrides, up_to_date: true, remote_url: nil)
    flags = ["--force-with-lease", "-o", "mr.draft", "--push-option=mr.assign=someone", "-omr.assign=42"]
    defaults = %w[create squash target=main title=My\ title description=line\ 1\nline\ 2 label=type::maintenance
      label=custom milestone=19.7 remove_source_branch].map { |option| "merge_request.#{option}" }
    extra, safe = gpsup_push_options(flags)
    gpsup_verify_mr(SOURCE, BRANCH, gpsup_mr_attributes(defaults + extra + overrides), up_to_date: up_to_date,
      fallback_safe: safe, remote_url: remote_url)
  end

  def gpsup_api(endpoint, *args, body: nil, bounded: false)
    if bounded
      (@direct_lookups ||= []) << body.fetch(:variables)
      @direct_responses.shift
    elsif body && body[:query]&.include?("query mrDefaults")
      @default_variables = body.fetch(:variables)
      @defaults
    elsif endpoint == "graphql"
      @variables = body.fetch(:variables)
      PROJECTS.to_json unless @project_lookup_failed
    elsif args.include?("POST")
      @writes << [endpoint, body]
      @list = @after_create if @after_create
      @created
    else
      @lookups << [endpoint, *args]
      @list
    end
  end
end
