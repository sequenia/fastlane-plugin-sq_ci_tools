require 'fastlane/action'
require 'fastlane_core/ui/ui'
require_relative 'sq_ci_tools_message_helper'
require_relative 'sq_ci_tools_yandex_tracker_helper'

module Fastlane
  UI = FastlaneCore::UI unless Fastlane.const_defined?(:UI)

  module Helper
    class SqCiToolsYandexTrackerIssuesHelper
      TRACKER_URL = 'https://tracker.yandex.ru'.freeze
      PAGE_SIZE = 50

      def self.collect(branches:, task_pattern:, queue_name:, iam_token:, organization_id:)
        pattern = Regexp.new(task_pattern)
        ordered = unique_keys(branches, pattern, queue_name)
        found = fetch_summaries(ordered.map { |item| item[:key] }, iam_token, organization_id)

        ordered.map { |item|
          summary = found[item[:key]]
          if summary.nil?
            UI.important("Yandex Tracker issue #{item[:key]} was not found for branch #{item[:branch]}")
            next
          end

          {
            key: item[:key],
            title: summary,
            url: "#{TRACKER_URL}/#{item[:key]}",
            repo: item[:repo],
            branch: item[:branch]
          }
        }.compact
      end

      def self.unique_keys(branches, pattern, queue_name)
        seen = {}
        Array(branches).each_with_object([]) do |branch, items|
          name = SqCiToolsMessageHelper.value(branch, :branch).to_s
          match = name.match(pattern)
          next if match.nil? || match[1].nil?

          key = issue_key(match[1], queue_name)
          next if seen[key]

          seen[key] = true
          items << {
            key: key,
            repo: SqCiToolsMessageHelper.value(branch, :repo),
            branch: name
          }
        end.sort_by { |item| issue_number(item[:key]) }
      end

      def self.issue_number(key)
        match = key.to_s.match(/(\d+)\z/)
        return 0 if match.nil?

        match[1].to_i
      end

      def self.issue_key(capture, queue_name)
        return capture if capture.match(/\A[A-Z][A-Z0-9]*-\d+\z/)

        "#{queue_name}-#{capture}"
      end

      def self.fetch_summaries(keys, iam_token, organization_id)
        found = {}
        keys.each_slice(PAGE_SIZE) do |slice|
          issues = SqCiToolsYandexTrackerHelper.find_issues(
            query: { perPage: PAGE_SIZE },
            body: { query: "Key: #{slice.join(', ')}" },
            iam_token: iam_token,
            organization_id: organization_id
          )
          Array(issues).each do |issue|
            found[issue['key']] = issue['summary']
          end
        end
        found
      end

      private_class_method :unique_keys, :issue_number, :issue_key, :fetch_summaries
    end
  end
end
