require 'fastlane/action'
require 'fastlane_core/ui/ui'
require_relative 'sq_ci_tools_message_helper'

module Fastlane
  UI = FastlaneCore::UI unless Fastlane.const_defined?(:UI)

  module Helper
    class SqCiToolsReleaseNotesHelper
      def self.format(prefix:, issues:, links:, limit:)
        full_text = compose(prefix: prefix, issues: issues, links: links, titles: true)
        return full_text if full_text.length <= limit

        links_only = compose(prefix: prefix, issues: issues, links: links, titles: false)
        if links_only.length <= limit
          UI.important("Release notes were shortened to links: #{full_text.length} -> #{links_only.length} characters")
          return links_only
        end

        SqCiToolsMessageHelper.truncate_to_last_line(text: links_only, limit: limit)
      end

      def self.compose(prefix:, issues:, links:, titles:)
        parts = []
        prefix_text = prefix.to_s
        parts << prefix_text unless prefix_text.strip.empty?

        link_lines = Array(links).map { |link| link_line(link) }.compact
        parts << link_lines.join("\n\n") unless link_lines.empty?

        issue_lines = Array(issues).map { |issue| issue_line(issue, titles) }.compact
        parts << issue_lines.join("\n") unless issue_lines.empty?

        parts.join("\n\n")
      end

      def self.link_line(link)
        url = SqCiToolsMessageHelper.value(link, :url).to_s
        return nil if url.strip.empty?

        name = SqCiToolsMessageHelper.value(link, :name)
        name = 'Ссылка' if name.nil? || name.to_s.strip.empty?
        "#{name}: #{url}"
      end

      def self.issue_line(issue, titles)
        url = SqCiToolsMessageHelper.value(issue, :url).to_s
        return nil if url.strip.empty?
        return url unless titles

        title = SqCiToolsMessageHelper.value(issue, :title).to_s
        "#{title} - #{url}"
      end

      private_class_method :compose, :link_line, :issue_line
    end
  end
end
