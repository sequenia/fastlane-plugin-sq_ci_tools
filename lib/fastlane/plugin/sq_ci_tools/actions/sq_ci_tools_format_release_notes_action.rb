require 'fastlane/action'
require_relative '../helper/sq_ci_tools_release_notes_helper'

module Fastlane
  module Actions
    class SqCiToolsFormatReleaseNotesAction < Action
      def self.run(params)
        Helper::SqCiToolsReleaseNotesHelper.format(
          prefix: params[:prefix],
          issues: params[:issues],
          links: params[:links],
          limit: params[:limit]
        )
      end

      def self.description
        'Build release notes from a prefix, links and tracker issues'
      end

      def self.details
        ''
      end

      def self.available_options
        [
          FastlaneCore::ConfigItem.new(
            key: :prefix,
            description: 'Текст над ссылками и списком задач: стадия сборки и версия. В лимит входит и при обрезке сохраняется, потому что стоит в начале',
            optional: true,
            default_value: '',
            type: String
          ),
          FastlaneCore::ConfigItem.new(
            key: :issues,
            description: 'Список задач из sq_ci_tools_collect_yandex_tracker_issues с key, title, url, repo и branch. Из него собираются строки задач. Пустой список оставляет префикс и ссылки',
            optional: false,
            type: Array
          ),
          FastlaneCore::ConfigItem.new(
            key: :links,
            description: 'Ссылки, которые должны быть видны даже при длинном списке задач. Для мессенджеров сюда кладётся ссылка на установку. Для TestFlight параметр не передаётся. В экшены отправки массив не пробрасывается, он только вклеивается в текст',
            optional: true,
            default_value: [],
            type: Array
          ),
          FastlaneCore::ConfigItem.new(
            key: :limit,
            description: 'Максимальная длина всей строки для одного канала: 4000 у TestFlight и MAX, 4096 у Telegram. Внутри этого бюджета лежат префикс, ссылки и задачи',
            optional: false,
            type: Integer
          )
        ]
      end

      def self.return_type
        :string
      end

      def self.return_value
        'Release notes text that fits the given limit'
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
