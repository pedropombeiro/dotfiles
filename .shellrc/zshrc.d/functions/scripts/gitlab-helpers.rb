#!/usr/bin/env ruby
# frozen_string_literal: true

require "English"
require "json"
require "open3"
require "shellwords"

REJECTED_LABELS = /^(workflow:|missed:|estimate:|Effort:|\[Deprecated|auto updated).*/

class String
  def black
    "\033[30m#{self}\033[0m"
  end

  def red
    "\033[31m#{self}\033[0m"
  end

  def green
    "\033[1;32m#{self}\033[0m"
  end

  def brown
    "\033[33m#{self}\033[0m"
  end

  def blue
    "\033[34m#{self}\033[0m"
  end

  def magenta
    "\033[35m#{self}\033[0m"
  end

  def cyan
    "\033[36m#{self}\033[0m"
  end

  def gray
    "\033[37m#{self}\033[0m"
  end

  def truncate(length, options = {})
    text = dup
    options[:omission] ||= "…"

    length_with_room_for_omission = length - options[:omission].length

    ((chars.length > length) ? trim(text, length_with_room_for_omission, options) : text).to_s
  end

  private

  def trim(text, length_with_room_for_omission, options)
    stop = if options[:separator]
      text.rindex(options[:separator], length_with_room_for_omission) || length_with_room_for_omission
    else
      length_with_room_for_omission
    end

    text[0...stop] + options[:omission]
  end
end

def graphql_execute(query, **kwargs)
  `op plugin run -- glab api graphql -f query='#{query}' #{kwargs.map { |k, v| "--field #{k}='#{v}'" }.join(" ")}`
end

# Like graphql_execute, but passes variables with --raw-field so numeric-looking
# values stay strings. `--field` coerces them to integers, which breaks
# variables declared as String! (e.g. an issue iid such as "429470").
def graphql_execute_raw(query, **kwargs)
  `op plugin run -- glab api graphql -f query='#{query}' #{kwargs.map { |k, v| "--raw-field #{k}='#{v}'" }.join(" ")}`
end

def parse_json(res, fatal: true)
  JSON.parse(res)
rescue JSON::ParserError => e
  warn "Failed to parse GraphQL response: #{e.message}"
  exit(1) if fatal

  nil
end

BASELINE_MR_RATE = 13

def gitlab_mr_rate(*author)
  author = ARGV[0] if author.empty?

  require "date"
  mrs = []
  start_cursor = nil
  best_month = nil
  best_month_mr_rate = 0
  total_time_to_merge = 0
  $stderr.print "Fetching "

  loop do
    $stderr.putc "."

    res = graphql_execute(<<~GQL, groupPath: "gitlab-org", author: author, after: start_cursor, createdAfter: "2020-01-27")
      query($groupPath: ID!, $author: String!, $after: String, $createdAfter: Time) {
        group(fullPath: $groupPath) {
          mergeRequests(
            authorUsername: $author,
            state: merged,
            includeSubgroups: true,
            createdAfter: $createdAfter,
            after: $after
          ) {
            totalTimeToMerge
            nodes {
              mergedAt
            }
            pageInfo {
              endCursor
              hasNextPage
            }
          }
        }
      }
    GQL
    return if $CHILD_STATUS != 0

    json_res = parse_json(res)
    merge_requests = json_res.dig("data", "group", "mergeRequests")
    mrs +=
      merge_requests["nodes"]
        .select { |mr| mr["mergedAt"] }
        .map do |mr|
          {merged_at: DateTime.iso8601(mr["mergedAt"])}
        rescue
          $stderr.print "\n#{mr}\n"
          raise
        end

    total_time_to_merge = merge_requests["totalTimeToMerge"]
    page_info = merge_requests["pageInfo"]
    break unless page_info["hasNextPage"]

    start_cursor = page_info["endCursor"]
  end

  puts
  now = DateTime.now
  mrs_merged_by_month = mrs
    .sort_by { |mr| now - mr[:merged_at] }
    .group_by do |mr|
      [now, DateTime.civil(mr[:merged_at].year, mr[:merged_at].month, -1)].min
    end
  mrs_merged_by_month.reverse_each do |ym, monthly_mrs|
    prorated_mr_count = monthly_mrs.count
    if ym.year == now.year && ym.month == now.month
      prorated_mr_count = monthly_mrs.count.to_f / ym.day * DateTime.civil(ym.year, ym.month, -1).day
      indicator = " (in progress - #{prorated_mr_count.to_i} prorated)"
    end

    if monthly_mrs.count > best_month_mr_rate
      best_month = ym
      best_month_mr_rate = monthly_mrs.count
    end

    msg = "#{ym.strftime("%Y-%m")}: #{monthly_mrs.count.to_s.rjust(3)}\t#{"▁" * monthly_mrs.count}"

    if prorated_mr_count < BASELINE_MR_RATE
      print msg.red
      $stderr.print indicator.red if indicator
    else
      print msg.green
      $stderr.print indicator.green if indicator
    end

    puts
  end

  first_mr_at = mrs.map { |mr| mr[:merged_at] }.min
  last_mr_at = mrs.map { |mr| mr[:merged_at] }.max

  monthly_average =
    if last_mr_at.year == first_mr_at.year && last_mr_at.month == first_mr_at.month
      mrs.count.to_f / ((DateTime.civil(last_mr_at.year, last_mr_at.month,
        -1) - DateTime.civil(first_mr_at.year, first_mr_at.month, 1)).to_f / 30)
    else
      mrs.count.to_f / ((last_mr_at - first_mr_at).to_f / 30)
    end

  puts "-" * 12
  msg = "Average MRs merged per month: #{monthly_average.round}"
  if monthly_average > BASELINE_MR_RATE
    puts msg.green
  else
    puts msg.red
  end

  puts "Average per MR: #{(total_time_to_merge / (60 * 60 * 24) / mrs.count).round(1)} days"
  puts "Total MRs merged: #{mrs.count}"
  puts "Best month: #{best_month.strftime("%Y-%m")} (#{best_month_mr_rate} MRs)"
end

# Team labels are only meaningful in the projects this team actually works in.
# Applying them everywhere pollutes MRs in unrelated projects (and the labels
# may not even exist there), so they are keyed by project path.
TEAM_LABELS = [
  "Category:Fleet Visibility",
  "section::ci",
  "devops::verify",
  "group::ci platform"
].freeze

TEAM_LABEL_PROJECTS = %w[
  gitlab-org/gitlab
  gitlab-org/gitlab-foss
  gitlab-org/ci-cd/runner-tools/runner-fleet-dashboards
].freeze

def gpsup_source_path(remote)
  output, status = Open3.capture2("git", "remote", "get-url", "--push", "--all", remote)
  return unless status.success? && output.lines.size == 1

  path = output.strip[%r{\A(?:(?:https|ssh)://(?:[^/@]+@)?gitlab\.com(?::\d+)?/|[^/@]+@gitlab\.com:)([\w.-]+(?:/[\w.-]+)+)/?\z}i, 1]
  path&.delete_suffix(".git")
end

def gpsup_api(*args, body: nil, bounded: false)
  cmd = %w[op plugin run -- glab api --hostname gitlab.com] + args
  cmd += %w[--input -] if body
  cmd = %w[timeout --kill-after=2s 30s] + cmd if bounded
  output, status = Open3.capture2(*cmd, stdin_data: body ? JSON.generate(body) : "")
  output if status.success?
rescue Errno::ENOENT => e
  warn "gpsup: #{e.message}"
  nil
end

def gpsup_project_ids(project_path, target_path, assignees)
  query = <<~GQL
    query($source: ID!, $target: ID!, $useDefault: Boolean!, $usernames: [String!]) {
      source: project(fullPath: $source) {
        id
        defaultMergeRequestTarget @include(if: $useDefault) { id }
      }
      target: project(fullPath: $target) @skip(if: $useDefault) { id }
      currentUser { id }
      users(usernames: $usernames) { nodes { id } }
    }
  GQL
  usernames = assignees.reject { |name| name.match?(/\A\d+\z/) }
  result = gpsup_api("graphql", body: {
    query: query,
    variables: {source: project_path, target: target_path || project_path, useDefault: target_path.nil?, usernames: usernames}
  })
  data = JSON.parse(result || "{}")
  return if data["errors"]

  source = data.dig("data", "source")
  target = target_path ? data.dig("data", "target") : source&.dig("defaultMergeRequestTarget")
  source_id = source&.fetch("id", nil)&.slice(%r{\Agid://gitlab/Project/(\d+)\z}, 1)
  target_id = target&.fetch("id", nil)&.slice(%r{\Agid://gitlab/Project/(\d+)\z}, 1)
  return unless source_id && target_id

  user_ids = [data.dig("data", "currentUser", "id"), *data.dig("data", "users", "nodes").to_a.map { |user| user["id"] }]
    .filter_map { |id| id&.slice(%r{\Agid://gitlab/User/(\d+)\z}, 1)&.to_i }
  [source_id.to_i, target_id.to_i, (user_ids + (assignees - usernames).map(&:to_i)).uniq]
end

def gpsup_push_options(args)
  args = args.dup
  options = []
  fallback_safe = true
  until args.empty?
    arg = args.shift
    case arg
    when "-o", "--push-option"
      options << args.shift
    when /\A(?:-o|--push-option=)(.+)\z/m
      options << Regexp.last_match(1)
    when /\A(?:-f|-v|-q|--force|--force-with-lease(?:=.*)?|--force-if-includes|--verbose|--quiet|--progress|--atomic)\z/
      # These flags do not alter which refs or MR options are pushed.
    else
      fallback_safe = false
    end
  end
  [options.compact, fallback_safe]
end

def gpsup_mr_attributes(options)
  mr = {"label" => [], "assign" => []}
  options.each do |option|
    namespace, pair = option.split(".", 2)
    next unless %w[merge_request mr].include?(namespace)

    key, value = pair.to_s.split("=", 2)
    if %w[label assign].include?(key)
      mr[key] << value unless value.to_s.empty?
    else
      mr[key] = value || true
    end
  end
  mr
end

def gpsup_find_mr(source_id, target_id, branch, target_branch)
  result = gpsup_api("projects/#{target_id}/merge_requests", "--method", "GET", "--paginate", "--output", "ndjson",
    "-f", "scope=all", "-f", "state=opened", "-f", "source_branch=#{branch}", "-f", "target_branch=#{target_branch}",
    "-F", "source_project_id=#{source_id}")
  abort "gpsup: could not verify whether an open merge request exists" unless result

  mrs = result.lines.reject { |line| line.strip.empty? }.map { |line| JSON.parse(line) }
  unless mrs.all? { |mr| mr.is_a?(Hash) && mr["iid"].is_a?(Integer) }
    abort "gpsup: unexpected response from GitLab while looking up merge requests"
  end

  mrs.find do |mr|
    gpsup_matching_mr?(mr, source_id, target_id, branch, target_branch)
  end
end

def gpsup_matching_mr?(mr, source_id, target_id, branch, target_branch)
  mr.is_a?(Hash) && mr.values_at("source_project_id", "target_project_id", "source_branch", "target_branch", "state") ==
    [source_id, target_id, branch, target_branch, "opened"] && !mr["web_url"].to_s.empty?
end

def gpsup_remote_mr_url(stderr, branch)
  banner = "remote: View merge request for #{branch}:"
  lines = stderr.lines.map(&:strip)
  urls = lines.each_cons(2).filter_map do |heading, link|
    link[%r{\Aremote: +(https://gitlab\.com/[\w.-]+(?:/[\w.-]+)+/-/merge_requests/[1-9]\d*)\z}, 1] if heading == banner
  end.uniq
  urls.first if urls.one?
end

def gpsup_read_remote_mr(url)
  target, iid = url.delete_prefix("https://gitlab.com/").split("/-/merge_requests/", 2)
  query = <<~GQL
    query($target: ID!, $iid: String!) {
      project(fullPath: $target) {
        mergeRequest(iid: $iid) {
          webUrl state sourceBranch targetBranch sourceProject { fullPath }
          milestone { title }
          labels(first: 100) { nodes { title } pageInfo { hasNextPage } }
        }
      }
    }
  GQL
  result = gpsup_api("graphql", body: {query: query, variables: {target: target, iid: iid}}, bounded: true)
  data = JSON.parse(result || "{}")
  data.dig("data", "project", "mergeRequest") if data.is_a?(Hash) && !data["errors"]
rescue JSON::ParserError, TypeError
  nil
end

def gpsup_verify_remote_mr(url, project_path, branch, mr)
  2.times do
    found = gpsup_read_remote_mr(url)
    next unless found.is_a?(Hash) && found.values_at("webUrl", "state", "sourceBranch", "targetBranch") ==
      [url, "opened", branch, mr["target"]] && found.dig("sourceProject", "fullPath") == project_path

    puts url
    if mr["milestone"].is_a?(String) && found.dig("milestone", "title") != mr["milestone"]
      warn "gpsup: requested milestone not applied: #{mr["milestone"]}"
    end
    requested_labels = mr.fetch("label").uniq
    unless requested_labels.empty?
      labels = found.dig("labels", "nodes")
      if !labels.is_a?(Array) || found.dig("labels", "pageInfo", "hasNextPage") != false
        warn "gpsup: could not verify all requested labels: #{requested_labels.join(", ")}"
        return
      end

      missing = requested_labels - labels.map { |label| label.fetch("title") }
      warn "gpsup: requested labels not applied: #{missing.join(", ")}" unless missing.empty?
    end
    return
  end

  abort "gpsup: Push succeeded, but the merge request at #{url} is unverified. Check that URL before pushing again."
end

def gpsup_verify_mr(project_path, branch, mr, up_to_date:, fallback_safe:, remote_url: nil)
  target_branch = mr["target"]
  target_path = mr["target_project"]
  valid_target_project = target_path.nil? || target_path.is_a?(String)
  unless target_branch.is_a?(String) && valid_target_project
    abort "gpsup: could not determine the requested merge request target"
  end

  if remote_url && fallback_safe && (!target_path || remote_url.start_with?("https://gitlab.com/#{target_path}/-/merge_requests/"))
    return gpsup_verify_remote_mr(remote_url, project_path, branch, mr)
  end

  ids = gpsup_project_ids(project_path, target_path, mr.fetch("assign"))
  unless ids
    lookup = ["glab", "api", "--hostname", "gitlab.com", "merge_requests", "--method", "GET", "--paginate",
      "-f", "scope=created_by_me", "-f", "source_branch=#{branch}", "-f", "target_branch=#{target_branch}"]
    abort <<~MESSAGE
      gpsup: Push succeeded, but GitLab project lookup failed. Merge request creation is unverified.
      After restoring GitLab API access, check for an existing merge request from #{project_path} before pushing again:
        #{lookup.shelljoin}
    MESSAGE
  end

  source_id, target_id, assignee_ids = ids
  existing = gpsup_find_mr(source_id, target_id, branch, target_branch)
  if existing
    puts existing.fetch("web_url")
    return
  end

  abort "gpsup: push succeeded, but GitLab did not report a matching open merge request" unless up_to_date

  supported = %w[create squash target target_project title description draft label assign milestone remove_source_branch]
  unless fallback_safe && mr["create"] && (mr.keys - supported).empty?
    abort "gpsup: branch is up to date, but the API fallback does not support these push arguments"
  end
  if mr.fetch("label").any? { |label| label.include?(",") } || %w[title description milestone].any? { |key| mr[key] == true }
    abort "gpsup: the API fallback cannot preserve these merge request options"
  end

  title = mr["title"] || Open3.capture2("git", "log", "-1", "--format=%s", "refs/heads/#{branch}").first.strip
  title = branch if title.to_s.empty?
  title = "Draft: #{title}" if mr["draft"] && !title.match?(/\A(?:Draft:|\[Draft\]|\(Draft\))/i)
  body = {
    source_branch: branch, target_branch: target_branch, target_project_id: target_id, title: title,
    description: mr["description"]&.gsub('\\n', "\n"), labels: mr.fetch("label").uniq,
    milestone: mr["milestone"], assignee_ids: assignee_ids, squash: mr["squash"],
    remove_source_branch: mr["remove_source_branch"]
  }.compact

  result = gpsup_api("projects/#{source_id}/merge_requests", "--method", "POST", body: body)
  created = JSON.parse(result) if result
  unless gpsup_matching_mr?(created, source_id, target_id, branch, target_branch)
    # Another caller may have created the MR after our first lookup.
    created = gpsup_find_mr(source_id, target_id, branch, target_branch)
  end
  abort "gpsup: could not confirm merge request creation through the GitLab API" unless created

  puts created.fetch("web_url")
rescue JSON::ParserError
  abort "gpsup: invalid JSON in GitLab merge request response"
end

def gpsup_push(cmd, branch)
  stderr = +""
  Open3.popen3(*cmd) do |input, stdout, errors, child|
    input.close
    output = Thread.new { stdout.read }
    errors.each_line do |line|
      $stderr.print line
      stderr << line if line.start_with?("remote: ")
    end
    [output.value, child.value, gpsup_remote_mr_url(stderr, branch)]
  end
end

def gpsup_mr_defaults(project_path, issue_iid)
  require "date"

  issue_iid = nil if ENV["GPSUP_SKIP_ISSUE_LABELS"] == "1"

  # Fetch the active milestone covering today (including inherited group
  # milestones) and, when the branch encodes an issue iid, that issue's labels
  # so the MR inherits them. Scoped to the *current* project rather than a
  # hardcoded one.
  query = <<~GQL
    query mrDefaults($projectPath: ID!, $today: Time, $iid: String, $hasIssue: Boolean!) {
      project(fullPath: $projectPath) {
        milestones(includeAncestors: true, state: active, containingDate: $today) {
          nodes {
            title
          }
        }
        issue(iid: $iid) @include(if: $hasIssue) {
          labels {
            nodes {
              title
            }
          }
        }
      }
    }
  GQL
  has_issue = !issue_iid.to_s.empty?
  result = gpsup_api("graphql", body: {
    query: query, variables: {projectPath: project_path, today: Date.today.to_s, iid: issue_iid.to_s, hasIssue: has_issue}
  })
  data = JSON.parse(result || "{}")
  project = data.dig("data", "project") if data.is_a?(Hash) && !data["errors"]
  return unless project

  milestone = project.dig("milestones", "nodes").to_a.map { |node| node.fetch("title") }
    .find { |title| title.match?(/^[0-9]+\.[0-9]+/) }
  labels = project.dig("issue", "labels", "nodes").to_a.map { |node| node.fetch("title") }
    .reject { |label| label.match?(REJECTED_LABELS) }
  [milestone, labels]
rescue JSON::ParserError, TypeError
  nil
end

def gpsup(remote, issue_iid)
  project_path = gpsup_source_path(remote)
  if project_path.nil?
    warn "gpsup: expected one GitLab.com push URL for remote '#{remote}'".red
    exit(1)
  end

  defaults = gpsup_mr_defaults(project_path, issue_iid)
  milestone, labels = defaults

  require_relative "git-helpers"
  branch = `git rev-parse --abbrev-ref HEAD`.strip
  parent_branch = compute_parent_branch(branch)
  options = [
    "create",
    "squash",
    "target=#{parent_branch}",
    "assign=#{ENV.fetch("USER", nil)}"
  ]
  options += TEAM_LABELS.map { |label| "label=#{label}" } if TEAM_LABEL_PROJECTS.include?(project_path)
  options += labels&.map { |label| "label=#{label}" } || []
  options << "milestone=#{milestone}" if milestone
  push_options = options.uniq.flat_map { |option| ["-o", "merge_request.#{option}"] }
  extra_args = ARGV.map do |arg|
    # Git rejects literal newlines in push options. GitLab decodes \n in descriptions.
    if arg.match?(/\A(?:-o|--push-option=)?(?:merge_request|mr)\.description=/)
      arg.gsub(/\r\n|\n/) { '\n' }
    else
      arg
    end
  end
  cmd = ["git", "push", "--porcelain", "--set-upstream", remote, branch, *push_options, *extra_args]

  puts cmd.shelljoin
  output, status, remote_url = gpsup_push(cmd, branch)
  print output
  exit(1) unless status.success?
  return if extra_args.intersect?(%w[--dry-run -n])

  extra_options, fallback_safe = gpsup_push_options(extra_args)
  ref = "refs/heads/#{branch}"
  up_to_date = output.each_line.any? { |line| line.start_with?("=\t#{ref}:#{ref}\t") }
  mr = gpsup_mr_attributes(options.uniq.map { |option| "merge_request.#{option}" } + extra_options)
  unless defaults
    skipped = []
    skipped << "active milestone" unless mr["milestone"].is_a?(String)
    skipped << "labels from issue ##{issue_iid}" unless issue_iid.to_s.empty?
    warn "gpsup: could not load MR defaults; omitted #{skipped.join(" and ")} from the push" unless skipped.empty?
  end
  gpsup_verify_mr(project_path, branch, mr, up_to_date: up_to_date, fallback_safe: fallback_safe, remote_url: remote_url)
end
