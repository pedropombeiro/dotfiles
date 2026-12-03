# frozen_string_literal: true

require "minitest/autorun"
require "tmpdir"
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

  def verify(*overrides, up_to_date: true)
    flags = ["--force-with-lease", "-o", "mr.draft", "--push-option=mr.assign=someone", "-omr.assign=42"]
    defaults = %w[create squash target=main title=My\ title description=line\ 1\nline\ 2 label=type::maintenance
      label=custom milestone=19.7 remove_source_branch].map { |option| "merge_request.#{option}" }
    extra, safe = gpsup_push_options(flags)
    gpsup_verify_mr(SOURCE, BRANCH, gpsup_mr_attributes(defaults + extra + overrides), up_to_date: up_to_date, fallback_safe: safe)
  end

  def gpsup_api(endpoint, *args, body: nil)
    if endpoint == "graphql"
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
