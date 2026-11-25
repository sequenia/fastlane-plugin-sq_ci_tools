require 'fastlane/action'
require 'fastlane_core/ui/ui'
require 'fastlane_core/configuration/config_item'

module Fastlane
  UI = FastlaneCore::UI unless Fastlane.const_defined?(:UI)

  module Options
    class Gitlab
      def self.options
        [
          FastlaneCore::ConfigItem.new(
            key: :gitlab_api_url,
            env_name: 'CI_API_V4_URL',
            description: 'Базовый адрес GitLab API, например https://gitlab.example.com/api/v4. Нужен только для шага с merge request, когда имя ветки не прочиталось из темы коммита. Пустое значение отключает этот шаг, локальный разбор темы при этом работает',
            optional: true,
            type: String
          ),
          FastlaneCore::ConfigItem.new(
            key: :gitlab_token,
            env_name: 'SQ_CI_GITLAB_TOKEN',
            description: 'Токен чтения GitLab API. Если SQ_CI_GITLAB_TOKEN пуст, используется CI_JOB_TOKEN. Job token достаточен для текущего проекта. Для подмодуля нужен токен с доступом к обоим репозиториям, иначе запрос merge request по подмодулю пропускается',
            optional: true,
            type: String,
            sensitive: true,
            default_value: ENV['CI_JOB_TOKEN'],
            default_value_dynamic: true
          ),
          FastlaneCore::ConfigItem.new(
            key: :gitlab_project_id,
            env_name: 'CI_PROJECT_ID',
            description: 'Числовой id или путь проекта GitLab для корневого репозитория. Им адресуется запрос merge request по коммитам приложения',
            optional: true,
            type: String
          )
        ]
      end
    end
  end
end
