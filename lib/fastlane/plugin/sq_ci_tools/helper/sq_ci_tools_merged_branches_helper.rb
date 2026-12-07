require 'fastlane/action'
require 'fastlane_core/ui/ui'
require 'json'
require 'net/http'
require 'shellwords'
require 'uri'

module Fastlane
  UI = FastlaneCore::UI unless Fastlane.const_defined?(:UI)

  module Helper
    class SqCiToolsMergedBranchesHelper
      RECORD_SEPARATOR = "\x1e".freeze
      FIELD_SEPARATOR = "\x1f".freeze

      def self.collect(repo_path:, base:, head:, submodule_paths:, ignore_branches:, submodule_gitlab_projects:, gitlab_api_url:, gitlab_token:, gitlab_project_id:)
        root = repository_path(repo_path)
        UI.user_error!('Git repository was not found') if root.nil?

        items = collect_range(
          repo: root,
          base: base,
          head: head,
          repo_label: '.',
          project_id: gitlab_project_id,
          api_url: gitlab_api_url,
          token: gitlab_token,
          ignore_branches: ignore_branches,
          fail_on_missing_ref: true
        )

        Array(submodule_paths).each do |path|
          items.concat(
            collect_submodule(
              root: root,
              path: path,
              base: base,
              head: head,
              project_id: project_id_for(submodule_gitlab_projects, path),
              api_url: gitlab_api_url,
              token: gitlab_token,
              ignore_branches: ignore_branches
            )
          )
        end

        dedupe(items)
      end

      def self.collect_submodule(root:, path:, base:, head:, project_id:, api_url:, token:, ignore_branches:)
        old_sha = git_stdout(root, 'rev-parse', "#{base}:#{path}")
        new_sha = git_stdout(root, 'rev-parse', "#{head}:#{path}")
        if new_sha.nil?
          UI.important("Submodule #{path} is missing at #{head}")
          return []
        end

        new_sha = new_sha.strip
        if old_sha.nil?
          introduced = submodule_introduced_commit(root, base, head, path)
          if introduced.nil?
            UI.important("Submodule #{path} is missing at #{base} or #{head}")
            return []
          end

          UI.important("Submodule #{path} is absent at #{base}. Collecting from the commit that added it: #{introduced}")
          old_sha = git_stdout(root, 'rev-parse', "#{introduced}:#{path}")
          if old_sha.nil?
            UI.important("Submodule #{path} is missing at #{introduced}")
            return []
          end
        end

        old_sha = old_sha.strip
        return [] if old_sha == new_sha

        sub_repo = File.join(root, path)
        unless File.exist?(File.join(sub_repo, '.git'))
          UI.important("Submodule #{path} is not checked out")
          return []
        end

        collect_range(
          repo: sub_repo,
          base: old_sha,
          head: new_sha,
          repo_label: path,
          project_id: project_id,
          api_url: api_url,
          token: token,
          ignore_branches: ignore_branches,
          fail_on_missing_ref: false
        )
      end

      def self.submodule_introduced_commit(root, base, head, path)
        raw = git_stdout(
          root,
          'log',
          '--diff-filter=A',
          '--reverse',
          '--format=%H',
          "#{base}..#{head}",
          '--',
          path
        )
        return nil if raw.nil?

        raw.lines.map(&:strip).reject(&:empty?).first
      end

      def self.collect_range(repo:, base:, head:, repo_label:, project_id:, api_url:, token:, ignore_branches:, fail_on_missing_ref:)
        ensure_full_history(repo)
        resolved_base = resolve_commit(repo, base)
        resolved_head = resolve_commit(repo, head)
        if resolved_base.nil? || resolved_head.nil?
          message = "Unable to resolve #{base}..#{head} in #{repo_label}"
          UI.user_error!(message) if fail_on_missing_ref
          UI.important(message)
          return []
        end

        walk(
          repo: repo,
          base: resolved_base,
          head: resolved_head,
          repo_label: repo_label,
          project_id: project_id,
          api_url: api_url,
          token: token,
          ignore_branches: ignore_branches,
          seen: {}
        )
      end

      def self.walk(repo:, base:, head:, repo_label:, project_id:, api_url:, token:, ignore_branches:, seen:)
        result = []
        merge_commits(repo, base, head).each do |merge|
          seen_key = [repo_label, merge[:sha]]
          next if seen[seen_key]

          seen[seen_key] = true
          name = merged_branch_name(
            repo: repo,
            merge: merge,
            project_id: project_id,
            api_url: api_url,
            token: token
          )

          if !name.nil? && ignore_branches.include?(name)
            next
          end

          if name.nil?
            UI.important("Unable to resolve merged branch for #{merge[:sha]}: #{merge[:subject]}")
          else
            result << { repo: repo_label, branch: name }
          end

          parents = merge[:parents]
          next if parents.length < 2

          result.concat(
            walk(
              repo: repo,
              base: base,
              head: parents[1],
              repo_label: repo_label,
              project_id: project_id,
              api_url: api_url,
              token: token,
              ignore_branches: ignore_branches,
              seen: seen
            )
          )
        end
        result
      end

      def self.merged_branch_name(repo:, merge:, project_id:, api_url:, token:)
        from_subject = branch_from_subject(merge[:subject])
        return from_subject unless from_subject.nil?

        parent_sha = merge[:parents][1]
        parent_subject = git_stdout(repo, 'log', '-1', '--format=%s', parent_sha)
        from_parent = into_branch_name(parent_subject.to_s)
        return from_parent unless from_parent.nil?

        branch_from_merge_request(
          api_url: api_url,
          token: token,
          project_id: project_id,
          merge_sha: merge[:sha],
          parent_sha: parent_sha
        )
      end

      def self.branch_from_subject(subject)
        branch_match = subject.to_s.match(/\AMerge branch '([^']+)'/)
        return branch_match[1] if branch_match

        remote_match = subject.to_s.match(/\AMerge remote-tracking branch '([^']+)'/)
        return nil if remote_match.nil?

        remote_match[1].sub(/\Aorigin\//, '')
      end

      def self.into_branch_name(subject)
        quoted = subject.to_s.match(/\AMerge branch '[^']+' into '([^']+)'/)
        return quoted[1] if quoted

        plain = subject.to_s.match(/\AMerge branch '[^']+' into (\S+)/)
        return nil if plain.nil?

        plain[1]
      end

      def self.branch_from_merge_request(api_url:, token:, project_id:, merge_sha:, parent_sha:)
        return nil if blank?(api_url) || blank?(token) || blank?(project_id) || blank?(parent_sha)

        project = URI.encode_www_form_component(project_id.to_s)
        path = "/projects/#{project}/repository/commits/#{parent_sha}/merge_requests?state=merged&per_page=100"
        response = gitlab_get(api_url: api_url, token: token, path: path, project_id: project_id)
        return nil if response.nil?

        list = JSON.parse(response)
        return nil unless list.is_a?(Array)

        matched = list.find { |merge_request| same_sha?(merge_request['merge_commit_sha'], merge_sha) }
        chosen = matched || (list.length == 1 ? list.first : nil)
        return nil if chosen.nil?

        source_branch = chosen['source_branch']
        return nil if blank?(source_branch)

        source_branch
      rescue JSON::ParserError
        UI.important("GitLab merge request lookup returned invalid JSON for #{parent_sha}")
        nil
      end

      def self.gitlab_get(api_url:, token:, path:, project_id:)
        uri = URI.parse("#{api_url.to_s.chomp('/')}#{path}")
        http = Net::HTTP.new(uri.host, uri.port)
        http.use_ssl = uri.scheme == 'https'
        http.open_timeout = 30
        http.read_timeout = 30

        request = Net::HTTP::Get.new(uri.request_uri)
        header_name, header_value = gitlab_header(token)
        request[header_name] = header_value

        response = http.request(request)
        if response.code == '401' || response.code == '403'
          UI.important("GitLab merge request lookup was denied for project #{project_id}")
          return nil
        end
        unless response.is_a?(Net::HTTPSuccess)
          UI.important("GitLab merge request lookup failed for project #{project_id}: #{response.code}")
          return nil
        end

        response.body
      rescue StandardError => e
        UI.important("GitLab merge request lookup failed for project #{project_id}: #{e.message}")
        nil
      end

      def self.gitlab_header(token)
        private_token = ENV['SQ_CI_GITLAB_TOKEN']
        job_token = ENV['CI_JOB_TOKEN']
        if blank?(private_token) && !blank?(job_token) && token == job_token
          return ['JOB-TOKEN', token]
        end

        ['PRIVATE-TOKEN', token]
      end

      def self.merge_commits(repo, base, head)
        raw = git_stdout(
          repo,
          'log',
          '--merges',
          '--first-parent',
          '--reverse',
          '--format=%H%x1f%P%x1f%s%x1e',
          "#{base}..#{head}"
        )
        return [] if raw.nil?

        raw.split(RECORD_SEPARATOR).map(&:strip).reject(&:empty?).map do |record|
          sha, parents, subject = record.split(FIELD_SEPARATOR, 3)
          parent_list = parents.to_s.split
          next if parent_list.length < 2

          {
            sha: sha,
            parents: parent_list,
            subject: subject.to_s
          }
        end.compact
      end

      def self.ensure_full_history(repo)
        shallow = git_stdout(repo, 'rev-parse', '--is-shallow-repository')
        return if shallow.to_s.strip != 'true'

        UI.user_error!("Repository #{repo} is shallow. Set GIT_DEPTH to 0 before collecting merged branches.")
      end

      def self.repository_path(repo_path)
        return repo_path unless blank?(repo_path)

        toplevel = git_stdout('.', 'rev-parse', '--show-toplevel')
        return nil if toplevel.nil?

        toplevel.strip
      end

      def self.resolve_commit(repo, ref)
        sha = git_stdout(repo, 'rev-parse', '--verify', "#{ref}^{commit}")
        return nil if sha.nil?

        sha.strip
      end

      def self.project_id_for(projects, path)
        return nil if projects.nil?

        projects[path] || projects[path.to_s] || projects[path.to_sym]
      end

      def self.dedupe(items)
        seen = {}
        items.each_with_object([]) do |item, unique|
          key = [item[:repo], item[:branch]]
          next if seen[key]

          seen[key] = true
          unique << item
        end
      end

      def self.same_sha?(left, right)
        !blank?(left) && left.to_s.downcase == right.to_s.downcase
      end

      def self.blank?(value)
        value.nil? || value.to_s.strip.empty?
      end

      def self.git_stdout(repo, *args)
        command = ['git', '-C', repo.to_s, *args].shelljoin
        Actions.sh(command, log: false)
      rescue StandardError
        nil
      end

      private_class_method :collect_submodule, :submodule_introduced_commit, :collect_range, :walk, :merged_branch_name,
                           :branch_from_subject, :into_branch_name, :branch_from_merge_request,
                           :gitlab_get, :gitlab_header, :merge_commits, :ensure_full_history,
                           :repository_path, :resolve_commit, :project_id_for, :dedupe,
                           :same_sha?, :blank?, :git_stdout
    end
  end
end
