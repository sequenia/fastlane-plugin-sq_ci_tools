require 'fastlane/action'
require_relative '../helper/sq_ci_tools_yandex_tracker_issues_helper'
require_relative '../options/yandex_api'
require_relative '../options/yandex_tracker'

module Fastlane
  module Actions
    class SqCiToolsCollectYandexTrackerIssuesAction < Action
      def self.run(params)
        Helper::SqCiToolsYandexTrackerIssuesHelper.collect(
          branches: params[:branches],
          task_pattern: params[:task_pattern],
          queue_name: params[:queue_name],
          iam_token: params[:iam_token],
          organization_id: params[:organization_id]
        )
      end

      def self.description
        'Resolve Yandex Tracker issues from merged branch names'
      end

      def self.details
        ''
      end

      def self.available_options
        [
          FastlaneCore::ConfigItem.new(
            key: :branches,
            description: 'Список влитых веток из sq_ci_tools_collect_merged_branches, элементы с repo и branch. Из имени ветки достаётся ключ задачи. Ветки, которые не совпали с шаблоном, в задачи не превращаются',
            optional: false,
            type: Array
          ),
          FastlaneCore::ConfigItem.new(
            key: :task_pattern,
            description: 'Регулярное выражение с одной группой захвата, например task/(\\d+). Группа — число задачи или уже полный ключ QUEUE-123',
            optional: false,
            type: String
          )
        ] + Options::YandexApi.options + Options::YandexTracker.options
      end

      def self.return_type
        :array
      end

      def self.return_value
        'Array of Yandex Tracker issues with key, title and url, sorted by issue number'
      end

      def self.authors
        ['Semen Kologrivov']
      end

      def self.is_supported?(_)
        true
      end
    end
  end
end
